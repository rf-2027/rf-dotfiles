#!/usr/bin/env bash
# ==============================================================================
# test-kaku-board-mcp.sh — Configuración MCP de KakuBoard para AGY y Grok.
#
# Verifica el comportamiento observable vía chezmoi en directorios temporales
# aislados (sin tocar $HOME):
# - Archivo ausente, vacío o solo espacios genera JSON válido con
#   .mcpServers.openboard completo (command: "kaku-board", args: ["mcp"],
#   env.OPENBOARD_STORE: "/z/kaku-board/OpenBoard.sqlite", disabled: false).
# - Servidores MCP adicionales y atributos locales preexistentes se preservan
#   intactos, y una entrada obsoleta de openboard se actualiza in-place.
# - Si ya coincide exactamente, el archivo no cambia ni genera drift en
#   chezmoi diff.
# - JSON inválido o no-objeto falla sin pisar el archivo.
# - chezmoi managed incluye .gemini/config/mcp_config.json en clavis, omarchy
#   y nyxuri, y lo excluye en clavis-upstream.
# - El hook de Grok deja [mcp_servers.openboard] en ~/.grok/config.toml con el
#   mismo contrato (enabled = true), conserva el resto del TOML, es
#   idempotente, no pisa TOML inválido ni una clave suelta que chocaría, y
#   el script entra en clavis/omarchy/nyxuri y sale en clavis-upstream.
# ==============================================================================
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
MODIFY_SCRIPT="$REPO_ROOT/dot_gemini/config/modify_mcp_config.json"
GROK_HOOK="$REPO_ROOT/run_after_configure-grok-kaku-board-mcp.sh.tmpl"

PASS_COUNT=0
FAIL_COUNT=0
pass() { PASS_COUNT=$((PASS_COUNT + 1)); printf '  [PASS] %s\n' "$1"; }
fail() { FAIL_COUNT=$((FAIL_COUNT + 1)); printf '  [FAIL] %s\n' "$1" >&2; }
check() { local d="$1"; shift; if "$@"; then pass "$d"; else fail "$d"; fi; }

for tool in chezmoi jq python3; do
  command -v "$tool" >/dev/null || { echo "falta $tool" >&2; exit 1; }
done

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

check "modify_mcp_config.json existe y es ejecutable" [ -x "$MODIFY_SCRIPT" ]
check "modify_mcp_config.json no hardcodea /home/<user>" [ -z "$(grep -F '/home/' "$MODIFY_SCRIPT" || true)" ]
check "hook de Grok existe y es ejecutable" [ -x "$GROK_HOOK" ]
check "hook de Grok no es run_onchange" [ -z "$(basename "$GROK_HOOK" | grep -F onchange || true)" ]
check "hook de Grok no hardcodea /home/<user>" [ -z "$(grep -F '/home/' "$GROK_HOOK" || true)" ]
if command -v shellcheck >/dev/null 2>&1; then
  check "modify_mcp_config.json pasa shellcheck" shellcheck "$MODIFY_SCRIPT"
  check "hook de Grok pasa shellcheck" shellcheck "$GROK_HOOK"
fi

# --- Perfiles: incluido en clavis/omarchy/nyxuri, excluido en clavis-upstream ---
: > "$WORK/managed.toml"
managed() {
  CHEZMOI_PROFILE="$1" chezmoi managed \
    --source="$REPO_ROOT" \
    --config="$WORK/managed.toml" \
    --persistent-state="$WORK/managed.boltdb" \
    --include=files -p relative
}

managed_scripts() {
  CHEZMOI_PROFILE="$1" chezmoi managed \
    --source="$REPO_ROOT" \
    --config="$WORK/managed.toml" \
    --persistent-state="$WORK/managed.boltdb" \
    --include=scripts -p relative
}

for profile in clavis omarchy nyxuri clavis-upstream; do
  check "chezmoi lista archivos gestionados en $profile" [ "$(managed "$profile" | wc -l)" -gt 10 ]
done

for profile in clavis omarchy nyxuri; do
  check "$profile gestiona .gemini/config/mcp_config.json" \
    grep -Fxq '.gemini/config/mcp_config.json' <(managed "$profile")
done

check "clavis-upstream excluye .gemini completamente" \
  [ -z "$(CHEZMOI_PROFILE=clavis-upstream chezmoi managed --source="$REPO_ROOT" --config="$WORK/managed.toml" --persistent-state="$WORK/managed.boltdb" -p relative | grep -E '^\.gemini(/|$)' || true)" ]

