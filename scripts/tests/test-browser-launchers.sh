#!/usr/bin/env bash
# ==============================================================================
# test-browser-launchers.sh — overlays de .desktop de navegadores.
#
# xdg-settings set default-web-browser (generic y GNOME 3) reescribe el
# .desktop local si MimeType no declara x-scheme-handler/about y
# x-scheme-handler/unknown: saca la línea MimeType, la pone al final con esos
# tipos y deja el archivo en 600 (mktemp). Chezmoi entonces pide --force.
# La plantilla browser-launcher debe emitir esos tipos para que el set sea no-op.
# ==============================================================================
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
TMPL="$REPO_ROOT/.chezmoitemplates/browser-launcher"
AGENTS_DOC="$REPO_ROOT/AGENTS.md"
EXPECTED_ABOUT="x-scheme-handler/about"
EXPECTED_UNKNOWN="x-scheme-handler/unknown"

PASS_COUNT=0
FAIL_COUNT=0
pass() { PASS_COUNT=$((PASS_COUNT + 1)); printf '  [PASS] %s\n' "$1"; }
fail() { FAIL_COUNT=$((FAIL_COUNT + 1)); printf '  [FAIL] %s\n' "$1" >&2; }
check() { local d="$1"; shift; if "$@"; then pass "$d"; else fail "$d"; fi; }

command -v chezmoi >/dev/null || { echo "falta chezmoi" >&2; exit 1; }

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
: > "$WORK/chezmoi.toml"

check "existe .chezmoitemplates/browser-launcher" [ -f "$TMPL" ]
check "plantilla sin rutas /home/<user>" \
  [ -z "$(grep -F '/home/' "$TMPL" 2>/dev/null || true)" ]

# Copia de fix_local_desktop_file de /usr/bin/xdg-settings: es lo que muta el
# overlay local al hacer xdg-settings set default-web-browser.
fix_local_desktop_file() {
  local mime="${2:-text/html}"
  local apps="${XDG_DATA_HOME:-$HOME/.local/share}/applications"
  [ ! -f "$apps/$1" ] && return
  local mimetypes
  mimetypes="$(grep "^MimeType=" "$apps/$1" | cut -d= -f 2-)"
  case "$mimetypes" in
    $mime\;*|*\;$mime\;*|*\;$mime\;|*\;$mime)
      return 0
      ;;
  esac
  local temp
  temp="$(mktemp "$apps/$1.XXXXXX")" || return
  grep -v "^MimeType=" "$apps/$1" >> "$temp"
  echo "MimeType=$mime;$mimetypes" >> "$temp"
  local oldlines newlines
  oldlines="$(wc -l < "$apps/$1")"
  newlines="$(wc -l < "$temp")"
  if [ "$oldlines" -le "$newlines" ]; then
    mv "$temp" "$apps/$1"
  else
    rm -f "$temp"
    return 1
  fi
}

simulate_xdg_settings_set_browser() {
  local desktop="$1"
  local mime
  for mime in text/html x-scheme-handler/http x-scheme-handler/https \
    x-scheme-handler/about x-scheme-handler/unknown; do
    fix_local_desktop_file "$desktop" "$mime" || return
  done
}

mime_has() {
  local file="$1" mime="$2"
  local mimetypes
  mimetypes="$(grep "^MimeType=" "$file" | cut -d= -f 2-)"
  case "$mimetypes" in
    $mime\;*|*\;$mime\;*|*\;$mime\;|*\;$mime) return 0 ;;
    *) return 1 ;;
  esac
}

# Fixture igual al contrato de Chrome: MimeType en el medio, sin about/unknown.
cat > "$WORK/system-chrome.desktop" <<'EOF'
[Desktop Entry]
Version=1.0
Name=Google Chrome
Exec=/usr/bin/google-chrome-stable %U
StartupNotify=true
Terminal=false
Icon=google-chrome
Type=Application
Categories=Network;WebBrowser;
MimeType=application/pdf;text/html;text/xml;x-scheme-handler/http;x-scheme-handler/https;x-scheme-handler/google-chrome;
Actions=new-window;new-private-window;

[Desktop Action new-window]
Name=New Window
Exec=/usr/bin/google-chrome-stable
EOF

