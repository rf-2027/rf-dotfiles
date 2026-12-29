#!/usr/bin/env bash
# shellcheck disable=SC2016
# ==============================================================================
# test-niri-agent-mcps.sh — Motor unificado de MCPs, plugins, skills y CLIs
# para niri, niri-classic y otros usuarios (openboard, tinyfish, ticktick,
# honcho, cloudflare + plugin AGY + skills Cloudflare + cf CLI).
# Sandboxes: no toca $HOME ni la red; grok, agy y npm son dobles.
# ==============================================================================
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
HOOK="$REPO_ROOT/run_after_configure-agent-mcps.sh.tmpl"
INSTALL_HOOK="$REPO_ROOT/run_after_00-install-grok-unified.sh.tmpl"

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
check "hook instala el plugin tinyfish con --trust" grep -F -q 'plugin install tinyfish --trust' "$HOOK"
check "hook agrega el marketplace oficial de Grok" grep -F -q 'xai-org/plugin-marketplace' "$HOOK"
check "hook instala el plugin oficial cloudflare en AGY" grep -F -q 'cloudflare@antigravity-plugins-partners' "$HOOK"
check "hook declara la CLI de TickTick y cf" \
  bash -c 'grep -Fq "@ticktick/ticktick-cli" "$1" && grep -Fq "ensure_npm_global \"cf\"" "$1"' _ "$HOOK"
check "hook prefiere ~/.local/bin/grok" grep -F -q 'home/.local/bin/grok' "$HOOK"
check "install-grok-unified existe" [ -x "$INSTALL_HOOK" ]
check "install-grok-unified no es run_onchange" \
  [ -z "$(basename "$INSTALL_HOOK" | grep -F onchange || true)" ]
check "install-grok-unified ordena antes de configure-agent-mcps" \
  [ "00-install-grok-unified.sh" '<' "configure-agent-mcps.sh" ]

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
  cat > "$h/bin/agy" << EOF
#!/usr/bin/env bash
printf '%s\n' "\$*" >> "$h/state/agy.log"
case "\$1 \$2" in
  "plugin list")
    if [[ -f "$h/state/agy-cf-installed" ]]; then
      printf '%s\n' '[{"name":"cloudflare","enabled":true,"mcpServers":["cloudflare"]}]'
    else
      printf '%s\n' '[]'
    fi
    ;;
  "plugin install")
    if [[ "\$3" != "cloudflare@antigravity-plugins-partners" ]]; then
      echo "agy install inesperado: \$*" >&2
      exit 1
    fi
    mkdir -p "$h/.gemini/config/plugins/cloudflare/skills/cloudflare" \
             "$h/.gemini/config/plugins/cloudflare/skills/wrangler"
    printf '# cloudflare\n' > "$h/.gemini/config/plugins/cloudflare/skills/cloudflare/SKILL.md"
    printf '# wrangler\n' > "$h/.gemini/config/plugins/cloudflare/skills/wrangler/SKILL.md"
    touch "$h/state/agy-cf-installed"
    echo "installed cloudflare plugin"
    ;;
  *)
    echo "agy inesperado: \$*" >&2
    exit 1
    ;;
esac
EOF
  cat > "$h/bin/npm" << EOF
#!/usr/bin/env bash
printf '%s\n' "\$*" >> "$h/state/npm.log"
if [[ "\$1" == "ls" ]]; then
  pkg="\${*: -1}"
  [[ -f "$h/state/npm-\${pkg//\//_}" ]]
  exit
fi
if [[ "\$1" == "install" ]]; then
  [[ -n "\${NPM_CONFIG_PREFIX:-}" ]] || { echo "falta prefix" >&2; exit 1; }
  pkg="\${*: -1}"
  case "\$pkg" in
    @ticktick/ticktick-cli|cf)
      touch "$h/state/npm-\${pkg//\//_}"
      exit 0
      ;;
  esac
