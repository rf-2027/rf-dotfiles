#!/usr/bin/env bash
# shellcheck disable=SC2016
# ==============================================================================
# test-cloudflare-setup.sh — Verifica rf-cloudflare-check, el generador systemd
# 95-cloudflare-env, la carga segura de CLOUDFLARE_ACCOUNT_ID /
# CLOUDFLARE_API_TOKEN desde ~/.config/cloudflare/ en bash/fish/zsh y la
# ausencia de credenciales/IDs reales en el repositorio.
# ==============================================================================
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
HELPER="$REPO_ROOT/dot_local/bin/executable_rf-cloudflare-check"
GEN="$REPO_ROOT/dot_config/systemd/user-environment-generators/executable_95-cloudflare-env"
MANIFEST="$REPO_ROOT/.chezmoidata/mcp-servers.json"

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

check "rf-cloudflare-check existe y es ejecutable" [ -x "$HELPER" ]
check "95-cloudflare-env existe y es ejecutable" [ -x "$GEN" ]
check "rf-cloudflare-check no hardcodea /home/<user>" [ -z "$(grep -F '/home/' "$HELPER" || true)" ]
check "95-cloudflare-env no hardcodea /home/<user>" [ -z "$(grep -F '/home/' "$GEN" || true)" ]
if command -v shellcheck >/dev/null 2>&1; then
  check "rf-cloudflare-check pasa shellcheck" shellcheck "$HELPER"
  check "95-cloudflare-env pasa shellcheck" shellcheck "$GEN"
fi

# --- Sin fugas de Account ID real ni correos personales en archivos Cloudflare -
check "ningún archivo Cloudflare versionado contiene Account ID de 32 hex ni email" \
  bash -c '
    ! grep -En "[0-9a-f]{32}|@ujmd\.edu\.sv" "$1" "$2" "$3" "$4" "$5"
  ' _ "$HELPER" "$GEN" "$MANIFEST" "$REPO_ROOT/run_after_configure-agent-mcps.sh.tmpl" "$REPO_ROOT/scripts/sync-agent-mcps.py"

# --- Perfiles: helper en clavis/omarchy/nyxuri; generator solo en clavis -------
: > "$WORK/managed.toml"
managed_files() {
  CHEZMOI_PROFILE="$1" chezmoi managed \
    --source="$REPO_ROOT" \
    --config="$WORK/managed.toml" \
    --persistent-state="$WORK/managed.boltdb" \
    --include=files -p relative
}
for profile in clavis omarchy nyxuri; do
  check "$profile gestiona .local/bin/rf-cloudflare-check" \
    grep -Fxq '.local/bin/rf-cloudflare-check' <(managed_files "$profile")
done
check "clavis-upstream excluye .local/bin/rf-cloudflare-check" \
  [ -z "$(managed_files clavis-upstream | grep -F 'rf-cloudflare-check' || true)" ]

check "clavis gestiona .config/systemd/user-environment-generators/95-cloudflare-env" \
  grep -Fxq '.config/systemd/user-environment-generators/95-cloudflare-env' <(managed_files clavis)
for profile in omarchy nyxuri clavis-upstream; do
  check "$profile excluye 95-cloudflare-env" \
    [ -z "$(managed_files "$profile" | grep -F '95-cloudflare-env' || true)" ]
done

# --- Helper --set-account, generator systemd y diagnóstico con binarios dobles -
h="$(mktemp -d "$WORK/cf.XXXX")"
mkdir -p "$h/bin" "$h/.agents/skills/cloudflare" "$h/.agents/skills/wrangler"
printf '# cloudflare\n' > "$h/.agents/skills/cloudflare/SKILL.md"
printf '# wrangler\n' > "$h/.agents/skills/wrangler/SKILL.md"

cat > "$h/bin/node" << 'EOF'
#!/usr/bin/env bash
echo "v22.14.0"
EOF
cat > "$h/bin/npm" << 'EOF'
#!/usr/bin/env bash
echo "10.9.2"
EOF
cat > "$h/bin/cf" << 'EOF'
#!/usr/bin/env bash
echo "cf 1.1.0"
EOF
cat > "$h/bin/agy" << 'EOF'
#!/usr/bin/env bash
if [[ "$1 $2" == "plugin list" ]]; then
  printf '%s\n' '[{"name":"cloudflare","enabled":true,"mcpServers":["cloudflare"]}]'
  exit 0
fi
exit 1
EOF
cat > "$h/bin/wrangler" << 'EOF'
#!/usr/bin/env bash
case "${1:-}" in
  --version) echo "wrangler 4.174.0" ;;
  whoami)
    printf 'Account Name | Account ID\nPersonal     | a1b2c3d4e5f60718293a4b5c6d7e8f90\n'
    ;;
  *) exit 0 ;;
esac
EOF
chmod +x "$h/bin/node" "$h/bin/npm" "$h/bin/cf" "$h/bin/agy" "$h/bin/wrangler"

rc=0
HOME="$h" XDG_CONFIG_HOME="$h/.config" "$HELPER" --set-account "invalid-id" >/dev/null 2>&1 || rc=$?
check "--set-account rechaza ID inválido" [ "$rc" -ne 0 ]

check "--set-account guarda ID válido con permisos 600" \
  bash -c '
    HOME="$1" XDG_CONFIG_HOME="$1/.config" "$2" --set-account "A1B2C3D4E5F60718293A4B5C6D7E8F90" >/dev/null \
    && [ "$(stat -c %a "$1/.config/cloudflare")" == "700" ] \
    && [ "$(stat -c %a "$1/.config/cloudflare/account-id")" == "600" ] \
    && [ "$(cat "$1/.config/cloudflare/account-id")" == "a1b2c3d4e5f60718293a4b5c6d7e8f90" ]
  ' _ "$h" "$HELPER"

