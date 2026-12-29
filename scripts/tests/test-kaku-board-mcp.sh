#!/usr/bin/env bash
# shellcheck disable=SC2016
# ==============================================================================
# test-kaku-board-mcp.sh — Contrato MCP de KakuBoard (openboard) a través del
# motor unificado (.chezmoidata/mcp-servers.json + scripts/sync-agent-mcps.py +
# run_after_configure-agent-mcps.sh.tmpl) en AGY, Grok, Cursor y OpenCode.
# ==============================================================================
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
MANIFEST="$REPO_ROOT/.chezmoidata/mcp-servers.json"
SYNC_PY="$REPO_ROOT/scripts/sync-agent-mcps.py"
HOOK="$REPO_ROOT/run_after_configure-agent-mcps.sh.tmpl"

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

check "manifiesto mcp-servers.json es JSON válido" jq -e '.clients and .servers.openboard' "$MANIFEST" >/dev/null
check "sync-agent-mcps.py existe, es ejecutable y compila" \
  bash -c 'test -x "$1" && python3 -c "import py_compile, sys; py_compile.compile(sys.argv[1], cfile=sys.argv[2], doraise=True)" "$1" "$2"' _ "$SYNC_PY" "$WORK/sync.pyc"
check "hook unificado existe y es ejecutable" [ -x "$HOOK" ]
check "hook unificado no es run_onchange" [ -z "$(basename "$HOOK" | grep -F onchange || true)" ]
check "hook unificado no hardcodea /home/<user>" [ -z "$(grep -F '/home/' "$HOOK" || true)" ]
check "sync-agent-mcps.py no hardcodea /home/<user>" [ -z "$(grep -F '/home/' "$SYNC_PY" || true)" ]

# --- Perfiles: incluido en clavis/omarchy/nyxuri, excluido en clavis-upstream ---
: > "$WORK/managed.toml"
managed_scripts() {
  CHEZMOI_PROFILE="$1" chezmoi managed \
    --source="$REPO_ROOT" \
    --config="$WORK/managed.toml" \
    --persistent-state="$WORK/managed.boltdb" \
    --include=scripts -p relative
}

for profile in clavis omarchy nyxuri; do
  check "$profile incluye configure-agent-mcps.sh" \
    grep -Fxq 'configure-agent-mcps.sh' <(managed_scripts "$profile")
done
check "clavis-upstream excluye configure-agent-mcps.sh" \
  [ -z "$(managed_scripts clavis-upstream | grep -F 'configure-agent-mcps.sh' || true)" ]

render_hook() {
  local h="$1" user="$2"
  HOME="$h" chezmoi execute-template \
    --source="$REPO_ROOT" \
    --override-data "{\"chezmoi\":{\"username\":\"$user\",\"homeDir\":\"$h\"}}" \
    < "$HOOK" > "$h/hook.sh"
  chmod +x "$h/hook.sh"
}

assert_all_openboard() {
  local h="$1"
  jq -e '
    .mcpServers.openboard == {
      command: "rf-kaku-board-mcp",
      args: ["mcp"],
      env: { OPENBOARD_STORE: "/z/kaku-board/OpenBoard.sqlite" },
      disabled: false
    }
  ' "$h/.gemini/config/mcp_config.json" >/dev/null \
  && jq -e '
    .mcpServers.openboard == {
      command: "rf-kaku-board-mcp",
      args: ["mcp"],
      env: { OPENBOARD_STORE: "/z/kaku-board/OpenBoard.sqlite" }
    }
  ' "$h/.cursor/mcp.json" >/dev/null \
  && jq -e '
    .mcp.servers.openboard == {
      type: "local",
      command: ["rf-kaku-board-mcp", "mcp"],
      environment: { OPENBOARD_STORE: "/z/kaku-board/OpenBoard.sqlite" }
    }
  ' "$h/.config/opencode/opencode.json" >/dev/null \
  && python3 - "$h/.grok/config.toml" << 'PY'
import sys, tomllib
from pathlib import Path
data = tomllib.loads(Path(sys.argv[1]).read_text(encoding="utf-8"))
expected = {
    "command": "rf-kaku-board-mcp",
    "args": ["mcp"],
    "env": {"OPENBOARD_STORE": "/z/kaku-board/OpenBoard.sqlite"},
    "enabled": True,
}
sys.exit(0 if data.get("mcp_servers", {}).get("openboard") == expected else 1)
PY
}

# --- Caso 1: archivos ausentes (usuario genérico: rollo) ----------------------
h="$(mktemp -d "$WORK/absent.XXXX")"
render_hook "$h" rollo
if command -v shellcheck >/dev/null 2>&1; then
  check "hook renderizado (rollo) pasa shellcheck" shellcheck "$h/hook.sh"
fi
check "hook renderizado sin placeholders" [ -z "$(grep -F '{{' "$h/hook.sh" || true)" ]
check "archivos ausentes: hook termina con 0" bash "$h/hook.sh"
check "archivos ausentes: siembra openboard en AGY, Grok, Cursor y OpenCode" assert_all_openboard "$h"
check "archivos ausentes: permisos 644 en Grok" [ "$(stat -c %a "$h/.grok/config.toml")" == "644" ]
check "sync --check devuelve 0 tras aplicar" \
  python3 "$SYNC_PY" --manifest "$MANIFEST" --home "$h" --user rollo --check >/dev/null