fi
echo "npm inesperado: \$*" >&2
exit 1
EOF
  chmod +x "$h/bin/grok" "$h/bin/agy" "$h/bin/npm"
}

run_hook() {
  local h="$1"
  PATH="$h/bin:/usr/bin:/bin" bash "$h/hook.sh"
}

# --- Caso 1: niri con clave Honcho, archivo Cloudflare y skill local existente -
h="$(mktemp -d "$WORK/niri.XXXX")"
render_hook "$h" niri
if command -v shellcheck >/dev/null 2>&1; then
  check "hook renderizado (niri) pasa shellcheck" shellcheck "$h/hook.sh"
fi
check "render de niri sin placeholders" [ -z "$(grep -F '{{' "$h/hook.sh" || true)" ]
install_fakes "$h"
mkdir -p "$h/.grok" "$h/.gemini/config" "$h/.config/honcho" "$h/.config/cloudflare" "$h/.agents/skills/rf-local"
printf '# custom\n' > "$h/.agents/skills/rf-local/SKILL.md"
printf '# Existing rules\n' > "$h/.gemini/AGENTS.md"
cat > "$h/.grok/config.toml" << 'EOF'
[ui]
permission_mode = "always-approve"

[[cli.channels.unified.sources]]
url = "https://example.invalid/cli"
auth = "anonymous"

[mcp_servers.ticktick]
url = "https://old.example/ticktick"
enabled = false
EOF
chmod 600 "$h/.grok/config.toml"
cat > "$h/.gemini/config/mcp_config.json" << 'EOF'
{
  "customFlag": true,
  "mcpServers": {}
}
EOF
printf 'hch-test-key\n' > "$h/.config/honcho/api-key"
printf '0123456789abcdef0123456789abcdef\n' > "$h/.config/cloudflare/account-id"
chmod 644 "$h/.config/cloudflare/account-id"

check "niri: termina con 0" run_hook "$h"
check "niri: protege ~/.config/cloudflare en 700 y account-id en 600" \
  bash -c '[ "$(stat -c %a "$1")" == "700" ] && [ "$(stat -c %a "$2")" == "600" ]' \
    _ "$h/.config/cloudflare" "$h/.config/cloudflare/account-id"
check "niri: grok agrega marketplace e instala tinyfish --trust" \
  bash -c 'grep -Fq "plugin marketplace add xai-org/plugin-marketplace" "$1" && grep -Fq "plugin install tinyfish --trust" "$1"' _ "$h/state/grok.log"
check "niri: AGY instala plugin cloudflare@antigravity-plugins-partners" \
  grep -Fq 'plugin install cloudflare@antigravity-plugins-partners' "$h/state/agy.log"
check "niri: enlaza skills de Cloudflare en ~/.agents/skills sin tocar skills existentes" \
  bash -c '[ -L "$1/cloudflare" ] && [ -L "$1/wrangler" ] && [ -f "$1/rf-local/SKILL.md" ]' _ "$h/.agents/skills"
check "niri: Grok contiene openboard, tinyfish, ticktick y honcho (sin cloudflare)" \
  python3 - "$h/.grok/config.toml" << 'PY'
import sys, tomllib
from pathlib import Path
data = tomllib.loads(Path(sys.argv[1]).read_text())
ms = data["mcp_servers"]
ok = (
    ms["openboard"] == {"command": "rf-kaku-board-mcp", "args": ["mcp"], "env": {"OPENBOARD_STORE": "/z/kaku-board/OpenBoard.sqlite"}, "enabled": True}
    and ms["tinyfish"] == {"url": "https://agent.tinyfish.ai/mcp", "enabled": True}
    and ms["ticktick"] == {"url": "https://mcp.ticktick.com", "enabled": True}
    and ms["honcho"] == {
        "url": "https://mcp.honcho.dev",
        "enabled": True,
        "bearer_token_file": "~/.config/honcho/api-key",
        "headers": {"X-Honcho-Plugin": "grok", "X-Honcho-Workspace-ID": "UNICA"},
    }
    and "cloudflare" not in ms
)
sys.exit(0 if ok else 1)
PY
check "niri: Grok conserva fuente de canal, quita URL vieja y mantiene permisos 600" \
  bash -c 'grep -Fq "https://example.invalid/cli" "$1" && [ -z "$(grep -F "old.example" "$1" || true)" ] && [ "$(stat -c %a "$1")" == "600" ]' _ "$h/.grok/config.toml"
