#!/usr/bin/env bash
# ==============================================================================
# test-default-media-viewer.sh — rf-omaview como visor por defecto.
#
# Verifica en sandbox (sin tocar $HOME):
# - dot_config/mimeapps.list ya no referencia imv-dir.desktop y manda todos los
#   tipos de medios (image/*, video/*, audio/* y application/ogg) a
#   rf-omaview.desktop.
# - Los tipos coinciden con los declarados por el .desktop del fork cuando está
#   instalado (rf-omaview.desktop o, todavía, omaview.desktop).
# - dot_config/rf-omaview/config.json fija moveDirectory=/z/wallpaper-collection
#   y favoriteDirectory=/z/wallpaper-collection/favorites.
# - .chezmoidata/packages.json declara rf-omaview y conserva imv (quicklook).
# - rf-stack-update mantiene rf-omaview actualizado.
# - AGENTS.md documenta el cambio.
# ==============================================================================
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
MIMEAPPS="$REPO_ROOT/dot_config/mimeapps.list"
PACKAGES="$REPO_ROOT/.chezmoidata/packages.json"
CONFIG="$REPO_ROOT/dot_config/rf-omaview/config.json"
STACK_UPDATE="$REPO_ROOT/dot_local/bin/executable_rf-stack-update"
AGENTS_DOC="$REPO_ROOT/AGENTS.md"
EXPECTED_DESKTOP="rf-omaview.desktop"
DESKTOP_FILE=""
for candidate in /usr/share/applications/rf-omaview.desktop /usr/share/applications/omaview.desktop; do
  [[ -f "$candidate" ]] && { DESKTOP_FILE="$candidate"; break; }
done

PASS_COUNT=0
FAIL_COUNT=0
pass() { PASS_COUNT=$((PASS_COUNT + 1)); printf '  [PASS] %s\n' "$1"; }
fail() { FAIL_COUNT=$((FAIL_COUNT + 1)); printf '  [FAIL] %s\n' "$1" >&2; }
check() { local d="$1"; shift; if "$@"; then pass "$d"; else fail "$d"; fi; }

check "mimeapps.list existe" [ -f "$MIMEAPPS" ]
check "mimeapps.list sin imv-dir.desktop" \
  [ -z "$(grep -F 'imv-dir.desktop' "$MIMEAPPS" 2>/dev/null || true)" ]
check "mimeapps.list sin imv.desktop como visor" \
  [ -z "$(grep -E '^(image|video|audio)/[^=]+=imv' "$MIMEAPPS" 2>/dev/null || true)" ]
check "mimeapps.list sin omaview.desktop (se sustituye por el fork)" \
  [ -z "$(grep -F '=omaview.desktop' "$MIMEAPPS" 2>/dev/null || true)" ]

BAD_VIEWERS="$(grep -E '^(image|video|audio)/[^=]+=|^application/ogg=' "$MIMEAPPS" | grep -vF "=$EXPECTED_DESKTOP" || true)"
check "todo tipo de medios abre con $EXPECTED_DESKTOP" [ -z "$BAD_VIEWERS" ]

for key in image/png image/jpeg image/webp image/gif image/svg+xml \
  video/mp4 video/x-matroska video/webm video/quicktime \
  audio/mpeg audio/flac audio/ogg application/ogg; do
  check "mimeapps.list fija $key=$EXPECTED_DESKTOP" \
    grep -Fxq "$key=$EXPECTED_DESKTOP" "$MIMEAPPS"
done

if [ -n "$DESKTOP_FILE" ]; then
  while IFS= read -r key; do
    check "cubre el tipo declarado $key" \
      grep -Fxq "$key=$EXPECTED_DESKTOP" "$MIMEAPPS"
  done < <(sed -n 's/^MimeType=//p' "$DESKTOP_FILE" | tr ';' '\n' | grep -v '^$' | sort -u)
fi

check "config.json existe" [ -f "$CONFIG" ]
check "config.json fija moveDirectory" \
  grep -Fq '"/z/wallpaper-collection"' "$CONFIG"
check "config.json fija favoriteDirectory" \
  grep -Fq '"/z/wallpaper-collection/favorites"' "$CONFIG"
check "packages.json declara rf-omaview" \
  grep -Fq '"rf-omaview"' "$PACKAGES"
check "packages.json ya no declara omarchy/omaview" \
  [ -z "$(grep -F '"omarchy/omaview"' "$PACKAGES" || true)" ]
check "packages.json conserva imv para quicklook" \
  grep -Fq '"imv"' "$PACKAGES"
check "rf-stack-update actualiza rf-omaview" \
  grep -Fq 'upgrade_pkg rf-omaview' "$STACK_UPDATE"
check "AGENTS.md documenta rf-omaview" grep -Fq 'rf-omaview' "$AGENTS_DOC"

printf '\n%d passed, %d failed\n' "$PASS_COUNT" "$FAIL_COUNT"
[ "$FAIL_COUNT" -eq 0 ]