render_launcher_for() {
  local user="$1" src="$2" dest="$3" extra_override="${4:-}"
  local override
  if [ -n "$extra_override" ]; then
    override="$extra_override"
  else
    override="{\"chezmoi\":{\"username\":\"$user\",\"homeDir\":\"/tmp/fakehome\"}}"
  fi
  CHEZMOI_PROFILE=clavis chezmoi execute-template \
    --source="$REPO_ROOT" \
    --config="$WORK/chezmoi.toml" \
    --override-data "$override" \
    '{{ template "browser-launcher" (dict "id" "google-chrome.desktop" "src" "'"$src"'" "root" .) }}' \
    > "$dest"
}

render_launcher() {
  render_launcher_for "niri" "$1" "$2"
}

render_launcher "$WORK/system-chrome.desktop" "$WORK/rendered.desktop"

check "niri-classic renderiza sin error (fallback a niri)" \
  render_launcher_for "niri-classic" "$WORK/system-chrome.desktop" "$WORK/rendered-classic.desktop"
check "niri-classic produce salida byte a byte igual a niri" \
  cmp -s "$WORK/rendered.desktop" "$WORK/rendered-classic.desktop"
check "perfil con entries vacías no falla" \
  render_launcher_for "niri-classic" "$WORK/system-chrome.desktop" "$WORK/rendered-empty.desktop" \
    '{"chezmoi":{"username":"niri-classic","homeDir":"/tmp/fakehome"},"browser_launchers":{"niri-classic":{"entries":{}}}}'
check "perfil con entries vacías emite salida vacía" \
  [ ! -s "$WORK/rendered-empty.desktop" ]

check "renombra Name a la etiqueta del manifiesto" \
  grep -Fxq 'Name=C-25ASAB-25asab015@ujmd.edu.sv' "$WORK/rendered.desktop"
check "conserva MimeType en su sitio (no al final del archivo)" \
  grep -q '^MimeType=' "$WORK/rendered.desktop"
check "MimeType no es la última línea" \
  [ "$(tail -n 1 "$WORK/rendered.desktop")" != "$(grep '^MimeType=' "$WORK/rendered.desktop")" ]
check "emite x-scheme-handler/about" mime_has "$WORK/rendered.desktop" "$EXPECTED_ABOUT"
check "emite x-scheme-handler/unknown" mime_has "$WORK/rendered.desktop" "$EXPECTED_UNKNOWN"
check "sigue declarando text/html y https" \
  mime_has "$WORK/rendered.desktop" "text/html"
check "sigue declarando x-scheme-handler/https" \
  mime_has "$WORK/rendered.desktop" "x-scheme-handler/https"

# Segundo render idéntico (idempotente).
render_launcher "$WORK/system-chrome.desktop" "$WORK/rendered-again.desktop"
check "segundo render byte a byte igual" cmp -s "$WORK/rendered.desktop" "$WORK/rendered-again.desktop"

# Sin about/unknown, xdg-settings sí muta (reproduce el conflicto).
mkdir -p "$WORK/home-bug/.local/share/applications"
export HOME="$WORK/home-bug"
export XDG_DATA_HOME="$HOME/.local/share"
cp "$WORK/system-chrome.desktop" "$XDG_DATA_HOME/applications/google-chrome.desktop"
chmod 644 "$XDG_DATA_HOME/applications/google-chrome.desktop"
before_mode="$(stat -c '%a' "$XDG_DATA_HOME/applications/google-chrome.desktop")"
simulate_xdg_settings_set_browser google-chrome.desktop
check "sin about/unknown xdg-settings mueve MimeType al final" \
  grep -q '^MimeType=' <(tail -n 1 "$XDG_DATA_HOME/applications/google-chrome.desktop")
check "sin about/unknown xdg-settings agrega about" \
  mime_has "$XDG_DATA_HOME/applications/google-chrome.desktop" "$EXPECTED_ABOUT"
check "sin about/unknown xdg-settings agrega unknown" \
  mime_has "$XDG_DATA_HOME/applications/google-chrome.desktop" "$EXPECTED_UNKNOWN"
after_mode="$(stat -c '%a' "$XDG_DATA_HOME/applications/google-chrome.desktop")"
check "sin about/unknown el overlay parte en 644" [ "$before_mode" = "644" ]
check "sin about/unknown xdg-settings deja modo 600 (mktemp)" [ "$after_mode" = "600" ]

