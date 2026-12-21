#!/usr/bin/env bash
# shellcheck disable=SC2016
# ==============================================================================
# test-deepseek-harness-zcode.sh — Lanzador DeepSeek Harness y upgrade de zcode.
#
# Sandbox: no toca $HOME ni /etc.
# ==============================================================================
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
DESKTOP="$REPO_ROOT/dot_local/share/applications/deepseek-harness.desktop"
STACK="$REPO_ROOT/dot_local/bin/executable_rf-stack-update"
AGENTS_DOC="$REPO_ROOT/AGENTS.md"

PASS_COUNT=0
FAIL_COUNT=0
pass() { PASS_COUNT=$((PASS_COUNT + 1)); printf '  [PASS] %s\n' "$1"; }
fail() { FAIL_COUNT=$((FAIL_COUNT + 1)); printf '  [FAIL] %s\n' "$1" >&2; }
check() { local d="$1"; shift; if "$@"; then pass "$d"; else fail "$d"; fi; }

for tool in chezmoi bash; do
  command -v "$tool" >/dev/null || { echo "falta $tool" >&2; exit 1; }
done

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
: > "$WORK/chezmoi.toml"

check "lanzador existe" [ -f "$DESKTOP" ]
check "lanzador sin rutas /home/<user>" \
  [ -z "$(grep -F '/home/' "$DESKTOP" 2>/dev/null || true)" ]
check "Name=DeepSeek Harness" grep -Fxq 'Name=DeepSeek Harness' "$DESKTOP"
check "Exec con DSH_DESKTOP_GLASS y binario en /opt" \
  grep -Fxq 'Exec=env DSH_DESKTOP_GLASS=1 "/opt/deepseek-harness-desktop/deepseek-harness" %U' "$DESKTOP"
check "Icon=deepseek-harness" grep -Fxq 'Icon=deepseek-harness' "$DESKTOP"
check "StartupWMClass=deepseek-harness" grep -Fxq 'StartupWMClass=deepseek-harness' "$DESKTOP"
check "Terminal=false" grep -Fxq 'Terminal=false' "$DESKTOP"
check "Type=Application" grep -Fxq 'Type=Application' "$DESKTOP"
check "MimeType dsh" grep -Fxq 'MimeType=x-scheme-handler/dsh;' "$DESKTOP"
check "Categories=Development;" grep -Fxq 'Categories=Development;' "$DESKTOP"

check "rf-stack-update existe y es ejecutable" [ -x "$STACK" ]
check "rf-stack-update sin rutas /home/<user>" \
  [ -z "$(grep -F '/home/' "$STACK" 2>/dev/null || true)" ]
check "rf-stack-update pasa bash -n" bash -n "$STACK"
if command -v shellcheck >/dev/null 2>&1; then
  check "rf-stack-update pasa shellcheck" shellcheck "$STACK"
fi
check "cabecera menciona zcode" grep -q 'zcode' "$STACK"
check "upgrade_pkg zcode dentro del bloque pacman" \
  awk '
    /if refresh_pacman; then/ { in_block = 1 }
    in_block && /upgrade_pkg zcode/ { found = 1 }
    in_block && /^fi$/ { exit }
    END { exit found ? 0 : 1 }
  ' "$STACK"
check "dsh-desktop-linux no usa upgrade_pkg" \
  [ -z "$(grep -F 'upgrade_pkg dsh-desktop-linux' "$STACK" || true)" ]
check "upgrade_dsh_desktop está en rf-stack-update" \
  grep -Fq 'upgrade_dsh_desktop' "$STACK"

check "AGENTS.md documenta el lanzador DeepSeek Harness" \
  grep -Fq 'deepseek-harness.desktop' "$AGENTS_DOC"
check "AGENTS.md documenta zcode en rf-stack-update" \
  grep -Fq '`zcode`' "$AGENTS_DOC"

dump_managed() {
  local profile="$1"
  local dest="$2"
  CHEZMOI_PROFILE="$profile" chezmoi managed \
    --source="$REPO_ROOT" \
    --config="$WORK/chezmoi.toml" \
    --persistent-state="$WORK/state.boltdb" \
    --include=files -p relative > "$dest"
}

assert_has_line() { grep -Fxq "$2" "$1"; }
assert_no_line() { ! grep -Fxq "$2" "$1"; }

for profile in clavis omarchy nyxuri clavis-upstream; do
  dump_managed "$profile" "$WORK/files-$profile.txt"
done

check "clavis gestiona .local/share/applications/deepseek-harness.desktop" \
  assert_has_line "$WORK/files-clavis.txt" '.local/share/applications/deepseek-harness.desktop'
for profile in omarchy nyxuri clavis-upstream; do
  check "$profile excluye .local/share/applications/deepseek-harness.desktop" \
    assert_no_line "$WORK/files-$profile.txt" '.local/share/applications/deepseek-harness.desktop'
done

printf '\n%d passed, %d failed\n' "$PASS_COUNT" "$FAIL_COUNT"
[ "$FAIL_COUNT" -eq 0 ]
