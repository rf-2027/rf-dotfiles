#!/usr/bin/env bash
# ==============================================================================
# test-default-media-viewer.sh — omaview como visor por defecto de imágenes y vídeo.
#
# Verifica en sandbox (sin tocar $HOME):
# - dot_config/mimeapps.list ya no referencia imv-dir.desktop y manda todos los
#   tipos image/* y video/* a omaview.desktop.
# - Los tipos de vídeo coinciden con los declarados por omaview.desktop cuando
#   el paquete está instalado.
# - .chezmoidata/packages.json declara omarchy/omaview y conserva imv (quicklook).
# - AGENTS.md documenta el cambio.
# ==============================================================================
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
MIMEAPPS="$REPO_ROOT/dot_config/mimeapps.list"
PACKAGES="$REPO_ROOT/.chezmoidata/packages.json"
AGENTS_DOC="$REPO_ROOT/AGENTS.md"
OMAVIEW_DESKTOP="/usr/share/applications/omaview.desktop"

PASS_COUNT=0
FAIL_COUNT=0
pass() { PASS_COUNT=$((PASS_COUNT + 1)); printf '  [PASS] %s\n' "$1"; }
fail() { FAIL_COUNT=$((FAIL_COUNT + 1)); printf '  [FAIL] %s\n' "$1" >&2; }
check() { local d="$1"; shift; if "$@"; then pass "$d"; else fail "$d"; fi; }

check "mimeapps.list existe" [ -f "$MIMEAPPS" ]
check "mimeapps.list sin imv-dir.desktop" \
  [ -z "$(grep -F 'imv-dir.desktop' "$MIMEAPPS" 2>/dev/null || true)" ]
check "mimeapps.list sin imv.desktop como visor" \
  [ -z "$(grep -E '^(image|video)/[^=]+=imv' "$MIMEAPPS" 2>/dev/null || true)" ]

BAD_VIEWERS="$(grep -E '^(image|video)/[^=]+=' "$MIMEAPPS" | grep -vF '=omaview.desktop' || true)"
check "todo image/* y video/* abre con omaview.desktop" [ -z "$BAD_VIEWERS" ]

for key in image/png image/jpeg image/webp image/gif image/svg+xml \
  video/mp4 video/x-matroska video/webm video/quicktime; do
  check "mimeapps.list fija $key=omaview.desktop" \
    grep -Fxq "$key=omaview.desktop" "$MIMEAPPS"
done

if [ -f "$OMAVIEW_DESKTOP" ]; then
  while IFS= read -r key; do
    check "cubre el tipo de vídeo declarado $key" \
      grep -Fxq "$key=omaview.desktop" "$MIMEAPPS"
  done < <(sed -n 's/^MimeType=//p' "$OMAVIEW_DESKTOP" | tr ';' '\n' | grep '^video/' | sort -u)
fi

check "packages.json declara omarchy/omaview" \
  grep -Fq '"omarchy/omaview"' "$PACKAGES"
check "packages.json conserva imv para quicklook" \
  grep -Fq '"imv"' "$PACKAGES"
check "AGENTS.md documenta omaview como visor" grep -Fq 'omaview' "$AGENTS_DOC"

printf '\n%d passed, %d failed\n' "$PASS_COUNT" "$FAIL_COUNT"
[ "$FAIL_COUNT" -eq 0 ]