check "niri: AGY mcp_config.json deja openboard, tinyfish, ticktick, honcho (y NO duplica cloudflare porque lo trae el plugin)" \
  jq -e --arg auth "Bearer hch-test-key" '
    .customFlag == true
    and .mcpServers.openboard == {"command":"rf-kaku-board-mcp","args":["mcp"],"env":{"OPENBOARD_STORE":"/z/kaku-board/OpenBoard.sqlite"},"disabled":false}
    and .mcpServers.tinyfish == {"url":"https://agent.tinyfish.ai/mcp","disabled":false}
    and .mcpServers.ticktick == {"url":"https://mcp.ticktick.com","disabled":false}
    and .mcpServers.honcho == {"url":"https://mcp.honcho.dev","headers":{"X-Honcho-Plugin":"antigravity","X-Honcho-Workspace-ID":"UNICA","Authorization":$auth},"disabled":false}
    and (.mcpServers | has("cloudflare") | not)
  ' "$h/.gemini/config/mcp_config.json" >/dev/null
check "niri: con clave, mcp_config.json queda en 600" \
  [ "$(stat -c %a "$h/.gemini/config/mcp_config.json")" == "600" ]
check "niri: zaly deja openboard, tinyfish, ticktick y honcho con los headers de zaly" \
  jq -e --arg auth "Bearer hch-test-key" '
    .mcp.openboard == {"type":"stdio","command":"rf-kaku-board-mcp","args":["mcp"],"env":{"OPENBOARD_STORE":"/z/kaku-board/OpenBoard.sqlite"}}
    and .mcp.tinyfish == {"type":"http","url":"https://agent.tinyfish.ai/mcp"}
    and .mcp.ticktick == {"type":"http","url":"https://mcp.ticktick.com"}
    and .mcp.honcho == {"type":"http","url":"https://mcp.honcho.dev","headers":{"X-Honcho-Plugin":"zaly","X-Honcho-Workspace-ID":"UNICA","Authorization":$auth}}
    and (.mcp | has("cloudflare") | not)
  ' "$h/.config/zaly/config.json" >/dev/null
check "niri: zaly config.json queda en 600" \
  [ "$(stat -c %a "$h/.config/zaly/config.json")" == "600" ]
check "niri: Cursor deja openboard y cloudflare" \
  jq -e '
    .mcpServers.openboard == {"command":"rf-kaku-board-mcp","args":["mcp"],"env":{"OPENBOARD_STORE":"/z/kaku-board/OpenBoard.sqlite"}}
    and .mcpServers.cloudflare == {"url":"https://mcp.cloudflare.com/mcp"}
    and (.mcpServers | has("honcho") | not)
  ' "$h/.cursor/mcp.json" >/dev/null
check "niri: OpenCode deja openboard (local) y cloudflare (remote)" \
  jq -e '
    .mcp.servers.openboard == {"type":"local","command":["rf-kaku-board-mcp","mcp"],"environment":{"OPENBOARD_STORE":"/z/kaku-board/OpenBoard.sqlite"}}
    and .mcp.servers.cloudflare == {"type":"remote","url":"https://mcp.cloudflare.com/mcp"}
    and (.mcp.servers | has("honcho") | not)
  ' "$h/.config/opencode/opencode.json" >/dev/null
check "niri: añade regla de cf CLI a ~/.gemini/AGENTS.md (conservando existente) y ~/.config/opencode/AGENTS.md" \
  bash -c '
    grep -Fq "# Existing rules" "$1" \
    && grep -Fqx "When interacting with Cloudflare, use the cf CLI unless the project has a Wrangler configuration file." "$1" \
    && grep -Fqx "When interacting with Cloudflare, use the cf CLI unless the project has a Wrangler configuration file." "$2"
  ' _ "$h/.gemini/AGENTS.md" "$h/.config/opencode/AGENTS.md"
