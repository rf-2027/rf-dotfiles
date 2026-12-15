#!/usr/bin/env bash
# ==============================================================================
# test-statusline-hooks.sh — verifica que los hooks run_after de statusline
# (agy y grok) corran en cada apply, reparen la configuración
# si la app recrea el archivo, conserven el resto y sean idempotentes.
# Grok se instala en todas las secciones menos guest y sandbox.
# ==============================================================================
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
AGY_HOOK="$REPO_ROOT/run_after_configure-agy-statusline.sh.tmpl"
GROK_HOOK="$REPO_ROOT/run_after_configure-grok-statusline.sh.tmpl"
IGNORE="$REPO_ROOT/.chezmoiignore.tmpl"

PASS_COUNT=0
FAIL_COUNT=0
pass() { PASS_COUNT=$((PASS_COUNT + 1)); printf '  [PASS] %s\n' "$1"; }
fail() { FAIL_COUNT=$((FAIL_COUNT + 1)); printf '  [FAIL] %s\n' "$1" >&2; }
check() { local d="$1"; shift; if "$@" > /dev/null; then pass "$d"; else fail "$d"; fi; }

for tool in chezmoi jq; do
  command -v "$tool" >/dev/null || { echo "falta $tool" >&2; exit 1; }
done

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

fresh_home() { rm -rf "${WORK:?}/$1"; mkdir -p "$WORK/$1"; printf '%s' "$WORK/$1"; }
render_hook() {
  local tmpl="$1" h="$2" out="$3"
  HOME="$h" chezmoi execute-template --source="$REPO_ROOT" < "$tmpl" > "$out"
}

# --- Checks estáticos ---------------------------------------------------------
check "agy hook existe y es ejecutable" [ -x "$AGY_HOOK" ]
check "agy hook no es run_onchange" [ -z "$(basename "$AGY_HOOK" | grep -F onchange || true)" ]
check "agy hook sin rutas /home/ hardcodeadas" [ -z "$(grep -F '/home/' "$AGY_HOOK" || true)" ]
check "agy hook antiguo run_onchange eliminado" [ ! -e "$REPO_ROOT/run_onchange_after_configure-agy-statusline.sh.tmpl" ]

check "grok hook existe y es ejecutable" [ -x "$GROK_HOOK" ]
check "grok hook no es run_onchange" [ -z "$(basename "$GROK_HOOK" | grep -F onchange || true)" ]
check "grok hook sin rutas /home/ hardcodeadas" [ -z "$(grep -F '/home/' "$GROK_HOOK" || true)" ]
check "grok hook omite guest" grep -F -q 'eq .chezmoi.username "guest"' "$GROK_HOOK"
check "grok hook omite sandbox" grep -F -q 'eq .chezmoi.username "sandbox"' "$GROK_HOOK"
check "chezmoiignore omite el script de grok para guest" grep -F -q 'eq .chezmoi.username "guest"' "$IGNORE"
check "chezmoiignore omite el script de grok para sandbox" grep -F -q '.grok/statusline.sh' "$IGNORE"
check "el script de statusline de cursor ya no está en la fuente" [ ! -e "$REPO_ROOT/dot_config/cursor/executable_statusline.sh" ]
check "el script de grok está en la fuente" [ -x "$REPO_ROOT/dot_grok/executable_statusline.sh" ]

# --- AGY: archivo ausente -----------------------------------------------------
h="$(fresh_home agy-missing)"
render_hook "$AGY_HOOK" "$h" "$h/hook.sh"
check "agy render sin placeholders" [ -z "$(grep -F '{{' "$h/hook.sh" || true)" ]
check "agy ausente: termina con 0" bash "$h/hook.sh"
cfg="$h/.gemini/antigravity-cli/settings.json"
check "agy ausente: crea settings.json con statusLine y colorScheme dark" \
  jq -e --arg cmd "$h/.config/agy/statusline.sh" \
  '.statusLine == {type: "command", command: $cmd, stack_with_default: false} and .colorScheme == "dark"' "$cfg"
check "agy ausente: permisos 600" [ "$(stat -c %a "$cfg")" == "600" ]