for profile in clavis omarchy nyxuri; do
  check "$profile incluye script configure-grok-kaku-board-mcp.sh" \
    grep -Fxq 'configure-grok-kaku-board-mcp.sh' <(managed_scripts "$profile")
done

check "clavis-upstream excluye script configure-grok-kaku-board-mcp.sh" \
  [ -z "$(managed_scripts clavis-upstream | grep -F 'configure-grok-kaku-board-mcp.sh' || true)" ]

# --- Helpers de sandbox chezmoi ------------------------------------------------
new_sandbox() {
  local name="$1"
  local dir="$WORK/$name"
  mkdir -p "$dir/home"
  : > "$dir/chezmoi.toml"
  printf '%s\n' "$dir"
}

chezmoi_mcp() {
  local subcmd="$1"
  local dir="$2"
  shift 2
  CHEZMOI_PROFILE=clavis chezmoi "$subcmd" \
    --source="$REPO_ROOT" \
    --destination="$dir/home" \
    --config="$dir/chezmoi.toml" \
    --persistent-state="$dir/state.boltdb" \
    --parent-dirs \
    "$@" \
    "$dir/home/.gemini/config/mcp_config.json"
}

apply_mcp() { chezmoi_mcp apply "$1" --force; }
diff_mcp() { chezmoi_mcp diff "$1" --no-pager; }

assert_no_diff() {
  local dir="$1"
  local out
  out="$(diff_mcp "$dir")" || return 1
  [ -z "$out" ]
}

assert_has_diff() {
  local dir="$1"
  local out
  out="$(diff_mcp "$dir")" || return 1
  [ -n "$out" ]
}

assert_openboard_valid() {
  local file="$1"
  jq -e '
    .mcpServers.openboard == {
      command: "kaku-board",
      args: ["mcp"],
      env: { OPENBOARD_STORE: "/z/kaku-board/OpenBoard.sqlite" },
      disabled: false
    }
  ' "$file" >/dev/null
}

# --- Caso 1: archivo ausente ---------------------------------------------------
sb="$(new_sandbox absent)"
check "apply con archivo ausente tiene éxito" apply_mcp "$sb"
target="$sb/home/.gemini/config/mcp_config.json"
check "archivo ausente genera JSON válido con .mcpServers.openboard" assert_openboard_valid "$target"
check "archivo ausente no deja drift en chezmoi diff" assert_no_diff "$sb"

# --- Caso 2: archivo vacío y solo espacios -------------------------------------
sb="$(new_sandbox empty)"
mkdir -p "$sb/home/.gemini/config"
: > "$sb/home/.gemini/config/mcp_config.json"
check "apply con archivo vacío tiene éxito" apply_mcp "$sb"
check "archivo vacío genera JSON válido con .mcpServers.openboard" \
  assert_openboard_valid "$sb/home/.gemini/config/mcp_config.json"

sb="$(new_sandbox whitespace)"
mkdir -p "$sb/home/.gemini/config"
printf '   \n\t\n' > "$sb/home/.gemini/config/mcp_config.json"
check "apply con archivo de solo espacios tiene éxito" apply_mcp "$sb"
check "archivo de solo espacios genera JSON válido con .mcpServers.openboard" \
  assert_openboard_valid "$sb/home/.gemini/config/mcp_config.json"

# --- Caso 3: servidores MCP preexistentes + openboard obsoleto -----------------
sb="$(new_sandbox merge)"
mkdir -p "$sb/home/.gemini/config"
cat > "$sb/home/.gemini/config/mcp_config.json" <<'EOF'
{
  "customFlag": true,
  "mcpServers": {
    "filesystem": {
      "command": "npx",
      "args": ["-y", "@modelcontextprotocol/server-filesystem", "/tmp"],
      "disabled": false
    },
    "openboard": {
      "command": "/opt/legacy/bin/openboard",
      "args": ["serve"],
      "disabled": true
    }
  }
}
EOF
check "chezmoi diff muestra cambio cuando openboard está desactualizado" assert_has_diff "$sb"
check "apply hace upsert de openboard sobre archivo existente" apply_mcp "$sb"
target="$sb/home/.gemini/config/mcp_config.json"
check "upsert deja .mcpServers.openboard actualizado" assert_openboard_valid "$target"
check "upsert preserva servidor filesystem intacto" \
  jq -e '.mcpServers.filesystem == {command: "npx", args: ["-y", "@modelcontextprotocol/server-filesystem", "/tmp"], disabled: false}' "$target" >/dev/null
