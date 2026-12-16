#!/usr/bin/env bash
# ==============================================================================
# test-niri-agent-mcps.sh — TinyFish, Honcho y TickTick solo para niri y
# niri-classic. Sandboxes: no toca $HOME ni la red. grok y npm son dobles.
# ==============================================================================
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
HOOK="$REPO_ROOT/run_after_configure-niri-agent-mcps.sh.tmpl"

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

check "hook existe y es ejecutable" [ -x "$HOOK" ]
check "hook no es run_onchange" [ -z "$(basename "$HOOK" | grep -F onchange || true)" ]
check "hook no hardcodea /home/<user>" [ -z "$(grep -F '/home/' "$HOOK" || true)" ]
check "hook instala el plugin con --trust" grep -F -q 'plugin install tinyfish --trust' "$HOOK"
check "hook agrega el marketplace oficial" grep -F -q 'xai-org/plugin-marketplace' "$HOOK"
check "hook declara Honcho y TickTick" grep -F -q 'https://mcp.honcho.dev' "$HOOK"
check "hook declara la CLI de TickTick" grep -F -q '@ticktick/ticktick-cli' "$HOOK"

managed_scripts() {
  CHEZMOI_PROFILE="$1" chezmoi managed \
    --source="$REPO_ROOT" \
    --config="$WORK/managed.toml" \
    --persistent-state="$WORK/managed.boltdb" \
    --include=scripts -p relative
}
: > "$WORK/managed.toml"
for profile in clavis omarchy nyxuri; do
  check "$profile incluye configure-niri-agent-mcps.sh" \
    grep -Fxq 'configure-niri-agent-mcps.sh' <(managed_scripts "$profile")
done
check "clavis-upstream excluye configure-niri-agent-mcps.sh" \
  [ -z "$(managed_scripts clavis-upstream | grep -F 'configure-niri-agent-mcps.sh' || true)" ]

render_hook() {
  local h="$1" user="$2"
  HOME="$h" chezmoi execute-template \
    --source="$REPO_ROOT" \
    --override-data "{\"chezmoi\":{\"username\":\"$user\",\"homeDir\":\"$h\"}}" \
    < "$HOOK" > "$h/hook.sh"
  chmod +x "$h/hook.sh"
}

install_fakes() {
  local h="$1"
  mkdir -p "$h/bin" "$h/state"
  cat > "$h/bin/grok" << EOF
#!/usr/bin/env bash
printf '%s\n' "\$*" >> "$h/state/grok.log"
case "\$1 \$2" in
  "plugin list")
    if [[ -f "$h/state/installed" ]]; then
      printf '%s\n' '[{"name":"tinyfish","id":"user/tinyfish"}]'
    else
      printf '%s\n' '[]'
    fi
    ;;
  "plugin install")
    if [[ "\$*" != *tinyfish* || "\$*" != *--trust* ]]; then
      echo "install inesperado: \$*" >&2
      exit 1
    fi
    if [[ ! -f "$h/state/market" ]]; then
      echo 'Error: No marketplace plugin named "tinyfish" in any registered marketplace.' >&2
      exit 1
    fi
    touch "$h/state/installed"
    echo "installed tinyfish"
    ;;
  "plugin marketplace")
    [[ "\$*" == *xai-org/plugin-marketplace* ]] || { echo "marketplace inesperado: \$*" >&2; exit 1; }
    touch "$h/state/market"
    echo "marketplace added"
    ;;
  *)
    echo "grok inesperado: \$*" >&2
    exit 1
    ;;
esac
EOF
  cat > "$h/bin/npm" << EOF
#!/usr/bin/env bash
printf '%s\n' "\$*" >> "$h/state/npm.log"
if [[ "\$1" == "ls" ]]; then
  [[ -f "$h/state/npm-installed" ]]
  exit
fi
if [[ "\$1" == "install" && "\$*" == *@ticktick/ticktick-cli* ]]; then
  [[ -n "\${NPM_CONFIG_PREFIX:-}" ]] || { echo "falta prefix" >&2; exit 1; }
  touch "$h/state/npm-installed"
  exit 0
fi
echo "npm inesperado: \$*" >&2
exit 1
EOF
  chmod +x "$h/bin/grok" "$h/bin/npm"
}

run_hook() {
  local h="$1"
  PATH="$h/bin:/usr/bin:/bin" bash "$h/hook.sh"
}