# Con el overlay de chezmoi, el mismo set no toca bytes ni modo.
mkdir -p "$WORK/home-fix/.local/share/applications"
export HOME="$WORK/home-fix"
export XDG_DATA_HOME="$HOME/.local/share"
cp "$WORK/rendered.desktop" "$XDG_DATA_HOME/applications/google-chrome.desktop"
chmod 644 "$XDG_DATA_HOME/applications/google-chrome.desktop"
cp "$XDG_DATA_HOME/applications/google-chrome.desktop" "$WORK/before-set.desktop"
simulate_xdg_settings_set_browser google-chrome.desktop
check "con overlay xdg-settings no cambia el .desktop" \
  cmp -s "$WORK/before-set.desktop" "$XDG_DATA_HOME/applications/google-chrome.desktop"
check "con overlay el modo sigue 644" \
  [ "$(stat -c '%a' "$XDG_DATA_HOME/applications/google-chrome.desktop")" = "644" ]

# Si el paquete ya trae esos tipos, no los duplica.
cp "$WORK/system-chrome.desktop" "$WORK/already.desktop"
sed -i 's|x-scheme-handler/google-chrome;|x-scheme-handler/google-chrome;x-scheme-handler/about;x-scheme-handler/unknown;|' \
  "$WORK/already.desktop"
render_launcher "$WORK/already.desktop" "$WORK/rendered-already.desktop"
about_count="$(grep -o 'x-scheme-handler/about' "$WORK/rendered-already.desktop" | wc -l)"
unknown_count="$(grep -o 'x-scheme-handler/unknown' "$WORK/rendered-already.desktop" | wc -l)"
check "no duplica about si el sistema ya lo trae" [ "$about_count" -eq 1 ]
check "no duplica unknown si el sistema ya lo trae" [ "$unknown_count" -eq 1 ]

# Apply real contra /usr/share si Chrome está instalado.
if [ -f /usr/share/applications/google-chrome.desktop ]; then
  dest="$WORK/apply-home"
  mkdir -p "$dest/.local/share/applications"
  chezmoi apply --source="$REPO_ROOT" --destination="$dest" \
    --config="$WORK/chezmoi.toml" \
    --persistent-state="$WORK/apply.boltdb" \
    --override-data "{\"chezmoi\":{\"username\":\"niri\",\"homeDir\":\"$dest\"}}" \
    --include=files --force --no-tty \
    "$dest/.local/share/applications/google-chrome.desktop"
  check "chezmoi apply escribe el overlay de Chrome" \
    [ -f "$dest/.local/share/applications/google-chrome.desktop" ]
  check "apply incluye about" mime_has "$dest/.local/share/applications/google-chrome.desktop" "$EXPECTED_ABOUT"
  check "apply incluye unknown" mime_has "$dest/.local/share/applications/google-chrome.desktop" "$EXPECTED_UNKNOWN"
  export HOME="$dest"
  export XDG_DATA_HOME="$dest/.local/share"
  simulate_xdg_settings_set_browser google-chrome.desktop
  if chezmoi apply --source="$REPO_ROOT" --destination="$dest" \
    --config="$WORK/chezmoi.toml" \
    --persistent-state="$WORK/apply.boltdb" \
    --override-data "{\"chezmoi\":{\"username\":\"niri\",\"homeDir\":\"$dest\"}}" \
    --include=files --no-tty \
    "$dest/.local/share/applications/google-chrome.desktop"; then
    pass "apply posterior sin --force no pide TTY"
  else
    fail "apply posterior sin --force no pide TTY"
  fi
  check "diff vacío tras xdg-settings" \
    [ -z "$(chezmoi diff --source="$REPO_ROOT" --destination="$dest" \
      --config="$WORK/chezmoi.toml" \
      --persistent-state="$WORK/apply.boltdb" \
      --override-data "{\"chezmoi\":{\"username\":\"niri\",\"homeDir\":\"$dest\"}}" \
      --no-pager -- "$dest/.local/share/applications/google-chrome.desktop" || true)" ]
fi

check "AGENTS.md documenta browser-launcher y about/unknown" \
  grep -Fq 'x-scheme-handler/about' "$AGENTS_DOC"
check "AGENTS.md documenta scripts/tests/test-browser-launchers.sh" \
  grep -Fq 'scripts/tests/test-browser-launchers.sh' "$AGENTS_DOC"

printf '\n%d passed, %d failed\n' "$PASS_COUNT" "$FAIL_COUNT"
[ "$FAIL_COUNT" -eq 0 ]