check "upsert preserva atributos locales de nivel raíz" \
  jq -e '.customFlag == true' "$target" >/dev/null
check "tras upsert no queda drift en chezmoi diff" assert_no_diff "$sb"

# --- Caso 4: archivo ya conforme conserva formato byte a byte ------------------
sb="$(new_sandbox unchanged)"
mkdir -p "$sb/home/.gemini/config"
cat > "$sb/home/.gemini/config/mcp_config.json" <<'EOF'
{"mcpServers":{"other":{"command":"echo"},"openboard":{"disabled":false,"env":{"OPENBOARD_STORE":"/z/kaku-board/OpenBoard.sqlite"},"args":["mcp"],"command":"kaku-board"}},"note":"compacto"}
EOF
cp "$sb/home/.gemini/config/mcp_config.json" "$sb/before.json"
check "archivo ya conforme no produce diff" assert_no_diff "$sb"
check "apply sobre archivo ya conforme tiene éxito" apply_mcp "$sb"
check "archivo ya conforme se preserva byte a byte" \
  cmp -s "$sb/before.json" "$sb/home/.gemini/config/mcp_config.json"

# --- Caso 5: JSON corrupto o malformado falla sin pisar ------------------------
check_invalid_payload() {
  local name="$1"
  local label="$2"
  local payload="$3"
  local dir
  dir="$(new_sandbox "$name")"
  mkdir -p "$dir/home/.gemini/config"
  printf '%s\n' "$payload" > "$dir/home/.gemini/config/mcp_config.json"
  cp "$dir/home/.gemini/config/mcp_config.json" "$dir/before.json"
  if apply_mcp "$dir" >/dev/null 2>&1; then
    fail "$label debe fallar sin sobreescribir"
  else
    pass "$label falla en lugar de sobreescribir"
  fi
  check "$label queda intacto tras fallo" \
    cmp -s "$dir/before.json" "$dir/home/.gemini/config/mcp_config.json"
}

check_invalid_payload corrupt "JSON corrupto" '{invalid json'
check_invalid_payload non-object "JSON no-objeto" '["not","an","object"]'
check_invalid_payload bad-mcp-servers ".mcpServers no-objeto" '{"mcpServers":["bad"]}'

# --- Grok: [mcp_servers.openboard] en ~/.grok/config.toml ----------------------
render_grok_hook() {
  local h="$1"
  HOME="$h" chezmoi execute-template --source="$REPO_ROOT" < "$GROK_HOOK" > "$h/hook.sh"
}

assert_grok_openboard() {
  python3 - "$1" << 'PY'
import sys
import tomllib
from pathlib import Path
data = tomllib.loads(Path(sys.argv[1]).read_text(encoding="utf-8"))
ob = data.get("mcp_servers", {}).get("openboard")
expected = {
    "command": "kaku-board",
    "args": ["mcp"],
    "env": {"OPENBOARD_STORE": "/z/kaku-board/OpenBoard.sqlite"},
    "enabled": True,
}
sys.exit(0 if ob == expected else 1)
PY
}

new_grok_home() {
  local name="$1"
  local h="$WORK/grok-$name"
  rm -rf "$h"
  mkdir -p "$h"
  printf '%s' "$h"
}

h="$(new_grok_home missing)"
render_grok_hook "$h"
check "grok render sin placeholders" [ -z "$(grep -F '{{' "$h/hook.sh" || true)" ]
check "grok ausente: termina con 0" bash "$h/hook.sh"
check "grok ausente: crea [mcp_servers.openboard]" assert_grok_openboard "$h/.grok/config.toml"
check "grok ausente: permisos 644" [ "$(stat -c %a "$h/.grok/config.toml")" == "644" ]

h="$(new_grok_home whitespace)"
mkdir -p "$h/.grok"
printf '   \n\t\n' > "$h/.grok/config.toml"
render_grok_hook "$h"
check "grok solo espacios: termina con 0" bash "$h/hook.sh"
check "grok solo espacios: crea [mcp_servers.openboard]" assert_grok_openboard "$h/.grok/config.toml"