h="$(mktemp -d "$WORK/niri.XXXX")"
render_hook "$h" niri
if command -v shellcheck >/dev/null 2>&1; then
  check "hook renderizado pasa shellcheck" shellcheck "$h/hook.sh"
fi
check "render de niri sin placeholders" [ -z "$(grep -F '{{' "$h/hook.sh" || true)" ]
install_fakes "$h"
mkdir -p "$h/.grok" "$h/.gemini/config"
cat > "$h/.grok/config.toml" << 'EOF'
[ui]
permission_mode = "always-approve"

[[cli.channels.unified.sources]]
url = "https://example.invalid/cli"
auth = "anonymous"

[mcp_servers.openboard]
command = "kaku-board"
args = ["mcp"]
enabled = true

[mcp_servers.ticktick]
url = "https://old.example/ticktick"
enabled = false
EOF
chmod 600 "$h/.grok/config.toml"
cat > "$h/.gemini/config/mcp_config.json" << 'EOF'
{
  "customFlag": true,
  "mcpServers": {
    "openboard": {
      "command": "kaku-board",
      "args": ["mcp"],
      "disabled": false
    }
  }
}
EOF
mkdir -p "$h/.config/honcho"
printf 'hch-test-key\n' > "$h/.config/honcho/api-key"
check "niri: termina con 0" run_hook "$h"
check "niri: grok agrega el marketplace y luego instala con --trust" \
  grep -F -q 'plugin marketplace add xai-org/plugin-marketplace' "$h/state/grok.log"
check "niri: grok instala tinyfish --trust" \
  grep -F -q 'plugin install tinyfish --trust' "$h/state/grok.log"
check "niri: TickTick de Grok apunta a mcp.ticktick.com" \
  python3 - "$h/.grok/config.toml" << 'PY'
import sys, tomllib
from pathlib import Path
data = tomllib.loads(Path(sys.argv[1]).read_text())
ok = data["mcp_servers"]["tinyfish"] == {"url": "https://agent.tinyfish.ai/mcp", "enabled": True}
ok = ok and data["mcp_servers"]["ticktick"] == {"url": "https://mcp.ticktick.com", "enabled": True}
ok = ok and data["mcp_servers"]["honcho"]["url"] == "https://mcp.honcho.dev"
ok = ok and data["mcp_servers"]["honcho"]["bearer_token_file"] == "~/.config/honcho/api-key"
ok = ok and data["mcp_servers"]["honcho"]["headers"] == {
    "X-Honcho-Plugin": "grok",
    "X-Honcho-Workspace-ID": "UNICA",
}
ok = ok and data["mcp_servers"]["openboard"]["command"] == "kaku-board"
sys.exit(0 if ok else 1)
PY
check "niri: conserva la fuente del canal" \
  grep -F -q 'url = "https://example.invalid/cli"' "$h/.grok/config.toml"
check "niri: quita la URL vieja de TickTick" \
  [ -z "$(grep -F 'old.example' "$h/.grok/config.toml" || true)" ]
check "niri: conserva permisos 600 de config.toml" \
  [ "$(stat -c %a "$h/.grok/config.toml")" == "600" ]
check "niri: Gemini conserva openboard y customFlag" \
  jq -e '.customFlag == true and .mcpServers.openboard.command == "kaku-board"' "$h/.gemini/config/mcp_config.json"
check "niri: Gemini deja tinyfish, ticktick y honcho" \
  jq -e --arg auth "Bearer hch-test-key" '
    .mcpServers.tinyfish == {"url":"https://agent.tinyfish.ai/mcp","disabled":false}
    and .mcpServers.ticktick == {"url":"https://mcp.ticktick.com","disabled":false}
    and .mcpServers.honcho == {"url":"https://mcp.honcho.dev","headers":{"X-Honcho-Plugin":"antigravity","X-Honcho-Workspace-ID":"UNICA","Authorization":$auth},"disabled":false}
  ' "$h/.gemini/config/mcp_config.json"
check "niri: con clave, mcp_config.json queda en 600" \
  [ "$(stat -c %a "$h/.gemini/config/mcp_config.json")" == "600" ]
check "niri: la salida no imprime la clave" \
  [ -z "$(PATH="$h/bin:/usr/bin:/bin" bash "$h/hook.sh" | grep -F 'hch-test-key' || true)" ]
check "niri: instala la CLI una vez" \
  [ "$(grep -c '^install ' "$h/state/npm.log")" -eq 1 ]