check "niri: la salida nunca imprime la clave" \
  [ -z "$(PATH="$h/bin:/usr/bin:/bin" bash "$h/hook.sh" | grep -F 'hch-test-key' || true)" ]
check "niri: instala @ticktick/ticktick-cli y cf una sola vez" \
  bash -c '[ "$(grep -c "^install .*\@ticktick/ticktick-cli" "$1")" -eq 1 ] && [ "$(grep -c "^install .* cf$" "$1")" -eq 1 ]' _ "$h/state/npm.log"

# Segunda corrida idempotente
i_grok="$(stat -c %i "$h/.grok/config.toml")"
i_agy="$(stat -c %i "$h/.gemini/config/mcp_config.json")"
i_cur="$(stat -c %i "$h/.cursor/mcp.json")"
i_oc="$(stat -c %i "$h/.config/opencode/opencode.json")"
i_zaly="$(stat -c %i "$h/.config/zaly/config.json")"
agents_md_lines="$(wc -l < "$h/.gemini/AGENTS.md")"
: > "$h/state/grok.log"
: > "$h/state/agy.log"
: > "$h/state/npm.log"
check "niri segunda corrida: termina con 0" run_hook "$h"
check "niri segunda corrida: no reinstala plugins ni CLIs" \
  bash -c '[ -z "$(grep -F "plugin install" "$1" || true)" ] && [ -z "$(grep -F "plugin install" "$2" || true)" ] && [ -z "$(grep -E "^install( |$)" "$3" || true)" ]' \
    _ "$h/state/grok.log" "$h/state/agy.log" "$h/state/npm.log"
check "niri segunda corrida: no duplica regla en AGENTS.md" \
  [ "$agents_md_lines" -eq "$(wc -l < "$h/.gemini/AGENTS.md")" ]
check "niri segunda corrida: mismos inodes en los 4 clientes" \
  bash -c '[ "$1" = "$(stat -c %i "$5")" ] && [ "$2" = "$(stat -c %i "$6")" ] && [ "$3" = "$(stat -c %i "$7")" ] && [ "$4" = "$(stat -c %i "$8")" ]' \
    _ "$i_grok" "$i_agy" "$i_cur" "$i_oc" \
    "$h/.grok/config.toml" "$h/.gemini/config/mcp_config.json" "$h/.cursor/mcp.json" "$h/.config/opencode/opencode.json"
check "niri segunda corrida: mismo inode en zaly" \
  [ "$i_zaly" = "$(stat -c %i "$h/.config/zaly/config.json")" ]

# --- Caso 2: niri-classic sin clave Honcho ------------------------------------
h="$(mktemp -d "$WORK/niri-classic.XXXX")"
render_hook "$h" niri-classic
install_fakes "$h"
check "niri-classic sin clave: termina con 0" run_hook "$h"
check "niri-classic sin clave: AGY siembra Honcho sin Authorization y plugin cloudflare" \
  bash -c '
    jq -e ".mcpServers.honcho == {\"url\":\"https://mcp.honcho.dev\",\"headers\":{\"X-Honcho-Plugin\":\"antigravity\",\"X-Honcho-Workspace-ID\":\"UNICA\"},\"disabled\":false} and (.mcpServers.honcho.headers | has(\"Authorization\") | not)" "$1" >/dev/null \
    && [ -f "$2/cloudflare/SKILL.md" ]
  ' _ "$h/.gemini/config/mcp_config.json" "$h/.agents/skills"
check "niri-classic sin clave: Cursor y OpenCode reciben cloudflare" \
  bash -c 'jq -e ".mcpServers.cloudflare.url == \"https://mcp.cloudflare.com/mcp\"" "$1" >/dev/null && jq -e ".mcp.servers.cloudflare.url == \"https://mcp.cloudflare.com/mcp\"" "$2" >/dev/null' \
    _ "$h/.cursor/mcp.json" "$h/.config/opencode/opencode.json"

