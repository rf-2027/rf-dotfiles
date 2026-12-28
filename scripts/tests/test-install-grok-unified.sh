#!/usr/bin/env bash
# ==============================================================================
# test-install-grok-unified.sh — CLI unificada de Grok Build (sin red).
# Purge de grok-cli, skip de descarga si el layout ya está, reparación de
# ~/.local/bin/agent, exclusiones chezmoi y RF_APPLY_FULL.
# ==============================================================================
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
HOOK="$REPO_ROOT/run_after_00-install-grok-unified.sh.tmpl"
PACKAGES_JSON="$REPO_ROOT/.chezmoidata/packages.json"
AGENTS_DOC="$REPO_ROOT/AGENTS.md"
IGNORE="$REPO_ROOT/.chezmoiignore.tmpl"

PASS_COUNT=0
FAIL_COUNT=0
pass() { PASS_COUNT=$((PASS_COUNT + 1)); printf '  [PASS] %s\n' "$1"; }
fail() { FAIL_COUNT=$((FAIL_COUNT + 1)); printf '  [FAIL] %s\n' "$1" >&2; }
check() { local d="$1"; shift; if "$@"; then pass "$d"; else fail "$d"; fi; }

for tool in chezmoi jq bash; do
  command -v "$tool" >/dev/null || { echo "falta $tool" >&2; exit 1; }
done

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
: > "$WORK/managed.toml"

check "hook existe y es ejecutable" [ -x "$HOOK" ]
check "hook corre en cada apply (run_after_00)" \
  [ "$(basename "$HOOK")" = "run_after_00-install-grok-unified.sh.tmpl" ]
check "hook no es run_onchange" [ -z "$(basename "$HOOK" | grep -F onchange || true)" ]
check "hook sin rutas /home/<user>" [ -z "$(grep -F '/home/' "$HOOK" || true)" ]
check "hook ordena antes de configure-agent-mcps" \
  [ "00-install-grok-unified.sh" '<' "configure-agent-mcps.sh" ]
check "packages.json no declara grok-cli" \
  [ -z "$(jq -r '.packages | to_entries[] | .value[]' "$PACKAGES_JSON" | grep -Fx 'grok-cli' || true)" ]
check "packages.json conserva grok-bot" \
  grep -Fxq grok-bot <(jq -r '.packages.personal[]' "$PACKAGES_JSON")
check "symlink_agent eliminado" [ ! -e "$REPO_ROOT/dot_local/bin/symlink_agent" ]
check "AGENTS.md documenta el canal unificado" \
  grep -Fq 'run_after_00-install-grok-unified.sh.tmpl' "$AGENTS_DOC"
check "chezmoiignore omite el hook para guest" \
  grep -F -q '00-install-grok-unified.sh' "$IGNORE"

# bash -n / shellcheck van sobre el hook renderizado más abajo.

managed_scripts() {
  CHEZMOI_PROFILE="$1" chezmoi managed \
    --source="$REPO_ROOT" \
    --config="$WORK/managed.toml" \
    --persistent-state="$WORK/managed-$1.boltdb" \
    --include=scripts -p relative
}

managed_files() {
  CHEZMOI_PROFILE="$1" chezmoi managed \
    --source="$REPO_ROOT" \
    --config="$WORK/managed.toml" \
    --persistent-state="$WORK/managed-files-$1.boltdb" \
    --include=files -p relative
}

for profile in clavis omarchy nyxuri; do
  check "$profile incluye 00-install-grok-unified.sh" \
    grep -Fxq '00-install-grok-unified.sh' <(managed_scripts "$profile")
  check "$profile no gestiona .local/bin/agent" \
    [ -z "$(managed_files "$profile" | grep -Fx '.local/bin/agent' || true)" ]
  check "$profile no gestiona .local/bin/grok" \
    [ -z "$(managed_files "$profile" | grep -Fx '.local/bin/grok' || true)" ]
done
check "clavis-upstream excluye 00-install-grok-unified.sh" \
  [ -z "$(managed_scripts clavis-upstream | grep -F '00-install-grok-unified.sh' || true)" ]

