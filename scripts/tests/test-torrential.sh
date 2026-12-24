#!/usr/bin/env bash
# Prueba unitaria para la integración de torrential en rf-dotfiles.
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

PASS=0
fail() {
  echo "FAIL: $1" >&2
  exit 1
}
ok() {
  PASS=$((PASS + 1))
  echo "  ok: $1"
}

echo "==> Probando integración de torrential..."

# 1. modify_config.yaml.tmpl sobre archivo vacío
out_empty="$(python3 "$REPO_ROOT/dot_config/torrential/modify_config.yaml.tmpl" < /dev/null)"
grep -qx 'updates: auto' <<<"$out_empty" || fail "falta updates: auto en vacío"
grep -qx 'player: mpv' <<<"$out_empty" || fail "falta player: mpv en vacío"
grep -q 'online: true' <<<"$out_empty" || fail "falta subtitles.online: true en vacío"
ok "modify_config.yaml.tmpl inicializa archivo vacío"

# 2. Preserva preferences.language y sources.torznab
input_existing=$'preferences:\n  language: es\nsources:\n  torznab:\n    - name: prowlarr\n      url: http://localhost:9696\n      api_key: secret\n'
out_existing="$(python3 "$REPO_ROOT/dot_config/torrential/modify_config.yaml.tmpl" <<<"$input_existing")"
grep -q 'language: es' <<<"$out_existing" || fail "perdió preferences.language"
grep -q 'api_key: secret' <<<"$out_existing" || fail "perdió sources.torznab"
grep -qx 'updates: auto' <<<"$out_existing" || fail "no agregó updates: auto"
grep -qx 'player: mpv' <<<"$out_existing" || fail "no agregó player: mpv"
grep -q 'online: true' <<<"$out_existing" || fail "no agregó subtitles.online: true"
ok "modify_config.yaml.tmpl preserva preferences.language y sources.torznab"

# 3. Idempotencia byte a byte
out_idem="$(python3 "$REPO_ROOT/dot_config/torrential/modify_config.yaml.tmpl" <<<"$out_existing")"
[[ "$out_idem" == "$out_existing" ]] || fail "modify_config.yaml.tmpl no es idempotente"
ok "modify_config.yaml.tmpl es idempotente byte a byte"

# 4. rf-torrential-webapp en modos es y auto con fake binaries
FAKE_BIN="$TMP/bin"
LOG="$TMP/calls.log"
mkdir -p "$FAKE_BIN"

cat >"$FAKE_BIN/torrential" <<'EOF'
#!/usr/bin/env bash
echo "torrential $*" >>"$TEST_LOG"
if [[ "${1:-}" == "web" ]]; then
  echo '{"schema":1,"type":"web","url":"http://127.0.0.1:47919","opened":false}'
fi
EOF
cat >"$FAKE_BIN/ravn-launch-webapp" <<'EOF'
#!/usr/bin/env bash
echo "ravn-launch-webapp $*" >>"$TEST_LOG"
EOF
chmod +x "$FAKE_BIN/torrential" "$FAKE_BIN/ravn-launch-webapp"

TEST_LOG="$LOG" XDG_STATE_HOME="$TMP/state" PATH="$FAKE_BIN:$PATH" \
  "$REPO_ROOT/dot_local/bin/executable_rf-torrential-webapp" es
grep -qx 'torrential setup --language spanish' "$LOG" || fail "modo es no fijó spanish"
grep -qx "ravn-launch-webapp http://localhost:47919/ --user-data-dir=$TMP/state/rf-torrential-webapp/es --profile-directory=TorrentialES --no-first-run --no-default-browser-check" "$LOG" || fail "modo es no pasó URL y perfil TorrentialES"
ok "rf-torrential-webapp modo es"

: >"$LOG"
TEST_LOG="$LOG" XDG_STATE_HOME="$TMP/state" PATH="$FAKE_BIN:$PATH" \
  "$REPO_ROOT/dot_local/bin/executable_rf-torrential-webapp" auto
grep -qx 'torrential setup --language auto' "$LOG" || fail "modo auto no fijó auto"
grep -qx "ravn-launch-webapp http://localhost:47919/ --user-data-dir=$TMP/state/rf-torrential-webapp/en --profile-directory=TorrentialEN --no-first-run --no-default-browser-check" "$LOG" || fail "modo auto no pasó URL y perfil TorrentialEN"
ok "rf-torrential-webapp modo auto"

# 5. mpv.conf tiene alang y slang ES+EN
grep -q '^alang=.*es.*en' "$REPO_ROOT/dot_config/mpv/mpv.conf" || fail "mpv.conf sin alang ES+EN"
grep -q '^slang=.*es.*en' "$REPO_ROOT/dot_config/mpv/mpv.conf" || fail "mpv.conf sin slang ES+EN"
ok "mpv.conf configura alang y slang bilingües"

# 6. Gobernanza en .chezmoiignore.tmpl (incluido en clavis, excluido en clavis-upstream/omarchy/nyxuri)
for prof in clavis-upstream omarchy nyxuri; do
  managed="$(CHEZMOI_PROFILE="$prof" chezmoi managed -S "$REPO_ROOT" 2>/dev/null || true)"
  if grep -qE 'torrential' <<<"$managed"; then
    fail "perfil $prof no debería gestionar torrential"
  fi
done
managed_clavis="$(CHEZMOI_PROFILE=clavis chezmoi managed -S "$REPO_ROOT" 2>/dev/null || true)"
grep -q '.config/torrential/config.yaml' <<<"$managed_clavis" || fail "clavis no gestiona .config/torrential/config.yaml"
grep -q '.local/bin/rf-torrential-webapp' <<<"$managed_clavis" || fail "clavis no gestiona .local/bin/rf-torrential-webapp"
ok "gobernanza por perfil en .chezmoiignore.tmpl"

echo "PASS: $PASS pruebas superadas."
