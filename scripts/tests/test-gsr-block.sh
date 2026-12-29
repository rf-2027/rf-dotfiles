#!/usr/bin/env bash
# Bloqueo de gpu-screen-recorder: enforce idempotente y hook de chezmoi.
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
SCRIPT="$REPO_ROOT/scripts/rf-gsr-block"
HOOK_TMPL="$REPO_ROOT/run_onchange_after_72-install-gsr-block.sh.tmpl"

PASS_COUNT=0
FAIL_COUNT=0
pass() { PASS_COUNT=$((PASS_COUNT + 1)); printf '  [PASS] %s\n' "$1"; }
fail() { FAIL_COUNT=$((FAIL_COUNT + 1)); printf '  [FAIL] %s\n' "$1" >&2; }
check() { local d="$1"; shift; if "$@"; then pass "$d"; else fail "$d"; fi; }

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

UID_SELF="$(id -u)"
USER_SELF="$(id -un)"

mkdir -p "$WORK/bin" "$WORK/state" "$WORK/rundir/$UID_SELF"

# Socket real para que el chequeo -S del rundir pase.
python3 - "$WORK/rundir/$UID_SELF/bus" <<'PY' 2>/dev/null || true
import socket, sys
socket.socket(socket.AF_UNIX).bind(sys.argv[1])
PY

cat > "$WORK/bin/systemctl" <<'EOF'
#!/usr/bin/env bash
printf 'systemctl %s\n' "$*" >> "$FAKE_LOG"
while [[ "${1:-}" == --* ]]; do shift; done
cmd="${1:-}"; shift || true
while [[ "${1:-}" == --* ]]; do shift; done
unit="${1:-}"
case "$cmd" in
  is-enabled) [[ -f "$FAKE_STATE/enabled-$unit" ]] ;;
  is-active) [[ -f "$FAKE_STATE/active-$unit" ]] ;;
  disable) rm -f "$FAKE_STATE/enabled-$unit" "$FAKE_STATE/active-$unit" ;;
  mask|daemon-reload|start|stop) : ;;
esac
EOF

cat > "$WORK/bin/pacman" <<'EOF'
#!/usr/bin/env bash
printf 'pacman %s\n' "$*" >> "$FAKE_LOG"
case "${1:-}" in
  -Q) [[ -f "$FAKE_STATE/installed-${2:-}" ]] ;;
  -Rns) rm -f "$FAKE_STATE/installed-${3:-}" ;;
esac
EOF

cat > "$WORK/bin/loginctl" <<'EOF'
#!/usr/bin/env bash
if [[ "${1:-}" == "list-users" ]]; then
  cat "$FAKE_STATE/users" 2>/dev/null || true
fi
EOF

cat > "$WORK/bin/runuser" <<'EOF'
#!/usr/bin/env bash
printf 'runuser %s\n' "$*" >> "$FAKE_LOG"
while [[ "${1:-}" != "--" ]]; do shift; done
shift
exec "$@"
EOF

cat > "$WORK/bin/pkill" <<'EOF'
#!/usr/bin/env bash
printf 'pkill %s\n' "$*" >> "$FAKE_LOG"
exit 1
EOF

cat > "$WORK/bin/sudo" <<'EOF'
#!/usr/bin/env bash
if [[ "${1:-}" == "-n" && "${2:-}" == "true" ]]; then exit "${FAKE_SUDO_OK:-0}"; fi
if [[ "${1:-}" == "-n" ]]; then exit 1; fi
exec "$@"
EOF

cat > "$WORK/bin/install" <<'EOF'
#!/usr/bin/env bash
mode=""
src=""
dst=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    -Dm*) mode="${1#-Dm}"; shift ;;
    -D) shift ;;
    -m) mode="$2"; shift 2 ;;
    *)
      if [[ -z "$src" ]]; then src="$1"; else dst="$1"; fi
      shift
      ;;
  esac
done
mkdir -p "$(dirname "$dst")"
cp "$src" "$dst"
chmod "$mode" "$dst"
EOF