render_hook() {
  local h="$1" user="$2"
  HOME="$h" chezmoi execute-template \
    --source="$REPO_ROOT" \
    --override-data "{\"chezmoi\":{\"username\":\"$user\",\"homeDir\":\"$h\"}}" \
    < "$HOOK" > "$h/hook.sh"
  chmod +x "$h/hook.sh"
}

write_fakes() {
  local h="$1" allow_sudo="$2"
  mkdir -p "$h/bin" "$h/state"
  cat > "$h/bin/pacman" << EOF
#!/usr/bin/env bash
printf 'pacman %s\n' "\$*" >> "$h/state/pacman.log"
if [[ "\${1:-}" == "-Qi" && "\${2:-}" == "grok-cli" ]]; then
  if [[ -f "$h/state/grok-cli.installed" ]]; then
    echo "Name            : grok-cli"
    exit 0
  fi
  exit 1
fi
if [[ "\${1:-}" == "-Rns" ]]; then
  rm -f "$h/state/grok-cli.installed"
  exit 0
fi
exit 0
EOF
  cat > "$h/bin/sudo" << EOF
#!/usr/bin/env bash
printf 'sudo %s\n' "\$*" >> "$h/state/sudo.log"
if [[ "\${1:-}" == "-n" && "\${2:-}" == "true" ]]; then
  if [[ -f "$h/state/allow_sudo" ]]; then
    exit 0
  fi
  exit 1
fi
if [[ "\${1:-}" == "-n" ]]; then
  shift
fi
exec "\$@"
EOF
  cat > "$h/fake-install.sh" << EOF
#!/usr/bin/env bash
set -euo pipefail
printf 'install.sh\n' >> "$h/state/install.log"
mkdir -p "\$HOME/.grok/bin" "\$HOME/.local/bin"
cat > "\$HOME/.grok/bin/agent-host" << 'INNER'
#!/usr/bin/env bash
echo "grok 0.1.0 fake"
INNER
chmod +x "\$HOME/.grok/bin/agent-host"
ln -sfn agent-host "\$HOME/.grok/bin/grok"
ln -sfn agent-host "\$HOME/.grok/bin/agent"
ln -sfn agent-host "\$HOME/.grok/bin/gork"
ln -sfn "\$HOME/.grok/bin/agent-host" "\$HOME/.local/bin/agent-host"
ln -sfn "\$HOME/.grok/bin/grok" "\$HOME/.local/bin/grok"
ln -sfn "\$HOME/.grok/bin/agent" "\$HOME/.local/bin/agent"
mkdir -p "\$HOME/.grok"
cat > "\$HOME/.grok/config.toml" << 'CFG'
[cli]
channel = "unified"
installer = "internal"
CFG
EOF
  chmod +x "$h/bin/pacman" "$h/bin/sudo" "$h/fake-install.sh"
  if [[ "$allow_sudo" == 1 ]]; then
    : > "$h/state/allow_sudo"
  fi
}

run_hook() {
  local h="$1"
  env -u RF_APPLY_FULL HOME="$h" PATH="$h/bin:/usr/bin:/bin" \
    GROK_UNIFIED_INSTALL_SH="$h/fake-install.sh" \
    bash "$h/hook.sh"
}

# --- guest sale sin instalar --------------------------------------------------
h="$(mktemp -d "$WORK/guest.XXXX")"
render_hook "$h" guest
check "guest render omite instalación" grep -Fq 'CLI unificada de Grok omitida' "$h/hook.sh"
check "guest termina con 0" bash "$h/hook.sh"

# --- primera instalación: purge + install.sh ----------------------------------
h="$(mktemp -d "$WORK/first.XXXX")"
render_hook "$h" niri
write_fakes "$h" 1
: > "$h/state/grok-cli.installed"
check "primera corrida termina con 0" run_hook "$h"
check "primera corrida desinstala grok-cli" \
  grep -Fq 'pacman -Rns --noconfirm grok-cli' "$h/state/pacman.log"
