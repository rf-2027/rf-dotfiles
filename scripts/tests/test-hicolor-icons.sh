#!/usr/bin/env bash
# Un .desktop cuyo icono solo existe fuera del índice hicolor tiene que
# terminar con PNG de 256 y 48 que el tema sí resuelve.
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
SCRIPT="$REPO_ROOT/run_before_03-hicolor-icons.sh.tmpl"

PASS_COUNT=0
FAIL_COUNT=0
pass() { PASS_COUNT=$((PASS_COUNT + 1)); printf '  [PASS] %s\n' "$1"; }
fail() { FAIL_COUNT=$((FAIL_COUNT + 1)); printf '  [FAIL] %s\n' "$1" >&2; }
check() { local d="$1"; shift; if "$@" >/dev/null; then pass "$d"; else fail "$d"; fi; }

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

export HOME="$WORK/home"
export XDG_DATA_HOME="$HOME/.local/share"
export XDG_STATE_HOME="$HOME/.local/state"
export XDG_DATA_DIRS="$WORK/share"
export RF_HICOLOR_THEME=hicolor
export RF_HICOLOR_SKIP_RELOAD=1
export RF_HICOLOR_DESKTOP_DIRS="$WORK/share/applications"
export RF_HICOLOR_SEARCH_ROOTS="$WORK/share/icons:$XDG_DATA_HOME/icons"
export RF_HICOLOR_USER_DIR="$XDG_DATA_HOME/icons/hicolor"
export RF_HICOLOR_STATE="$XDG_STATE_HOME/rf-dotfiles/hicolor-icons.list"

mkdir -p \
  "$WORK/share/applications" \
  "$WORK/share/icons/hicolor/1024x1024/apps" \
  "$WORK/share/icons/hicolor/512x512/apps" \
  "$RF_HICOLOR_USER_DIR" \
  "$XDG_STATE_HOME"

cp /usr/share/icons/hicolor/index.theme "$WORK/share/icons/hicolor/index.theme"

magick -size 1024x1024 xc:'#7ec8e3' "$WORK/share/icons/hicolor/1024x1024/apps/demoicon.png"

cat >"$WORK/share/applications/demo.desktop" <<'EOF'
[Desktop Entry]
Name=Demo
Exec=demo
Icon=demoicon
Type=Application
EOF

run() { bash "$SCRIPT"; }

icon_resolves() {
  python3 - "$1" <<'PY'
import sys
import gi
gi.require_version("Gtk", "3.0")
from gi.repository import Gtk
theme = Gtk.IconTheme.new()
theme.set_custom_theme("hicolor")
sys.exit(0 if theme.lookup_icon(sys.argv[1], 48, 0) is not None else 1)
PY
}

check "la plantilla existe y es ejecutable" [ -x "$SCRIPT" ]
check "corre en cada apply" [ "$(basename "$SCRIPT")" = "run_before_03-hicolor-icons.sh.tmpl" ]
check "sin rutas /home/<user>" [ -z "$(grep -F '/home/' "$SCRIPT" || true)" ]
if icon_resolves demoicon; then
  fail "antes del hook el tema no resuelve el icono de 1024"
else
  pass "antes del hook el tema no resuelve el icono de 1024"
fi

run
check "escribe el PNG de 256" [ -f "$RF_HICOLOR_USER_DIR/256x256/apps/demoicon.png" ]
check "escribe el PNG de 48" [ -f "$RF_HICOLOR_USER_DIR/48x48/apps/demoicon.png" ]
check "el PNG de 256 mide 256" [ "$(magick identify -format '%w' "$RF_HICOLOR_USER_DIR/256x256/apps/demoicon.png")" = 256 ]
check "el PNG de 48 mide 48" [ "$(magick identify -format '%w' "$RF_HICOLOR_USER_DIR/48x48/apps/demoicon.png")" = 48 ]
check "después del hook el tema resuelve el icono" icon_resolves demoicon
check "anota el icono como propio" grep -q $'^demoicon\t' "$RF_HICOLOR_STATE"

before_256="$(sha256sum "$RF_HICOLOR_USER_DIR/256x256/apps/demoicon.png")"
run
check "la segunda corrida deja el PNG igual" [ "$(sha256sum "$RF_HICOLOR_USER_DIR/256x256/apps/demoicon.png")" = "$before_256" ]

magick -size 512x512 xc:'#7ec8e3' "$WORK/share/icons/hicolor/512x512/apps/demoicon.png"
run
check "quita las copias cuando el paquete ya trae un tamaño indexado" [ ! -f "$RF_HICOLOR_USER_DIR/256x256/apps/demoicon.png" ]
check "el icono indexado sigue resolviendo" icon_resolves demoicon

rm -f "$WORK/share/icons/hicolor/512x512/apps/demoicon.png"
mkdir -p "$RF_HICOLOR_USER_DIR/256x256/apps"
magick -size 256x256 xc:'#112233' "$RF_HICOLOR_USER_DIR/256x256/apps/demoicon.png"
run
check "no pisa un PNG de usuario que no escribió el hook" [ "$(magick identify -format '%[pixel:p{0,0}]' "$RF_HICOLOR_USER_DIR/256x256/apps/demoicon.png")" = "srgb(17,34,51)" ]

rm -f "$RF_HICOLOR_USER_DIR/256x256/apps/demoicon.png" "$RF_HICOLOR_USER_DIR/48x48/apps/demoicon.png"
run
check "vuelve a escribir cuando el icono otra vez no resuelve" [ -f "$RF_HICOLOR_USER_DIR/48x48/apps/demoicon.png" ]

rm -f "$WORK/share/applications/demo.desktop"
run
check "sin lanzador quita las copias propias" [ ! -f "$RF_HICOLOR_USER_DIR/256x256/apps/demoicon.png" ]
check "sin lanzador quita también el de 48" [ ! -f "$RF_HICOLOR_USER_DIR/48x48/apps/demoicon.png" ]

printf '\n%d passed, %d failed\n' "$PASS_COUNT" "$FAIL_COUNT"
[ "$FAIL_COUNT" -eq 0 ]
