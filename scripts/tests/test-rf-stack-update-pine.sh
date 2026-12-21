#!/usr/bin/env bash
# shellcheck disable=SC1090,SC1091,SC2016
# ==============================================================================
# test-rf-stack-update-pine.sh — upgrade_pine en rf-stack-update (stub aislado).
#
# Sandbox: no toca $HOME, /z ni Pine real. El updater y el AppImage viven en
# mktemp -d vía RF_PINE_UPDATER y RF_PINE_APPIMAGE_LINK.
# ==============================================================================
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
STACK="$REPO_ROOT/dot_local/bin/executable_rf-stack-update"
SERVICE="$REPO_ROOT/dot_config/systemd/user/rf-stack-update.service"
AGENTS_DOC="$REPO_ROOT/AGENTS.md"

PASS_COUNT=0
FAIL_COUNT=0
pass() { PASS_COUNT=$((PASS_COUNT + 1)); printf '  [PASS] %s\n' "$1"; }
fail() { FAIL_COUNT=$((FAIL_COUNT + 1)); printf '  [FAIL] %s\n' "$1" >&2; }
check() { local d="$1"; shift; if "$@"; then pass "$d"; else fail "$d"; fi; }

check "rf-stack-update existe y es ejecutable" [ -x "$STACK" ]
check "rf-stack-update pasa bash -n" bash -n "$STACK"
if command -v shellcheck >/dev/null 2>&1; then
  check "rf-stack-update pasa shellcheck" shellcheck "$STACK"
fi
check "cabecera documenta pine y update-pine.sh" \
  grep -Fq 'pine           haku-subq-setup/bin/update-pine.sh (AppImage + TUI)' "$STACK"
check "--help cubre la línea de pine" \
  grep -Fq 'sed -n '\''2,10p'\''' "$STACK"
check "upgrade_pine se invoca fuera del bloque pacman" \
  awk '
    /upgrade_pine$/ { found = 1 }
    /if refresh_pacman; then/ { in_pacman = 1 }
    in_pacman && /upgrade_pine/ { found = 0 }
    END { exit found ? 0 : 1 }
  ' "$STACK"
check "servicio conserva /usr/bin en PATH (sudo del updater)" \
  grep -Eq '^Environment=PATH=.*:/usr/bin:/bin$' "$SERVICE"
check "AGENTS.md documenta pine en rf-stack-update" \
  grep -Fq '`pine`' "$AGENTS_DOC"

source "$STACK"

TMPDIR_TEST="$(mktemp -d)"
trap 'rm -rf "$TMPDIR_TEST"' EXIT

PINE_DIR="$TMPDIR_TEST/appimages/pine"
mkdir -p "$PINE_DIR"
LINK="$PINE_DIR/Pine.AppImage"
export RF_PINE_APPIMAGE_LINK="$LINK"

point_link() {
  ln -sfn "Pine-$1-x86_64.AppImage" "$LINK"
}

run_upgrade_to() {
  local dest=$1
  updated=()
  failed=()
  upgrade_pine >"$dest" 2>&1
}

# --- 1) updater ausente → note_skip ------------------------------------------
export RF_PINE_UPDATER="$TMPDIR_TEST/no-existe/update-pine.sh"
point_link "0.96.0"
run_upgrade_to "$TMPDIR_TEST/out1"
check "sin updater: note_skip" grep -q 'update-pine.sh no encontrado' "$TMPDIR_TEST/out1"
check "sin updater: no anota fallo" [ "${#failed[@]}" -eq 0 ]
check "sin updater: no anota actualización" [ "${#updated[@]}" -eq 0 ]

# --- 2) versión cambia 0.96.0 → 0.98.0 → note_update --------------------------
UPDATER="$TMPDIR_TEST/update-pine.sh"
cat >"$UPDATER" <<'STUB'
#!/usr/bin/env bash
set -euo pipefail
ln -sfn "Pine-0.98.0-x86_64.AppImage" "$RF_PINE_APPIMAGE_LINK"
STUB
chmod +x "$UPDATER"
export RF_PINE_UPDATER="$UPDATER"
point_link "0.96.0"
run_upgrade_to "$TMPDIR_TEST/out2"
check "upgrade: invocó el stub (enlace 0.98.0)" \
  [ "$(readlink "$LINK")" = "Pine-0.98.0-x86_64.AppImage" ]
check "upgrade: note_update 0.96.0 → 0.98.0" \
  grep -qE 'pine[[:space:]]+0\.96\.0 → 0\.98\.0' "$TMPDIR_TEST/out2"
check "upgrade: anota actualización" [ "${#updated[@]}" -eq 1 ]
check "upgrade: no anota fallo" [ "${#failed[@]}" -eq 0 ]

# --- 3) versión igual → note_same --------------------------------------------
cat >"$UPDATER" <<'STUB'
#!/usr/bin/env bash
set -euo pipefail
exit 0
STUB
chmod +x "$UPDATER"
point_link "0.98.0"
run_upgrade_to "$TMPDIR_TEST/out3"
check "igual: note_same 0.98.0" grep -qE 'pine[[:space:]]+0\.98\.0$' "$TMPDIR_TEST/out3"
check "igual: no anota actualización" [ "${#updated[@]}" -eq 0 ]
check "igual: no anota fallo" [ "${#failed[@]}" -eq 0 ]
check "igual: no menciona FALLÓ" grep -qv 'FALLÓ' "$TMPDIR_TEST/out3"

# --- 4) updater falla (exit != 0) → note_fail --------------------------------
cat >"$UPDATER" <<'STUB'
#!/usr/bin/env bash
exit 2
STUB
chmod +x "$UPDATER"
point_link "0.98.0"
run_upgrade_to "$TMPDIR_TEST/out4"
check "fallo: note_fail" \
  grep -qE 'pine[[:space:]]+FALLÓ: update-pine.sh salió distinto de 0' "$TMPDIR_TEST/out4"
check "fallo: anota pine en failed" [ "${failed[*]:-}" = pine ]
check "fallo: no anota actualización" [ "${#updated[@]}" -eq 0 ]
check "fallo: no toca el enlace" [ "$(readlink "$LINK")" = "Pine-0.98.0-x86_64.AppImage" ]

printf '\n%d passed, %d failed\n' "$PASS_COUNT" "$FAIL_COUNT"
[[ "$FAIL_COUNT" -eq 0 ]]