# Crear api-token con 0600 y verificar que generator SOLO exporta ACCOUNT_ID (nunca API_TOKEN)
printf 'super-secret-cf-token-xyz\n' > "$h/.config/cloudflare/api-token"
chmod 600 "$h/.config/cloudflare/api-token"

gen_out="$(HOME="$h" XDG_CONFIG_HOME="$h/.config" "$GEN")"
check "95-cloudflare-env emite CLOUDFLARE_ACCOUNT_ID normalizado" \
  [ "$gen_out" == "CLOUDFLARE_ACCOUNT_ID=a1b2c3d4e5f60718293a4b5c6d7e8f90" ]
check "95-cloudflare-env NUNCA expone CLOUDFLARE_API_TOKEN" \
  [ -z "$(grep -F 'super-secret-cf-token-xyz' <<<"$gen_out" || true)" ]

# Sincronizar MCPs para niri en sandbox
python3 "$REPO_ROOT/scripts/sync-agent-mcps.py" --manifest "$MANIFEST" --home "$h" --user niri >/dev/null

out="$(HOME="$h" XDG_CONFIG_HOME="$h/.config" PATH="$h/bin:/usr/bin:/bin" \
  CLOUDFLARE_ACCOUNT_ID="a1b2c3d4e5f60718293a4b5c6d7e8f90" \
  CLOUDFLARE_API_TOKEN="super-secret-cf-token-xyz" \
  "$HELPER")"
check "diagnóstico completo termina con 0 cuando todo está OK (incluye subshell no interactiva)" [ -n "$out" ]
check "diagnóstico valida sh -c wrangler whoami" grep -Fq "sh -c 'wrangler whoami'" <<<"$out"
check "diagnóstico nunca imprime api-token" [ -z "$(grep -F 'super-secret-cf-token-xyz' <<<"$out" || true)" ]
check "diagnóstico nunca imprime account-id completo" [ -z "$(grep -F 'a1b2c3d4e5f60718293a4b5c6d7e8f90' <<<"$out" || true)" ]

# Permisos inseguros en api-token deben fallar
chmod 644 "$h/.config/cloudflare/api-token"
rc=0
HOME="$h" XDG_CONFIG_HOME="$h/.config" PATH="$h/bin:/usr/bin:/bin" "$HELPER" >/dev/null 2>&1 || rc=$?
check "api-token con permisos 644 falla el chequeo" [ "$rc" -ne 0 ]
chmod 600 "$h/.config/cloudflare/api-token"

# --- Carga de entorno en bash, fish y zsh desde ~/.config/cloudflare/ ---------
HOME="$h" chezmoi execute-template \
  --source="$REPO_ROOT" \
  --override-data "{\"chezmoi\":{\"username\":\"niri\",\"homeDir\":\"$h\"}}" \
  < "$REPO_ROOT/dot_bashrc.tmpl" > "$h/.bashrc"

bash_vals="$(env -i HOME="$h" PATH="/usr/bin:/bin" bash -c 'source "$1"; printf "%s|%s" "${CLOUDFLARE_ACCOUNT_ID:-}" "${CLOUDFLARE_API_TOKEN:-}"' _ "$h/.bashrc")"
check "bash exporta CLOUDFLARE_ACCOUNT_ID y CLOUDFLARE_API_TOKEN desde archivos locales" \
  [ "$bash_vals" == "a1b2c3d4e5f60718293a4b5c6d7e8f90|super-secret-cf-token-xyz" ]

if command -v fish >/dev/null 2>&1; then
  fish_vals="$(env -i HOME="$h" PATH="/usr/bin:/bin" fish --no-config -c 'source "$argv[1]"; printf "%s|%s" "$CLOUDFLARE_ACCOUNT_ID" "$CLOUDFLARE_API_TOKEN"' "$REPO_ROOT/dot_config/fish/conf.d/rf-common.fish")"
  check "fish exporta CLOUDFLARE_ACCOUNT_ID y CLOUDFLARE_API_TOKEN desde archivos locales" \
    [ "$fish_vals" == "a1b2c3d4e5f60718293a4b5c6d7e8f90|super-secret-cf-token-xyz" ]
fi

if command -v zsh >/dev/null 2>&1; then
  zsh_vals="$(env -i HOME="$h" PATH="/usr/bin:/bin" zsh -f -c 'source "$1"; printf "%s|%s" "${CLOUDFLARE_ACCOUNT_ID:-}" "${CLOUDFLARE_API_TOKEN:-}"' _ "$REPO_ROOT/dot_zshenv")"
  check "zsh (~/.zshenv) exporta CLOUDFLARE_ACCOUNT_ID y CLOUDFLARE_API_TOKEN" \
    [ "$zsh_vals" == "a1b2c3d4e5f60718293a4b5c6d7e8f90|super-secret-cf-token-xyz" ]
  zdot_vals="$(env -i HOME="$h" PATH="/usr/bin:/bin" zsh -f -c 'source "$1"; printf "%s|%s" "${CLOUDFLARE_ACCOUNT_ID:-}" "${CLOUDFLARE_API_TOKEN:-}"' _ "$REPO_ROOT/dot_config/zsh/dot_zshenv")"
  check "zsh (ZDOTDIR/.zshenv) exporta CLOUDFLARE_ACCOUNT_ID y CLOUDFLARE_API_TOKEN" \
    [ "$zdot_vals" == "a1b2c3d4e5f60718293a4b5c6d7e8f90|super-secret-cf-token-xyz" ]
fi

printf '\n%d passed, %d failed\n' "$PASS_COUNT" "$FAIL_COUNT"
[ "$FAIL_COUNT" -eq 0 ]