h="$(new_grok_home merge)"
mkdir -p "$h/.grok"
cat > "$h/.grok/config.toml" << 'EOF'
[ui]
permission_mode = "always-approve"

[[cli.channels.unified.sources]]
url = "https://example.invalid/cli"
auth = "anonymous"

[mcp_servers.filesystem]
command = "npx"
args = ["-y", "@modelcontextprotocol/server-filesystem", "/tmp"]

[mcp_servers.openboard]
command = "/opt/legacy/bin/openboard"
args = ["serve"]
enabled = false

[mcp_servers.openboard.env]
OPENBOARD_STORE = "/tmp/stale.sqlite"

[ui.status_line]
type = "command"
command = "~/.grok/statusline.sh"
refresh_interval = 300
EOF
chmod 600 "$h/.grok/config.toml"
render_grok_hook "$h"
check "grok obsoleto: termina con 0" bash "$h/hook.sh"
check "grok obsoleto: actualiza openboard" assert_grok_openboard "$h/.grok/config.toml"
check "grok obsoleto: conserva permission_mode" \
  grep -F -q 'permission_mode = "always-approve"' "$h/.grok/config.toml"
check "grok obsoleto: conserva la fuente del canal" \
  grep -F -q 'url = "https://example.invalid/cli"' "$h/.grok/config.toml"
check "grok obsoleto: conserva el array de fuentes" \
  grep -F -q '[[cli.channels.unified.sources]]' "$h/.grok/config.toml"
check "grok obsoleto: conserva filesystem" \
  python3 - "$h/.grok/config.toml" << 'PY'
import sys, tomllib
from pathlib import Path
data = tomllib.loads(Path(sys.argv[1]).read_text(encoding="utf-8"))
fs = data.get("mcp_servers", {}).get("filesystem")
sys.exit(0 if fs == {"command": "npx", "args": ["-y", "@modelcontextprotocol/server-filesystem", "/tmp"]} else 1)
PY
check "grok obsoleto: conserva statusline" \
  grep -F -q 'command = "~/.grok/statusline.sh"' "$h/.grok/config.toml"
check "grok obsoleto: quita el binario legado" \
  [ -z "$(grep -F '/opt/legacy' "$h/.grok/config.toml" || true)" ]
check "grok obsoleto: quita el almacén viejo" \
  [ -z "$(grep -F '/tmp/stale.sqlite' "$h/.grok/config.toml" || true)" ]
check "grok obsoleto: conserva permisos 600" [ "$(stat -c %a "$h/.grok/config.toml")" == "600" ]

g_inode="$(stat -c %i "$h/.grok/config.toml")"
g_sum="$(sha256sum "$h/.grok/config.toml")"
check "grok segunda corrida: termina con 0" bash "$h/hook.sh"
check "grok segunda corrida: mismo inode" [ "$g_inode" == "$(stat -c %i "$h/.grok/config.toml")" ]
check "grok segunda corrida: mismo contenido" [ "$g_sum" == "$(sha256sum "$h/.grok/config.toml")" ]

h="$(new_grok_home invalid)"
mkdir -p "$h/.grok"
printf '[ui\nbroken =\n' > "$h/.grok/config.toml"
bad_sum="$(sha256sum "$h/.grok/config.toml")"
render_grok_hook "$h"
rc=0
bash "$h/hook.sh" >/dev/null 2>&1 || rc=$?
check "grok TOML inválido: falla con código != 0" [ "$rc" -ne 0 ]
check "grok TOML inválido: no modifica el archivo" [ "$bad_sum" == "$(sha256sum "$h/.grok/config.toml")" ]

h="$(new_grok_home dotted)"
mkdir -p "$h/.grok"
printf '%s\n' 'mcp_servers.openboard.command = "/opt/legacy/bin/openboard"' '[ui]' 'permission_mode = "always-approve"' > "$h/.grok/config.toml"
cp "$h/.grok/config.toml" "$h/before.toml"
render_grok_hook "$h"
rc=0
bash "$h/hook.sh" >/dev/null 2>&1 || rc=$?
check "grok clave suelta de openboard: falla con código != 0" [ "$rc" -ne 0 ]
check "grok clave suelta de openboard: no modifica el archivo" \
  cmp -s "$h/before.toml" "$h/.grok/config.toml"

printf '\n%d passed, %d failed\n' "$PASS_COUNT" "$FAIL_COUNT"
[ "$FAIL_COUNT" -eq 0 ]
