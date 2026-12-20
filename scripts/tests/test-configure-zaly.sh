#!/usr/bin/env bash
# shellcheck disable=SC2016
# ==============================================================================
# test-configure-zaly.sh — Hook de configuración de zaly
# Verifica que run_after_configure-zaly.sh.tmpl mezcle scripts/zaly-settings.json
# en ~/.config/zaly/config.json preservando "resources" y "mcp", que sea
# idempotente, que omita perfiles guest/sandbox y que no pise un JSON inválido.
# Sandbox: no toca $HOME real.
# ==============================================================================
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
HOOK="$REPO_ROOT/run_after_configure-zaly.sh.tmpl"
FRAGMENT="$REPO_ROOT/scripts/zaly-settings.json"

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

check "hook existe" [ -f "$HOOK" ]
check "fragmento existe y es JSON válido" jq -e . "$FRAGMENT" >/dev/null
check "hook no es run_onchange" [ -z "$(basename "$HOOK" | grep -F onchange || true)" ]

render_hook() {
  local h="$1" user="$2"
  HOME="$h" chezmoi execute-template \
    --source="$REPO_ROOT" \
    --override-data "{\"chezmoi\":{\"username\":\"$user\",\"homeDir\":\"$h\"}}" \
    < "$HOOK" > "$h/hook.sh"
  chmod +x "$h/hook.sh"
}

# --- Caso 1: crea config desde cero -------------------------------------------
h="$(mktemp -d "$WORK/nuevo.XXXX")"
render_hook "$h" niri
check "render sin placeholders" [ -z "$(grep -F '{{' "$h/hook.sh" || true)" ]
if command -v shellcheck >/dev/null 2>&1; then
  check "hook renderizado pasa shellcheck" shellcheck "$h/hook.sh"
fi
check "sin config previa: termina con 0" bash "$h/hook.sh"
check "sin config previa: crea config.json con el fragmento" \
  jq -e --slurpfile frag "$FRAGMENT" '. == $frag[0]' "$h/.config/zaly/config.json" >/dev/null
check "sin config previa: queda en 600" [ "$(stat -c %a "$h/.config/zaly/config.json")" == "600" ]

# --- Caso 2: mezcla preservando resources y mcp -------------------------------
h="$(mktemp -d "$WORK/merge.XXXX")"
mkdir -p "$h/.config/zaly"
cat > "$h/.config/zaly/config.json" << 'EOF'
{
  "resources": {"proj": {"configHash": "abc", "include": ["config.json"]}},
  "mcp": {"openboard": {"type": "stdio"}},
  "permissions": {"preset": "permissive"}
}
EOF
chmod 600 "$h/.config/zaly/config.json"
render_hook "$h" niri
check "merge: termina con 0" bash "$h/hook.sh"
check "merge: aplica el fragmento, conserva resources y mcp" \
  jq -e --slurpfile frag "$FRAGMENT" '
    .permissions == $frag[0].permissions
    and .tools == $frag[0].tools
    and .ui == $frag[0].ui
    and .resources.proj.configHash == "abc"
    and .mcp.openboard.type == "stdio"
  ' "$h/.config/zaly/config.json" >/dev/null
before_inode="$(stat -c %i "$h/.config/zaly/config.json")"
check "segunda corrida: termina con 0" bash "$h/hook.sh"
check "segunda corrida: idempotente (mismo inode)" \
  [ "$before_inode" = "$(stat -c %i "$h/.config/zaly/config.json")" ]

# --- Caso 3: guest/sandbox se omiten ------------------------------------------
for user in guest sandbox; do
  h="$(mktemp -d "$WORK/$user.XXXX")"
  render_hook "$h" "$user"
  check "$user: termina con 0" bash "$h/hook.sh"
  check "$user: no crea config.json" [ ! -e "$h/.config/zaly/config.json" ]
done

# --- Caso 4: JSON inválido no se sobrescribe ----------------------------------
h="$(mktemp -d "$WORK/invalido.XXXX")"
mkdir -p "$h/.config/zaly"
printf '{"resources": ' > "$h/.config/zaly/config.json"
bad_sum="$(sha256sum "$h/.config/zaly/config.json")"
render_hook "$h" niri
rc=0
bash "$h/hook.sh" >/dev/null 2>&1 || rc=$?
check "JSON inválido: falla con código != 0" [ "$rc" -ne 0 ]
check "JSON inválido: no modifica config.json" \
  [ "$bad_sum" = "$(sha256sum "$h/.config/zaly/config.json")" ]

printf '\n  %d passed, %d failed\n' "$PASS_COUNT" "$FAIL_COUNT"
[ "$FAIL_COUNT" -eq 0 ]
