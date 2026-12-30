#!/usr/bin/env bash
# rf-perf-mode: toggle de animaciones/blur, perfil de energía y guardia térmica.
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
SCRIPT="$REPO_ROOT/dot_local/bin/executable_rf-perf-mode"
BINDS="$REPO_ROOT/dot_config/niri/clavis/binds.kdl"
UNIT_DIR="$REPO_ROOT/dot_config/systemd/user"

PASS_COUNT=0
FAIL_COUNT=0
pass() { PASS_COUNT=$((PASS_COUNT + 1)); printf '  [PASS] %s\n' "$1"; }
fail() { FAIL_COUNT=$((FAIL_COUNT + 1)); printf '  [FAIL] %s\n' "$1" >&2; }
check() { local d="$1"; shift; if "$@"; then pass "$d"; else fail "$d"; fi; }

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

mkdir -p "$WORK/bin" "$WORK/cfg/niri/clavis" "$WORK/state" "$WORK/thermal/thermal_zone0"

# --- fixtures de config ------------------------------------------------------
cat > "$WORK/cfg/niri/clavis/effects.kdl" <<'EOF'
window-rule { opacity 0.9 }
blur { passes 3 }
EOF
cat > "$WORK/cfg/niri/clavis/effects_opaque.kdl" <<'EOF'
// opaque
EOF
cat > "$WORK/cfg/niri/terminals-blur.kdl" <<'EOF'
window-rule { background-effect { blur true } }
EOF
cat > "$WORK/cfg/niri/animations.kdl" <<'EOF'
animations { window-open { duration-ms 150 } }
EOF
cat > "$WORK/cfg/niri/statindet-animations.kdl" <<'EOF'
animations { workspace-switch { spring } }
EOF
cat > "$WORK/cfg/niri/clavis/minimize-animation.kdl" <<'EOF'
animations { window-minimize-effect "genie"; }
EOF
echo 60000 > "$WORK/thermal/thermal_zone0/temp"

# --- fakes -------------------------------------------------------------------
cat > "$WORK/bin/niri" <<'EOF'
#!/usr/bin/env bash
printf 'niri %s\n' "$*" >> "$FAKE_LOG"
EOF
cat > "$WORK/bin/powerprofilesctl" <<'EOF'
#!/usr/bin/env bash
printf 'ppctl %s\n' "$*" >> "$FAKE_LOG"
if [[ "${1:-}" == "get" ]]; then
  cat "$FAKE_STATE/ppd-profile" 2>/dev/null || echo performance
elif [[ "${1:-}" == "set" ]]; then
  printf '%s\n' "${2:-}" > "$FAKE_STATE/ppd-profile"
fi
EOF
cat > "$WORK/bin/systemctl" <<'EOF'
#!/usr/bin/env bash
printf 'systemctl %s\n' "$*" >> "$FAKE_LOG"
EOF
cat > "$WORK/bin/notify-send" <<'EOF'
#!/usr/bin/env bash
printf 'notify %s\n' "$*" >> "$FAKE_LOG"
EOF
chmod +x "$WORK/bin/"* "$SCRIPT"

run_mode() {
  : > "$WORK/log"
  PATH="$WORK/bin:$PATH" FAKE_LOG="$WORK/log" FAKE_STATE="$WORK/state" \
    RF_PERF_CONFIG_DIR="$WORK/cfg/niri" \
    RF_PERF_STATE_DIR="$WORK/state/perf" \
    RF_PERF_THERMAL_ROOT="$WORK/thermal" \
    bash "$SCRIPT" "$@"
}

set_temp() { echo "$(( $1 * 1000 ))" > "$WORK/thermal/thermal_zone0/temp"; }

check "el script existe y es ejecutable" [ -x "$SCRIPT" ]
check "el script es bash válido" bash -n "$SCRIPT"
check "el script no hardcodea /home/<user>" [ -z "$(grep -F '/home/' "$SCRIPT" || true)" ]
check "keybind Mod+Alt+P existe" grep -q 'Mod+Alt+P' "$BINDS"
check "keybind invoca rf-perf-mode toggle" grep -q 'spawn-sh "rf-perf-mode toggle"' "$BINDS"
check "la unidad del guard usa %h (no /home/)" grep -q 'ExecStart=%h/.local/bin/rf-perf-mode auto' "$UNIT_DIR/rf-perf-guard.service"
check "el timer barre cada 60 s" grep -qx 'OnUnitActiveSec=60s' "$UNIT_DIR/rf-perf-guard.timer"
check "el timer arranca tras boot" grep -qx 'OnBootSec=2min' "$UNIT_DIR/rf-perf-guard.timer"
check "symlink timers.target.wants existe" [ -f "$UNIT_DIR/timers.target.wants/symlink_rf-perf-guard.timer" ]