# --- Caso 2: archivos vacíos / solo espacios ----------------------------------
h="$(mktemp -d "$WORK/ws.XXXX")"
mkdir -p "$h/.gemini/config" "$h/.grok" "$h/.cursor" "$h/.config/opencode"
: > "$h/.gemini/config/mcp_config.json"
printf '   \n\t\n' > "$h/.grok/config.toml"
printf '   \n' > "$h/.cursor/mcp.json"
: > "$h/.config/opencode/opencode.json"
render_hook "$h" rollo
check "archivos vacíos/espacios: termina con 0" bash "$h/hook.sh"
check "archivos vacíos/espacios: siembra openboard en los 4 clientes" assert_all_openboard "$h"

# --- Caso 3: merge no destructivo + actualización de entrada obsoleta ---------
h="$(mktemp -d "$WORK/merge.XXXX")"
mkdir -p "$h/.gemini/config" "$h/.grok" "$h/.cursor" "$h/.config/opencode"
cat > "$h/.gemini/config/mcp_config.json" << 'EOF'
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
cat > "$h/.cursor/mcp.json" << 'EOF'
{
  "mcpServers": {
    "other": { "command": "echo" },
    "openboard": { "command": "/opt/legacy/bin/openboard", "args": ["serve"] }
  }
}
EOF
cat > "$h/.config/opencode/opencode.json" << 'EOF'
{
  "theme": "catppuccin",
  "mcp": {
    "servers": {
      "local-demo": { "type": "local", "command": ["echo", "hi"] },
      "openboard": { "type": "local", "command": ["/opt/legacy/bin/openboard"] }
    }
  }
}
EOF
render_hook "$h" rollo
check "merge: termina con 0" bash "$h/hook.sh"
check "merge: openboard actualizado en los 4 clientes" assert_all_openboard "$h"
check "merge AGY: preserva customFlag y filesystem" \
  jq -e '.customFlag == true and .mcpServers.filesystem.command == "npx"' "$h/.gemini/config/mcp_config.json" >/dev/null
check "merge Grok: conserva permission_mode, sources, filesystem, statusline y permisos 600" \
  bash -c '
    grep -Fq "permission_mode = \"always-approve\"" "$1" \
    && grep -Fq "[[cli.channels.unified.sources]]" "$1" \
    && grep -Fq "url = \"https://example.invalid/cli\"" "$1" \
    && grep -Fq "command = \"~/.grok/statusline.sh\"" "$1" \
    && [ -z "$(grep -F "/opt/legacy" "$1" || true)" ] \
    && [ -z "$(grep -F "/tmp/stale.sqlite" "$1" || true)" ] \
    && [ "$(stat -c %a "$1")" == "600" ]
  ' _ "$h/.grok/config.toml"
check "merge Cursor: preserva servidor other" \
  jq -e '.mcpServers.other.command == "echo"' "$h/.cursor/mcp.json" >/dev/null
check "merge OpenCode: preserva theme y local-demo" \
  jq -e '.theme == "catppuccin" and .mcp.servers["local-demo"].command == ["echo", "hi"]' "$h/.config/opencode/opencode.json" >/dev/null

# Idempotencia (mismos inodes en segunda corrida)
i_agy="$(stat -c %i "$h/.gemini/config/mcp_config.json")"
i_grok="$(stat -c %i "$h/.grok/config.toml")"
i_cur="$(stat -c %i "$h/.cursor/mcp.json")"
i_oc="$(stat -c %i "$h/.config/opencode/opencode.json")"
check "segunda corrida: termina con 0" bash "$h/hook.sh"
check "segunda corrida: inodes intactos en los 4 clientes" \
  bash -c '[ "$1" = "$(stat -c %i "$5")" ] && [ "$2" = "$(stat -c %i "$6")" ] && [ "$3" = "$(stat -c %i "$7")" ] && [ "$4" = "$(stat -c %i "$8")" ]' \
    _ "$i_agy" "$i_grok" "$i_cur" "$i_oc" \
    "$h/.gemini/config/mcp_config.json" "$h/.grok/config.toml" "$h/.cursor/mcp.json" "$h/.config/opencode/opencode.json"

# --- Caso 4: entradas inválidas fallan sin modificar NINGÚN archivo ------------
check_invalid() {
  local label="$1" rel_file="$2" payload="$3"
  local d
  d="$(mktemp -d "$WORK/invalid.XXXX")"
  mkdir -p "$d/$(dirname "$rel_file")"
  printf '%s\n' "$payload" > "$d/$rel_file"
  cp "$d/$rel_file" "$d/before"
  render_hook "$d" rollo
  local rc=0
  bash "$d/hook.sh" >/dev/null 2>&1 || rc=$?
  check "$label: falla con código != 0" [ "$rc" -ne 0 ]
  check "$label: deja archivo intacto" cmp -s "$d/before" "$d/$rel_file"
}

check_invalid "AGY JSON corrupto" ".gemini/config/mcp_config.json" '{invalid'
check_invalid "AGY JSON no-objeto" ".gemini/config/mcp_config.json" '["bad"]'
check_invalid "AGY .mcpServers no-objeto" ".gemini/config/mcp_config.json" '{"mcpServers":["bad"]}'
check_invalid "OpenCode .mcp no-objeto" ".config/opencode/opencode.json" '{"mcp":"bad"}'
check_invalid "Grok TOML inválido" ".grok/config.toml" $'[ui\nbroken ='
check_invalid "Grok clave suelta openboard" ".grok/config.toml" $'mcp_servers.openboard.command = "/opt/legacy/bin/openboard"\n[ui]\npermission_mode = "always-approve"'

printf '\n%d passed, %d failed\n' "$PASS_COUNT" "$FAIL_COUNT"
[ "$FAIL_COUNT" -eq 0 ]