# --- AGY: archivo recreado sin statusLine (caso real) -------------------------
h="$(fresh_home agy-reset)"
mkdir -p "$h/.gemini/antigravity-cli"
cfg="$h/.gemini/antigravity-cli/settings.json"
cat > "$cfg" <<'JSON'
{
  "allowNonWorkspaceAccess": true,
  "toolPermission": "always-proceed",
  "trustedWorkspaces": ["/", "/tmp"]
}
JSON
chmod 600 "$cfg"
render_hook "$AGY_HOOK" "$h" "$h/hook.sh"
check "agy recreado: termina con 0" bash "$h/hook.sh"
check "agy recreado: inyecta statusLine" \
  jq -e --arg cmd "$h/.config/agy/statusline.sh" \
  '.statusLine == {type: "command", command: $cmd, stack_with_default: false}' "$cfg"
check "agy recreado: conserva claves existentes" \
  jq -e '.allowNonWorkspaceAccess == true and .toolPermission == "always-proceed" and (.trustedWorkspaces | length) == 2' "$cfg"
check "agy recreado: conserva permisos 600" [ "$(stat -c %a "$cfg")" == "600" ]

# --- AGY: idempotencia (no reescribe si ya coincide) --------------------------
inode1="$(stat -c %i "$cfg")"
sum1="$(sha256sum "$cfg")"
check "agy segunda corrida: termina con 0" bash "$h/hook.sh"
check "agy segunda corrida: mismo inode" [ "$inode1" == "$(stat -c %i "$cfg")" ]
check "agy segunda corrida: mismo contenido" [ "$sum1" == "$(sha256sum "$cfg")" ]

# --- AGY: JSON inválido no se trunca ------------------------------------------
h="$(fresh_home agy-invalid)"
mkdir -p "$h/.gemini/antigravity-cli"
cfg="$h/.gemini/antigravity-cli/settings.json"
printf '{"broken": ' > "$cfg"
bad_sum="$(sha256sum "$cfg")"
render_hook "$AGY_HOOK" "$h" "$h/hook.sh"
rc=0; bash "$h/hook.sh" >/dev/null 2>&1 || rc=$?
check "agy inválido: falla con código != 0" [ "$rc" -ne 0 ]
check "agy inválido: no modifica el archivo" [ "$bad_sum" == "$(sha256sum "$cfg")" ]

# --- GROK: crea la sección y conserva el resto --------------------------------
h="$(fresh_home grok-existing)"
mkdir -p "$h/.grok"
printf '%s\n' '[ui]' 'permission_mode = "always-approve"' > "$h/.grok/config.toml"
chmod 600 "$h/.grok/config.toml"
render_hook "$GROK_HOOK" "$h" "$h/hook.sh"
check "grok render sin placeholders" [ -z "$(grep -F '{{' "$h/hook.sh" || true)" ]
check "grok este usuario no sale antes" bash -c '! grep -F -q "Statusline de Grok omitido" "$1"' _ "$h/hook.sh"
check "grok existente: termina con 0" bash "$h/hook.sh"
check "grok existente: deja el comando" grep -F -q 'command = "~/.grok/statusline.sh"' "$h/.grok/config.toml"
check "grok existente: deja refresh_interval" grep -F -q 'refresh_interval = 300' "$h/.grok/config.toml"
check "grok existente: conserva permission_mode" grep -F -q 'permission_mode = "always-approve"' "$h/.grok/config.toml"
check "grok existente: conserva permisos 600" [ "$(stat -c %a "$h/.grok/config.toml")" == "600" ]

g_inode="$(stat -c %i "$h/.grok/config.toml")"
g_sum="$(sha256sum "$h/.grok/config.toml")"
check "grok segunda corrida: termina con 0" bash "$h/hook.sh"
check "grok segunda corrida: mismo inode" [ "$g_inode" == "$(stat -c %i "$h/.grok/config.toml")" ]
check "grok segunda corrida: mismo contenido" [ "$g_sum" == "$(sha256sum "$h/.grok/config.toml")" ]

# --- GROK: archivo ausente ----------------------------------------------------
h="$(fresh_home grok-missing)"
render_hook "$GROK_HOOK" "$h" "$h/hook.sh"
check "grok ausente: termina con 0" bash "$h/hook.sh"
check "grok ausente: crea config.toml con la sección" grep -F -q '[ui.status_line]' "$h/.grok/config.toml"

printf '\n%d passed, %d failed\n' "$PASS_COUNT" "$FAIL_COUNT"
[ "$FAIL_COUNT" -eq 0 ]
