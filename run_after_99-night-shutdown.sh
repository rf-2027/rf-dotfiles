#!/usr/bin/env bash
# Tras el apply, si ahora mismo está la ventana 23:45–05:00, apaga la PC.
# El servicio de arranque ya cubre el boot; este hook cubre el apply en caliente.
set -euo pipefail

if ! command -v systemctl >/dev/null 2>&1; then
  exit 0
fi

if [[ ! -x /usr/local/bin/rf-night-shutdown ]]; then
  exit 0
fi

if [[ $EUID -eq 0 ]]; then
  sudo_cmd=()
elif sudo -n true 2>/dev/null; then
  sudo_cmd=(sudo)
elif [[ "${RF_APPLY_FULL:-0}" == 1 ]]; then
  echo "==> [chezmoi] ERROR: no se pudo comprobar el apagado nocturno (sin sudo)." >&2
  exit 1
else
  echo "==> [chezmoi] Sin sudo: el apagado nocturno se comprueba en el próximo apply con sudo."
  exit 0
fi

"${sudo_cmd[@]}" systemctl start rf-night-shutdown.service
