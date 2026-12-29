#!/usr/bin/env bash
# ==============================================================================
# test-enable-docker.sh — docker.service habilitado y usuario en el grupo docker
#
# Verifica en sandbox (comandos falsos en PATH, sin tocar el sistema):
# - run_after_enable-docker.sh.tmpl corre en cada apply y no tiene rutas
#   /home/<user> hardcodeadas.
# - Habilita e inicia docker.service si falta.
# - Agrega el usuario al grupo docker solo si falta.
# - Es idempotente y sale con 0 sin sudo salvo RF_APPLY_FULL=1.
# - Pasa bash -n y, si está, shellcheck.
# ==============================================================================
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
SCRIPT="$REPO_ROOT/run_after_enable-docker.sh.tmpl"

PASS_COUNT=0
FAIL_COUNT=0
pass() { PASS_COUNT=$((PASS_COUNT + 1)); printf '  [PASS] %s\n' "$1"; }
fail() { FAIL_COUNT=$((FAIL_COUNT + 1)); printf '  [FAIL] %s\n' "$1" >&2; }
check() { local d="$1"; shift; if "$@" > /dev/null; then pass "$d"; else fail "$d"; fi; }

command -v chezmoi > /dev/null || { echo "falta chezmoi" >&2; exit 1; }

check "la plantilla existe y es ejecutable" [ -x "$SCRIPT" ]
check "corre en cada apply, no solo cuando cambia el texto" \
  [ "$(basename "$SCRIPT")" = "run_after_enable-docker.sh.tmpl" ]
check "no es run_onchange" \
  [ -z "$(printf '%s' "$(basename "$SCRIPT")" | grep -F onchange || true)" ]
check "no lleva rutas /home/<user> hardcodeadas" \
  [ -z "$(grep -F '/home/' "$SCRIPT" || true)" ]

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

chezmoi execute-template --source="$REPO_ROOT" < "$SCRIPT" > "$WORK/script.sh"
chmod +x "$WORK/script.sh"
check "render sin placeholders" [ -z "$(grep -F '{{' "$WORK/script.sh" || true)" ]
check "render pasa bash -n" bash -n "$WORK/script.sh"
if command -v shellcheck >/dev/null 2>&1; then
  check "render pasa shellcheck" shellcheck "$WORK/script.sh"
fi

mkdir -p "$WORK/bin" "$WORK/state"

cat > "$WORK/bin/sudo" <<'EOF'
#!/usr/bin/env bash
if [[ "${1:-}" == "-n" && "${2:-}" == "true" ]]; then exit "${FAKE_SUDO_OK:-0}"; fi
if [[ "${1:-}" == "-n" ]]; then exit 1; fi
exec "$@"
EOF

cat > "$WORK/bin/getent" <<'EOF'
#!/usr/bin/env bash
if [[ "${1:-}" == "group" && "${2:-}" == "docker" ]]; then
  [[ -f "$FAKE_STATE/docker-group" ]]
  exit $?
fi
exec /usr/bin/getent "$@"
EOF

cat > "$WORK/bin/id" <<'EOF'
#!/usr/bin/env bash
if [[ "${1:-}" == "-nG" ]]; then
  cat "$FAKE_STATE/groups"
  exit 0
fi
exec /usr/bin/id "$@"
EOF

cat > "$WORK/bin/usermod" <<'EOF'
#!/usr/bin/env bash
printf 'usermod %s\n' "$*" >> "$FAKE_LOG"
if [[ "$*" == "-aG docker "* ]]; then
  printf ' docker' >> "$FAKE_STATE/groups"
fi
EOF

cat > "$WORK/bin/systemctl" <<'EOF'
#!/usr/bin/env bash
printf 'systemctl %s\n' "$*" >> "$FAKE_LOG"
cmd="${1:-}"; shift || true
case "$cmd" in
  list-unit-files)
    [[ -f "$FAKE_STATE/docker-unit" ]] || exit 1
    printf 'docker.service enabled enabled\n'
    ;;
  is-enabled)
    cat "$FAKE_STATE/docker-enabled"
    [[ "$(cat "$FAKE_STATE/docker-enabled")" == "enabled" ]]
    ;;
  is-active)
    cat "$FAKE_STATE/docker-active"
    [[ "$(cat "$FAKE_STATE/docker-active")" == "active" ]]
    ;;
  enable)
    printf 'enabled\n' > "$FAKE_STATE/docker-enabled"
    printf 'active\n' > "$FAKE_STATE/docker-active"
    ;;
esac
EOF

chmod +x "$WORK/bin/sudo" "$WORK/bin/getent" "$WORK/bin/id" "$WORK/bin/usermod" "$WORK/bin/systemctl"

reset_state() {
  rm -rf "$WORK/state"; mkdir -p "$WORK/state"
  : > "$WORK/state/docker-group"
  : > "$WORK/state/docker-unit"
  printf 'wheel audio' > "$WORK/state/groups"
  printf 'disabled\n' > "$WORK/state/docker-enabled"
  printf 'inactive\n' > "$WORK/state/docker-active"
  : > "$WORK/log"
}

run() {
  PATH="$WORK/bin:$PATH" FAKE_STATE="$WORK/state" FAKE_LOG="$WORK/log" \
    FAKE_SUDO_OK="${FAKE_SUDO_OK:-0}" RF_APPLY_FULL="${RF_APPLY_FULL:-0}" \
    bash "$WORK/script.sh"
}

reset_state
check "primer apply converge" run
check "habilita docker.service" grep -qxF 'systemctl enable --now docker.service' "$WORK/log"
check "agrega el usuario al grupo docker" grep -qxF 'usermod -aG docker niri' "$WORK/log"
check "docker.service queda habilitado y activo" \
  [ "$(cat "$WORK/state/docker-enabled")/$(cat "$WORK/state/docker-active")" = "enabled/active" ]
check "el usuario queda en docker" grep -qxF 'wheel audio docker' "$WORK/state/groups"

: > "$WORK/log"
check "segundo apply no falla" run
check "segundo apply es idempotente (sin enable)" [ -z "$(grep 'systemctl enable' "$WORK/log" || true)" ]
check "segundo apply es idempotente (sin usermod)" [ -z "$(grep 'usermod' "$WORK/log" || true)" ]

reset_state
rm -f "$WORK/state/docker-group"
check "sin grupo docker no falla" run
check "sin grupo docker no agrega al usuario" [ -z "$(grep 'usermod' "$WORK/log" || true)" ]

reset_state
printf 'enabled\n' > "$WORK/state/docker-enabled"
printf 'active\n' > "$WORK/state/docker-active"
printf 'wheel docker\n' > "$WORK/state/groups"
check "estado ya resuelto no falla" run
check "estado ya resuelto no ejecuta nada" \
  [ -z "$(grep -E 'systemctl enable|usermod' "$WORK/log" || true)" ]

reset_state
FAKE_SUDO_OK=1 run
check "sin sudo no habilita ni modifica grupos" \
  [ -z "$(grep -E 'systemctl enable|usermod' "$WORK/log" || true)" ]
check "sin sudo el usuario no cambia de grupo" grep -qxF 'wheel audio' "$WORK/state/groups"

reset_state
if FAKE_SUDO_OK=1 RF_APPLY_FULL=1 run > /dev/null 2>&1; then
  fail "apply completo sin sudo debe fallar"
else
  pass "apply completo sin sudo falla"
fi

printf '\n%d passed, %d failed\n' "$PASS_COUNT" "$FAIL_COUNT"
[ "$FAIL_COUNT" -eq 0 ]
