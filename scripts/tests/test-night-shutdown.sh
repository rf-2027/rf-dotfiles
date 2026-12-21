#!/usr/bin/env bash
# Apagado nocturno: ventana 23:45–05:00, avisos persistentes y hooks de chezmoi.
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
SCRIPT="$REPO_ROOT/scripts/rf-night-shutdown"
HOOK_TMPL="$REPO_ROOT/run_onchange_after_71-install-night-shutdown.sh.tmpl"
AFTER_HOOK="$REPO_ROOT/run_after_99-night-shutdown.sh"

PASS_COUNT=0
FAIL_COUNT=0
pass() { PASS_COUNT=$((PASS_COUNT + 1)); printf '  [PASS] %s\n' "$1"; }
fail() { FAIL_COUNT=$((FAIL_COUNT + 1)); printf '  [FAIL] %s\n' "$1" >&2; }
check() { local d="$1"; shift; if "$@"; then pass "$d"; else fail "$d"; fi; }

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

POWEROFF_LOG="$WORK/poweroff.log"
NOTIFY_LOG="$WORK/notify.log"

run_night() {
  : > "$POWEROFF_LOG"
  : > "$NOTIFY_LOG"
  RF_NIGHT_SHUTDOWN_NOW="$1" \
    RF_NIGHT_SHUTDOWN_POWEROFF="$WORK/poweroff.sh" \
    RF_NIGHT_SHUTDOWN_NOTIFY_LOG="$NOTIFY_LOG" \
    bash "$SCRIPT" "$2"
}

cat > "$WORK/poweroff.sh" <<EOF
#!/usr/bin/env bash
printf 'poweroff\n' >> "$POWEROFF_LOG"
EOF
chmod +x "$WORK/poweroff.sh" "$SCRIPT" "$HOOK_TMPL" "$AFTER_HOOK"

check "el script existe y es ejecutable" [ -x "$SCRIPT" ]
check "el script no hardcodea /home/<user>" [ -z "$(grep -F '/home/' "$SCRIPT" || true)" ]
check "timer de apagado a las 23:45" grep -Fqx 'OnCalendar=*-*-* 23:45:00' "$REPO_ROOT/scripts/systemd/rf-night-shutdown.timer"
check "aviso a las 23:30" grep -Fqx 'OnCalendar=*-*-* 23:30:00' "$REPO_ROOT/scripts/systemd/rf-night-warn15.timer"
check "aviso a las 23:40" grep -Fqx 'OnCalendar=*-*-* 23:40:00' "$REPO_ROOT/scripts/systemd/rf-night-warn5.timer"
check "los timers no son persistentes" grep -qx 'Persistent=false' "$REPO_ROOT/scripts/systemd/rf-night-shutdown.timer"
check "el servicio invoca enforce" grep -qx 'ExecStart=/usr/local/bin/rf-night-shutdown enforce' "$REPO_ROOT/scripts/systemd/rf-night-shutdown.service"

run_night 23:44 enforce
check "23:44 no apaga" [ ! -s "$POWEROFF_LOG" ]

run_night 23:45 enforce
check "23:45 apaga" grep -qx poweroff "$POWEROFF_LOG"

run_night 02:43 enforce
check "02:43 apaga" grep -qx poweroff "$POWEROFF_LOG"

run_night 04:59 enforce
check "04:59 apaga" grep -qx poweroff "$POWEROFF_LOG"

run_night 05:00 enforce
check "05:00 no apaga" [ ! -s "$POWEROFF_LOG" ]

run_night 12:00 enforce
check "mediodía no apaga" [ ! -s "$POWEROFF_LOG" ]

run_night 23:30 warn-15
check "aviso de 15 min no apaga" [ ! -s "$POWEROFF_LOG" ]
check "aviso de 15 min es persistente en el texto" grep -q '15 minutos' "$NOTIFY_LOG"
check "aviso de 15 min nombra las 23:45" grep -q '23:45' "$NOTIFY_LOG"

run_night 23:40 warn-5
check "aviso de 5 min no apaga" [ ! -s "$POWEROFF_LOG" ]
check "aviso de 5 min es persistente en el texto" grep -q '5 minutos' "$NOTIFY_LOG"

check "hook de instalación existe" [ -f "$HOOK_TMPL" ]
check "hook posterior existe y es ejecutable" [ -x "$AFTER_HOOK" ]
check "hook de instalación no hardcodea /home/<user>" [ -z "$(grep -F '/home/' "$HOOK_TMPL" || true)" ]
check "hook posterior no hardcodea /home/<user>" [ -z "$(grep -F '/home/' "$AFTER_HOOK" || true)" ]
check "el servicio de arranque se habilita sin --now" grep -q 'systemctl enable rf-night-shutdown.service' "$HOOK_TMPL"

if command -v chezmoi >/dev/null 2>&1; then
  chezmoi execute-template --source="$REPO_ROOT" < "$HOOK_TMPL" > "$WORK/hook.sh"
  chmod +x "$WORK/hook.sh"
  check "hook renderizado sin placeholders" [ -z "$(grep -F '{{' "$WORK/hook.sh" || true)" ]
  check "hook renderizado es bash válido" bash -n "$WORK/hook.sh"

  mkdir -p "$WORK/bin" "$WORK/root/usr/local/bin" "$WORK/root/etc/systemd/system"
  cat > "$WORK/bin/sudo" <<'EOF'
#!/usr/bin/env bash
if [[ "${1:-}" == "-n" && "${2:-}" == "true" ]]; then exit "${FAKE_SUDO_OK:-0}"; fi
if [[ "${1:-}" == "-n" ]]; then exit 1; fi
exec "$@"
EOF
  cat > "$WORK/bin/systemctl" <<'EOF'
#!/usr/bin/env bash
printf 'systemctl %s\n' "$*" >> "$FAKE_LOG"
cmd="${1:-}"; shift || true
case "$cmd" in
  is-enabled|is-active)
    unit="${1:-}"
    [[ "$unit" == "--quiet" ]] && unit="${2:-}"
    [[ -f "$FAKE_STATE/$unit" ]]
    ;;
  enable)
    while [[ "${1:-}" == -* ]]; do shift; done
    printf 'enabled\n' > "$FAKE_STATE/${1:-}"
    ;;
  daemon-reload|start) : ;;
esac
EOF
  cat > "$WORK/bin/install" <<'EOF'
#!/usr/bin/env bash
# install -DmMODE SRC DST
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
  chmod +x "$WORK/bin/sudo" "$WORK/bin/systemctl" "$WORK/bin/install"

  : > "$WORK/log"
  mkdir -p "$WORK/state"
  PATH="$WORK/bin:$PATH" FAKE_LOG="$WORK/log" FAKE_STATE="$WORK/state" \
    FAKE_SUDO_OK=0 RF_NIGHT_SHUTDOWN_PREFIX="$WORK/root" \
    bash "$WORK/hook.sh" > "$WORK/hook.out"
  check "hook instala el binario" [ -x "$WORK/root/usr/local/bin/rf-night-shutdown" ]
  check "hook instala el timer de las 23:45" [ -f "$WORK/root/etc/systemd/system/rf-night-shutdown.timer" ]
  check "hook habilita el servicio de arranque" grep -q 'systemctl enable rf-night-shutdown.service' "$WORK/log"
  check "hook no arranca el servicio de apagado al instalar" [ -z "$(grep 'systemctl enable --now rf-night-shutdown.service' "$WORK/log" || true)" ]
  check "hook habilita el timer de apagado" grep -q 'systemctl enable --now rf-night-shutdown.timer' "$WORK/log"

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