chmod +x "$WORK/bin/"* "$SCRIPT" "$HOOK_TMPL"

run_enforce() {
  : > "$WORK/log"
  PATH="$WORK/bin:$PATH" FAKE_LOG="$WORK/log" FAKE_STATE="$WORK/state" \
    RF_GSR_BLOCK_RUNDIR="$WORK/rundir" \
    bash "$SCRIPT" enforce
}

reset_state() {
  rm -f "$WORK/state/"* 2>/dev/null || true
  : > "$WORK/state/users"
}

check "el script existe y es ejecutable" [ -x "$SCRIPT" ]
check "el script es bash válido" bash -n "$SCRIPT"
check "el script no hardcodea /home/<user>" [ -z "$(grep -F '/home/' "$SCRIPT" || true)" ]
check "el timer barre cada 3 horas" grep -qx 'OnUnitActiveSec=3h' "$REPO_ROOT/scripts/systemd/rf-gsr-block.timer"
check "el timer corre al arrancar" grep -qx 'OnBootSec=3min' "$REPO_ROOT/scripts/systemd/rf-gsr-block.timer"
check "el servicio invoca enforce" grep -qx 'ExecStart=/usr/local/bin/rf-gsr-block enforce' "$REPO_ROOT/scripts/systemd/rf-gsr-block.service"
check "el servicio tiene timeout" grep -qx 'TimeoutStartSec=120' "$REPO_ROOT/scripts/systemd/rf-gsr-block.service"
check "systemctl --user va bajo timeout" grep -q 'timeout .*runuser' "$SCRIPT"

# --- Sin paquete ni servicio: no hace nada ----------------------------------
reset_state
run_enforce
check "sin paquete ni servicio no toca pacman" [ -z "$(grep 'pacman -Rns' "$WORK/log" || true)" ]
check "sin paquete ni servicio no toca systemctl" [ -z "$(grep 'systemctl' "$WORK/log" || true)" ]

# --- Solo paquete instalado: desinstala y enmascara -------------------------
reset_state
: > "$WORK/state/installed-gpu-screen-recorder"
run_enforce
check "paquete instalado se desinstala" grep -qx 'pacman -Rns --noconfirm gpu-screen-recorder' "$WORK/log"
check "paquete instalado se enmascara global" grep -q 'systemctl --global mask gpu-screen-recorder.service' "$WORK/log"

# --- Solo servicio de usuario activo: disable --now, sin pacman -------------
reset_state
printf '%s %s\n' "$UID_SELF" "$USER_SELF" > "$WORK/state/users"
: > "$WORK/state/active-gpu-screen-recorder.service"
run_enforce
check "servicio activo se deshabilita con --user" grep -q 'systemctl --user disable --now gpu-screen-recorder.service' "$WORK/log"
check "servicio activo se enmascara en el usuario" grep -q 'systemctl --user mask gpu-screen-recorder.service' "$WORK/log"
check "servicio activo sin paquete no desinstala" [ -z "$(grep 'pacman -Rns' "$WORK/log" || true)" ]

# --- Servicio enabled (no activo) también se deshabilita --------------------
reset_state
printf '%s %s\n' "$UID_SELF" "$USER_SELF" > "$WORK/state/users"
: > "$WORK/state/enabled-gpu-screen-recorder.service"
run_enforce
check "servicio enabled se deshabilita con --user" grep -q 'systemctl --user disable --now gpu-screen-recorder.service' "$WORK/log"

# --- Paquete + servicio: ambas acciones -------------------------------------
reset_state
printf '%s %s\n' "$UID_SELF" "$USER_SELF" > "$WORK/state/users"
: > "$WORK/state/enabled-gpu-screen-recorder.service"
: > "$WORK/state/installed-gpu-screen-recorder"
run_enforce
check "paquete y servicio: deshabilita" grep -q 'systemctl --user disable --now gpu-screen-recorder.service' "$WORK/log"
check "paquete y servicio: desinstala" grep -qx 'pacman -Rns --noconfirm gpu-screen-recorder' "$WORK/log"