# --- Caso 3: atomicidad transaccional ante TOML inválido ----------------------
h="$(mktemp -d "$WORK/bad.XXXX")"
render_hook "$h" niri-classic
install_fakes "$h"
mkdir -p "$h/.grok"
printf '[ui\nbroken =\n' > "$h/.grok/config.toml"
bad_sum="$(sha256sum "$h/.grok/config.toml")"
rc=0
PATH="$h/bin:/usr/bin:/bin" bash "$h/hook.sh" >/dev/null 2>&1 || rc=$?
check "TOML inválido: falla con código != 0" [ "$rc" -ne 0 ]
check "TOML inválido: no modifica config.toml" [ "$bad_sum" == "$(sha256sum "$h/.grok/config.toml")" ]
check "TOML inválido: no crea mcp_config.json, cursor ni opencode" \
  bash -c '[ ! -e "$1" ] && [ ! -e "$2" ] && [ ! -e "$3" ]' \
    _ "$h/.gemini/config/mcp_config.json" "$h/.cursor/mcp.json" "$h/.config/opencode/opencode.json"

# --- Caso 4: otro usuario (rollo) solo recibe openboard, nunca los de niri ----
h="$(mktemp -d "$WORK/rollo.XXXX")"
render_hook "$h" rollo
check "rollo: termina con 0 sin necesitar grok, agy ni npm" env PATH="/usr/bin:/bin" bash "$h/hook.sh"
check "rollo: recibe openboard y NO recibe cloudflare, tinyfish, ticktick ni honcho" \
  bash -c '
    jq -e ".mcpServers.openboard.command == \"rf-kaku-board-mcp\" and (.mcpServers | has(\"cloudflare\") | not) and (.mcpServers | has(\"honcho\") | not)" "$1" >/dev/null \
    && jq -e ".mcpServers.openboard.command == \"rf-kaku-board-mcp\" and (.mcpServers | has(\"cloudflare\") | not)" "$2" >/dev/null \
    && jq -e ".mcp.servers.openboard.type == \"local\" and (.mcp.servers | has(\"cloudflare\") | not)" "$3" >/dev/null
  ' _ "$h/.gemini/config/mcp_config.json" "$h/.cursor/mcp.json" "$h/.config/opencode/opencode.json"
check "rollo: no crea ~/.config/cloudflare, ~/.config/honcho ni ~/.gemini/AGENTS.md" \
  bash -c '[ ! -e "$1" ] && [ ! -e "$2" ] && [ ! -e "$3" ]' _ "$h/.config/cloudflare" "$h/.config/honcho" "$h/.gemini/AGENTS.md"

# --- Caso 5: AGY sin login / headless (unknown marketplace) avisa y continúa --
h="$(mktemp -d "$WORK/headless-agy.XXXX")"
render_hook "$h" niri-classic
install_fakes "$h"
cat > "$h/bin/agy" << 'EOF'
#!/usr/bin/env bash
case "$1 $2" in
  "plugin list") printf '%s\n' '[]' ;;
  "plugin install")
    echo "Error: unknown marketplace: antigravity-plugins-partners" >&2
    exit 1
    ;;
  *) exit 1 ;;
esac
EOF
chmod +x "$h/bin/agy"
check "AGY sin keyring/login: hook no bloquea chezmoi y termina con 0" run_hook "$h"
check "AGY sin keyring/login: igual instala cf CLI y añade regla en AGENTS.md" \
  bash -c '[ -f "$1/state/npm-cf" ] && grep -Fq "cf CLI" "$1/.gemini/AGENTS.md"' _ "$h"

printf '\n%d passed, %d failed\n' "$PASS_COUNT" "$FAIL_COUNT"
[ "$FAIL_COUNT" -eq 0 ]