g_inode="$(stat -c %i "$h/.grok/config.toml")"
m_inode="$(stat -c %i "$h/.gemini/config/mcp_config.json")"
: > "$h/state/grok.log"
: > "$h/state/npm.log"
check "niri segunda corrida: termina con 0" run_hook "$h"
check "niri segunda corrida: no reinstala el plugin" \
  [ -z "$(grep -F 'plugin install' "$h/state/grok.log" || true)" ]
check "niri segunda corrida: no reinstala la CLI" \
  [ -z "$(grep -E '^install( |$)' "$h/state/npm.log" || true)" ]
check "niri segunda corrida: mismo inode de Grok" \
  [ "$g_inode" == "$(stat -c %i "$h/.grok/config.toml")" ]
check "niri segunda corrida: mismo inode de Gemini" \
  [ "$m_inode" == "$(stat -c %i "$h/.gemini/config/mcp_config.json")" ]

h="$(mktemp -d "$WORK/niri-classic.XXXX")"
render_hook "$h" niri-classic
install_fakes "$h"
mkdir -p "$h/.gemini/config"
cat > "$h/.gemini/config/mcp_config.json" << 'EOF'
{
  "mcpServers": {
    "openboard": {
      "command": "kaku-board",
      "args": ["mcp"],
      "disabled": false
    }
  }
}
EOF
check "niri-classic sin clave: termina con 0" run_hook "$h"
check "niri-classic sin clave: Gemini conserva openboard y siembra sin autenticar" \
  jq -e '
    .mcpServers.openboard.command == "kaku-board"
    and .mcpServers.tinyfish == {"url":"https://agent.tinyfish.ai/mcp","disabled":false}
    and .mcpServers.ticktick == {"url":"https://mcp.ticktick.com","disabled":false}
    and .mcpServers.honcho == {"url":"https://mcp.honcho.dev","headers":{"X-Honcho-Plugin":"antigravity","X-Honcho-Workspace-ID":"UNICA"},"disabled":false}
    and (.mcpServers.honcho.headers | has("Authorization") | not)
  ' "$h/.gemini/config/mcp_config.json"
nc_inode="$(stat -c %i "$h/.gemini/config/mcp_config.json")"
check "niri-classic segunda corrida: termina con 0" run_hook "$h"
check "niri-classic segunda corrida: mismo inode de Gemini" \
  [ "$nc_inode" == "$(stat -c %i "$h/.gemini/config/mcp_config.json")" ]

h="$(mktemp -d "$WORK/bad.XXXX")"
render_hook "$h" niri-classic
install_fakes "$h"
mkdir -p "$h/.grok"
printf '[ui\nbroken =\n' > "$h/.grok/config.toml"
bad_sum="$(sha256sum "$h/.grok/config.toml")"
rc=0
PATH="$h/bin:/usr/bin:/bin" bash "$h/hook.sh" >/dev/null 2>&1 || rc=$?
check "TOML inválido: falla con código != 0" [ "$rc" -ne 0 ]
check "TOML inválido: no modifica el archivo" [ "$bad_sum" == "$(sha256sum "$h/.grok/config.toml")" ]
check "TOML inválido: no crea mcp_config.json" [ ! -e "$h/.gemini/config/mcp_config.json" ]

h="$(mktemp -d "$WORK/json.XXXX")"
render_hook "$h" niri
install_fakes "$h"
mkdir -p "$h/.gemini/config"
printf '{invalid\n' > "$h/.gemini/config/mcp_config.json"
bad_sum="$(sha256sum "$h/.gemini/config/mcp_config.json")"
rc=0
PATH="$h/bin:/usr/bin:/bin" bash "$h/hook.sh" >/dev/null 2>&1 || rc=$?
check "JSON inválido: falla con código != 0" [ "$rc" -ne 0 ]
check "JSON inválido: no modifica el archivo" [ "$bad_sum" == "$(sha256sum "$h/.gemini/config/mcp_config.json")" ]

h="$(mktemp -d "$WORK/rollo.XXXX")"
render_hook "$h" rollo
check "rollo: el render sale sin configurar" grep -F -q 'omitidos para rollo' "$h/hook.sh"
check "rollo: termina con 0" bash "$h/hook.sh"
check "rollo: no crea config de Grok" [ ! -e "$h/.grok/config.toml" ]
check "rollo: no crea mcp_config.json" [ ! -e "$h/.gemini/config/mcp_config.json" ]

printf '\n%d passed, %d failed\n' "$PASS_COUNT" "$FAIL_COUNT"
[ "$FAIL_COUNT" -eq 0 ]
