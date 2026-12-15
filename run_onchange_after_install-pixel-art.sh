#!/usr/bin/env bash
# Instala la colección compartida de pixel-art para pixfetch si falta.
# Fuente: release v1.0 de alexsh-coder/quickshell-dots.
# URL v1.0: https://github.com/alexsh-coder/quickshell-dots/releases/download/v1.0/pixel-art.zip
set -euo pipefail

ART_DIR="${PIXFETCH_DIR:-/z/pixel-art}"
URL="https://github.com/alexsh-coder/quickshell-dots/releases/download/v1.0/pixel-art.zip"

# /z puede no existir en equipos sin almacenamiento compartido.
if [[ ! -d "$(dirname "$ART_DIR")" ]]; then
  echo "==> [chezmoi] pixel-art: $(dirname "$ART_DIR") no existe; se omite."
  exit 0
fi

if find "$ART_DIR" -type f \( -iname '*.png' -o -iname '*.gif' -o -iname '*.webp' -o -iname '*.bmp' \) -print -quit 2>/dev/null | grep -q .; then
  exit 0
fi

for cmd in curl unzip; do
  if ! command -v "$cmd" >/dev/null 2>&1; then
    echo "==> [chezmoi] pixel-art: falta $cmd; se omite."
    exit 0
  fi
done

echo "==> [chezmoi] Instalando pixel-art compartido en $ART_DIR..."
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
curl -fL --retry 3 -o "$tmp/pixel-art.zip" "$URL"
unzip -oq "$tmp/pixel-art.zip" -d "$tmp/x"
src="$tmp/x/pixel-art"
[[ -d "$src" ]] || src="$tmp/x"

mkdir -p "$ART_DIR"
cp -r "$src/." "$ART_DIR/"
chgrp -R wheel "$ART_DIR" 2>/dev/null || true
chmod -R g+rX,o-rwx "$ART_DIR" 2>/dev/null || true
echo "==> [chezmoi] pixel-art instalado ($(find "$ART_DIR" -type f | wc -l) archivos)."