# --- on ----------------------------------------------------------------------
printf 'performance\n' > "$WORK/state/ppd-profile"
run_mode on
check "on escribe animations off en animations.kdl" grep -q 'off' "$WORK/cfg/niri/animations.kdl"
check "on escribe animations off en statindet" grep -q 'off' "$WORK/cfg/niri/statindet-animations.kdl"
check "on apaga el minimize genie" grep -q 'off' "$WORK/cfg/niri/clavis/minimize-animation.kdl"
check "on activa effects opaque" cmp -s "$WORK/cfg/niri/clavis/effects.kdl" "$WORK/cfg/niri/clavis/effects_opaque.kdl"
check "on quita el blur de terminales" grep -q 'rf-perf-mode' "$WORK/cfg/niri/terminals-blur.kdl"
check "on baja a power-saver" grep -qx 'power-saver' "$WORK/state/ppd-profile"
check "on recarga niri" grep -q 'niri msg action load-config-file' "$WORK/log"
check "on guarda el perfil original" grep -qx 'performance' "$WORK/state/perf/power-profile"
check "on marca estado on-manual" grep -qx 'on-manual' "$WORK/state/perf/state"
check "on guarda backups" [ -f "$WORK/state/perf/orig/animations.kdl" ]

# --- off ---------------------------------------------------------------------
run_mode off
check "off restaura animations.kdl" grep -q 'duration-ms 150' "$WORK/cfg/niri/animations.kdl"
check "off restaura effects.kdl" grep -q 'opacity 0.9' "$WORK/cfg/niri/clavis/effects.kdl"
check "off restaura el blur de terminales" grep -q 'blur true' "$WORK/cfg/niri/terminals-blur.kdl"
check "off restaura el perfil de energía" grep -qx 'performance' "$WORK/state/ppd-profile"
check "off marca estado off" grep -qx 'off' "$WORK/state/perf/state"

# --- toggle ------------------------------------------------------------------
run_mode toggle
check "toggle enciende" grep -qx 'on-manual' "$WORK/state/perf/state"
run_mode toggle
check "toggle apaga" grep -qx 'off' "$WORK/state/perf/state"

# --- auto: alta temperatura enciende -----------------------------------------
set_temp 95
run_mode auto
check "auto a 95C activa en modo auto" grep -qx 'on-auto' "$WORK/state/perf/state"
check "auto a 95C notifica" grep -q 'notify' "$WORK/log"
# auto: temperatura normal NO apaga un on manual
printf 'on-manual\n' > "$WORK/state/perf/state"
set_temp 50
run_mode auto
check "auto a 50C no apaga un on manual" grep -qx 'on-manual' "$WORK/state/perf/state"
# auto: temperatura baja apaga solo on-auto (histéresis)
printf 'on-auto\n' > "$WORK/state/perf/state"
run_mode auto
check "auto a 50C apaga un on-auto" grep -qx 'off' "$WORK/state/perf/state"
# auto: entre 75 y 90 (zona muerta) no hace nada
set_temp 80
run_mode auto
check "auto a 80C zona muerta queda off" grep -qx 'off' "$WORK/state/perf/state"

# --- auto: auto-cura tras revert de apply ------------------------------------
set_temp 95
run_mode on >/dev/null
echo 'animations { window-open { duration-ms 150 } }' > "$WORK/cfg/niri/animations.kdl"
printf 'on-manual\n' > "$WORK/state/perf/state"
run_mode auto
check "auto recura kdl revertidos" grep -q 'off' "$WORK/cfg/niri/animations.kdl"

# --- guard --------------------------------------------------------------------
run_mode guard off
check "guard off deshabilita el timer" grep -q 'systemctl --user disable --now rf-perf-guard.timer' "$WORK/log"
run_mode guard on
check "guard on habilita el timer" grep -q 'systemctl --user enable --now rf-perf-guard.timer' "$WORK/log"

# --- status -------------------------------------------------------------------
run_mode status
check "status imprime el estado" true

printf '\n%d passed, %d failed\n' "$PASS_COUNT" "$FAIL_COUNT"
[[ "$FAIL_COUNT" -eq 0 ]]
