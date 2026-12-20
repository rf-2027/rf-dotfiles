#!/usr/bin/env bash
# Papelera XDG para archivos fuera de $HOME en el montaje raíz.
# Qt (omaview, imv, Dolphin) resuelve la papelera por punto de montaje:
# $topdir/.Trash-$uid cuando el archivo no comparte dispositivo con la del home.
# Sin ella, borrar en /z, /zt, /z-drive o /z-home-repos falla con
# "Could not move ... to the Trash". Idempotente; corre en cada apply.
set -euo pipefail

root="${SYSTEM_TRASH_ROOT:-/}"
owner="${SUDO_USER:-$(id -un)}"
uid="$(id -u "$owner")"
gid="$(id -gn "$owner")"
trash="${root%/}/.Trash-$uid"

if [[ "$root" == / ]]; then
  if [[ $EUID -eq 0 ]]; then
    sudo_cmd=()
  elif sudo -n true 2>/dev/null; then
    sudo_cmd=(sudo)
  elif [[ "${RF_APPLY_FULL:-0}" == 1 ]]; then
    echo "==> [chezmoi] ERROR: papelera XDG de $root sin sudo." >&2
    exit 1
  else
    echo "==> [chezmoi] Sin sudo: papelera XDG de $root queda para el próximo apply con sudo."
    exit 0
  fi
else
  sudo_cmd=()
fi

ok=1
for d in "$trash" "$trash/files" "$trash/info"; do
  [[ -d "$d" && "$(stat -c %a "$d")" == 700 ]] || ok=0
done
if [[ "$ok" == 1 && "$(stat -c %u "$trash")" == "$uid" ]]; then
  echo "==> [chezmoi] $trash ya existe"
  exit 0
fi

"${sudo_cmd[@]}" install -d -m 700 -o "$owner" -g "$gid" "$trash" "$trash/files" "$trash/info"
echo "==> [chezmoi] $trash"