check "primera corrida corre el instalador" [ -s "$h/state/install.log" ]
check "primera corrida deja agent-host" [ -x "$h/.grok/bin/agent-host" ]
check "primera corrida enlaza grok" [ -L "$h/.local/bin/grok" ]
check "primera corrida enlaza agent" [ -L "$h/.local/bin/agent" ]
check "agent no apunta a grok-build" \
  [ "$(readlink "$h/.local/bin/agent")" != "grok-build" ]

# --- segunda corrida: no re-descarga ------------------------------------------
: > "$h/state/install.log"
: > "$h/state/pacman.log"
check "segunda corrida termina con 0" run_hook "$h"
check "segunda corrida no corre el instalador" [ ! -s "$h/state/install.log" ]
check "segunda corrida no vuelve a pacman -R" \
  [ -z "$(grep -F -- '-Rns' "$h/state/pacman.log" || true)" ]

# --- repair de agent -> grok-build sin re-descargar ---------------------------
h="$(mktemp -d "$WORK/repair.XXXX")"
render_hook "$h" niri
write_fakes "$h" 1
mkdir -p "$h/.grok/bin" "$h/.local/bin"
cat > "$h/.grok/bin/agent-host" << 'EOF'
#!/usr/bin/env bash
echo "grok 0.1.0 fake"
EOF
chmod +x "$h/.grok/bin/agent-host"
ln -sfn agent-host "$h/.grok/bin/grok"
ln -sfn "$h/.grok/bin/grok" "$h/.local/bin/grok"
ln -sfn grok-build "$h/.local/bin/agent"
check "repair: termina con 0" run_hook "$h"
check "repair: no corre el instalador" [ ! -s "$h/state/install.log" ]
check "repair: agent deja de apuntar a grok-build" \
  [ "$(readlink "$h/.local/bin/agent")" != "grok-build" ]
check "repair: agent apunta al unificado" \
  grep -E 'agent-host|/agent$' <<<"$(readlink "$h/.local/bin/agent")"

# --- grok-cli instalado sin sudo: avisa y sigue (sin RF_APPLY_FULL) -----------
h="$(mktemp -d "$WORK/nosudo.XXXX")"
render_hook "$h" niri
write_fakes "$h" 0
: > "$h/state/grok-cli.installed"
check "sin sudo: termina con 0" run_hook "$h"
check "sin sudo: avisa y no hace -Rns" \
  [ -z "$(grep -F -- '-Rns' "$h/state/pacman.log" || true)" ]
check "sin sudo: igual instala el unificado" [ -x "$h/.grok/bin/agent-host" ]

# --- grok-cli instalado sin sudo + RF_APPLY_FULL=1: falla ---------------------
h="$(mktemp -d "$WORK/full.XXXX")"
render_hook "$h" niri
write_fakes "$h" 0
: > "$h/state/grok-cli.installed"
rc=0
HOME="$h" PATH="$h/bin:/usr/bin:/bin" GROK_UNIFIED_INSTALL_SH="$h/fake-install.sh" \
  RF_APPLY_FULL=1 bash "$h/hook.sh" >/dev/null 2>&1 || rc=$?
check "RF_APPLY_FULL sin sudo: falla" [ "$rc" -ne 0 ]
check "RF_APPLY_FULL sin sudo: no corre el instalador" [ ! -s "$h/state/install.log" ]

if command -v shellcheck >/dev/null 2>&1; then
  rendered="$WORK/shellcheck-hook.sh"
  chezmoi execute-template \
    --source="$REPO_ROOT" \
    --override-data '{"chezmoi":{"username":"niri","homeDir":"/tmp/rf-grok-unified-test"}}' \
    < "$HOOK" > "$rendered"
  check "hook renderizado pasa shellcheck" shellcheck "$rendered"
fi

printf '\n%d passed, %d failed\n' "$PASS_COUNT" "$FAIL_COUNT"
[ "$FAIL_COUNT" -eq 0 ]