# --- Usuario sin bus vivo: no se le corre systemctl --user ------------------
reset_state
printf '%s %s\n' "$UID_SELF" "$USER_SELF" > "$WORK/state/users"
: > "$WORK/state/enabled-gpu-screen-recorder.service"
mv "$WORK/rundir/$UID_SELF/bus" "$WORK/rundir/$UID_SELF/bus.bak"
: > "$WORK/state/installed-gpu-screen-recorder"
run_enforce
check "sin bus no invoca systemctl --user" [ -z "$(grep 'systemctl --user' "$WORK/log" || true)" ]
check "sin bus igual desinstala" grep -qx 'pacman -Rns --noconfirm gpu-screen-recorder' "$WORK/log"
mv "$WORK/rundir/$UID_SELF/bus.bak" "$WORK/rundir/$UID_SELF/bus"

# --- Hook de chezmoi ---------------------------------------------------------
check "hook de instalación existe" [ -f "$HOOK_TMPL" ]
check "hook de instalación no hardcodea /home/<user>" [ -z "$(grep -F '/home/' "$HOOK_TMPL" || true)" ]
check "hook está en .chezmoiignore para clavis-upstream" grep -qx '72-install-gsr-block.sh' "$REPO_ROOT/.chezmoiignore.tmpl"

if command -v chezmoi >/dev/null 2>&1; then
  chezmoi execute-template --source="$REPO_ROOT" < "$HOOK_TMPL" > "$WORK/hook.sh"
  chmod +x "$WORK/hook.sh"
  check "hook renderizado sin placeholders" [ -z "$(grep -F '{{' "$WORK/hook.sh" || true)" ]
  check "hook renderizado es bash válido" bash -n "$WORK/hook.sh"

  mkdir -p "$WORK/root/usr/local/bin" "$WORK/root/etc/systemd/system"

  : > "$WORK/log"
  PATH="$WORK/bin:$PATH" FAKE_LOG="$WORK/log" FAKE_STATE="$WORK/state" \
    FAKE_SUDO_OK=0 RF_GSR_BLOCK_PREFIX="$WORK/root" \
    bash "$WORK/hook.sh" > "$WORK/hook.out"
  check "hook instala el binario" [ -x "$WORK/root/usr/local/bin/rf-gsr-block" ]
  check "hook instala el service" [ -f "$WORK/root/etc/systemd/system/rf-gsr-block.service" ]
  check "hook instala el timer" [ -f "$WORK/root/etc/systemd/system/rf-gsr-block.timer" ]
  check "hook habilita el timer con --now" grep -q 'systemctl enable --now rf-gsr-block.timer' "$WORK/log"
  check "hook corre el enforce al instalar" grep -q 'systemctl start rf-gsr-block.service' "$WORK/log"

  : > "$WORK/log"
  nosudo_rc=0
  FAKE_SUDO_OK=1 PATH="$WORK/bin:$PATH" FAKE_LOG="$WORK/log" FAKE_STATE="$WORK/state" \
    bash "$WORK/hook.sh" > "$WORK/nosudo.out" || nosudo_rc=$?
  check "sin sudo el hook sale 0" [ "$nosudo_rc" -eq 0 ]
  check "sin sudo avisa" grep -qi 'sudo' "$WORK/nosudo.out"

  if FAKE_SUDO_OK=1 RF_APPLY_FULL=1 PATH="$WORK/bin:$PATH" FAKE_LOG="$WORK/log" FAKE_STATE="$WORK/state" \
    bash "$WORK/hook.sh" > /dev/null 2>&1; then
    fail "apply completo sin sudo debe fallar"
  else
    pass "apply completo sin sudo falla"
  fi
else
  fail "chezmoi no está instalado para validar el hook"
fi

printf '\n%d passed, %d failed\n' "$PASS_COUNT" "$FAIL_COUNT"
[[ "$FAIL_COUNT" -eq 0 ]]
