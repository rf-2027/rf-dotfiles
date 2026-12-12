#!/usr/bin/env bash
# ==============================================================================
# test-install-meslo-glow.sh — Pruebas de run_onchange_after_install-meslo-glow
# Sin red: usa curl y fc-cache falsos y archivos .zip reales construidos en /tmp.
# ==============================================================================
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"

PASS_COUNT=0
FAIL_COUNT=0

pass() {
  PASS_COUNT=$((PASS_COUNT + 1))
  printf '  [PASS] %s\n' "$1"
}

fail() {
  FAIL_COUNT=$((FAIL_COUNT + 1))
  printf '  [FAIL] %s\n' "$1" >&2
}

assert_eq() {
  local expected="$1" actual="$2" msg="$3"
  if [[ "$expected" == "$actual" ]]; then
    pass "$msg"
  else
    fail "$msg (esperado=$expected, actual=$actual)"
  fi
}

assert_ne() {
  local unexpected="$1" actual="$2" msg="$3"
  if [[ "$unexpected" != "$actual" ]]; then
    pass "$msg"
  else
    fail "$msg (no debía ser $unexpected)"
  fi
}

assert_contains() {
  local haystack="$1" needle="$2" msg="$3"
  if [[ "$haystack" == *"$needle"* ]]; then
    pass "$msg"
  else
    fail "$msg (no contiene '$needle')"
  fi
}

assert_file() {
  local path="$1" msg="$2"
  if [[ -f "$path" ]]; then
    pass "$msg"
  else
    fail "$msg (falta archivo $path)"
  fi
}

assert_no_file() {
  local path="$1" msg="$2"
  if [[ ! -e "$path" ]]; then
    pass "$msg"
  else
    fail "$msg (no debería existir $path)"
  fi
}

command -v chezmoi >/dev/null || { echo "falta chezmoi" >&2; exit 1; }
command -v unzip >/dev/null || { echo "falta unzip" >&2; exit 1; }
command -v python3 >/dev/null || { echo "falta python3" >&2; exit 1; }

TMP_ROOT="$(mktemp -d)"
trap 'rm -rf "$TMP_ROOT"' EXIT

SCRIPT_RENDERED="$TMP_ROOT/install-meslo-glow.sh"
chezmoi execute-template -S "$REPO_ROOT" < "$REPO_ROOT/run_onchange_after_install-meslo-glow.sh.tmpl" > "$SCRIPT_RENDERED"
chmod +x "$SCRIPT_RENDERED"

if command -v shellcheck >/dev/null 2>&1; then
  if shellcheck "$SCRIPT_RENDERED"; then
    pass "script renderizado pasa shellcheck"
  else
    fail "script renderizado pasa shellcheck"
  fi
fi

# Perfiles: activo en clavis, omarchy y nyxuri; excluido en clavis-upstream.
for profile in clavis omarchy nyxuri; do
  managed_scripts="$(CHEZMOI_PROFILE="$profile" chezmoi managed -S "$REPO_ROOT" --include=scripts)"
  if grep -Fxq 'install-meslo-glow.sh' <<< "$managed_scripts"; then
    pass "profile=$profile incluye install-meslo-glow.sh"
  else
    fail "profile=$profile debe incluir install-meslo-glow.sh"
  fi
done

upstream_scripts="$(CHEZMOI_PROFILE=clavis-upstream chezmoi managed -S "$REPO_ROOT" --include=scripts)"
if grep -Fxq 'install-meslo-glow.sh' <<< "$upstream_scripts"; then
  fail "profile=clavis-upstream debe excluir install-meslo-glow.sh"
else
  pass "profile=clavis-upstream excluye install-meslo-glow.sh"
fi

# Construye zips reales de prueba con python3
ZIP_V1="$TMP_ROOT/v1.zip"
ZIP_V2="$TMP_ROOT/v2.zip"
ZIP_EMPTY="$TMP_ROOT/empty.zip"

python3 - "$ZIP_V1" "$ZIP_V2" "$ZIP_EMPTY" << 'PY'
import sys, zipfile

z1, z2, ze = sys.argv[1:4]
with zipfile.ZipFile(z1, "w") as z:
    z.writestr("MesloGlow/MesloGlow-Regular.ttf", b"fake-ttf-v1-regular")
    z.writestr("MesloGlow/MesloGlow-Bold.ttf", b"fake-ttf-v1-bold")
    z.writestr("MesloGlow/LICENSE", "Apache 2.0\n")
    z.writestr("MesloGlow/NOTICE", "Meslo Glow\n")

with zipfile.ZipFile(z2, "w") as z:
    z.writestr("MesloGlow/MesloGlow-Regular.ttf", b"fake-ttf-v2-regular")
    z.writestr("MesloGlow/MesloGlow-Italic.ttf", b"fake-ttf-v2-italic")
    z.writestr("MesloGlow/LICENSE", "Apache 2.0\n")

with zipfile.ZipFile(ze, "w") as z:
    z.writestr("MesloGlow/README.txt", "no fonts here\n")
PY

# Binarios falsos (curl y fc-cache)
FAKE_BIN="$TMP_ROOT/bin"
mkdir -p "$FAKE_BIN"
CURL_LOG="$TMP_ROOT/curl.log"
FCCACHE_LOG="$TMP_ROOT/fccache.log"

cat > "$FAKE_BIN/curl" << 'EOF'
#!/usr/bin/env bash
set -euo pipefail
printf '%s\n' "$*" >> "${CURL_LOG:?}"
is_head=0
out_file=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    -I|--head) is_head=1; shift ;;
    -*I*) is_head=1; shift ;;
    -o) out_file="$2"; shift 2 ;;
    *) shift ;;
  esac
done

if [[ "$is_head" -eq 1 ]]; then
  if [[ "${MOCK_HEAD_FAIL:-0}" == 1 ]]; then
    exit 6
  fi
  printf 'HTTP/2 302 \r\n'
  printf 'location: %s\r\n' "${MOCK_LOCATION:?}"
  printf '\r\n'
  exit 0
fi

if [[ "${MOCK_DL_FAIL:-0}" == 1 ]]; then
  exit 22
fi
cp "${MOCK_ZIP:?}" "$out_file"
EOF
chmod +x "$FAKE_BIN/curl"

cat > "$FAKE_BIN/fc-cache" << 'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "${FCCACHE_LOG:?}"
EOF
chmod +x "$FAKE_BIN/fc-cache"

run_case() {
  local extra_env=("$@")
  set +e
  OUT="$(env -u RF_APPLY_FULL -u MESLO_GLOW_FORCE -u MOCK_HEAD_FAIL -u MOCK_DL_FAIL \
    CURL_LOG="$CURL_LOG" FCCACHE_LOG="$FCCACHE_LOG" \
    PATH="$FAKE_BIN:$PATH" \
    "${extra_env[@]}" \
    bash "$SCRIPT_RENDERED" 2>&1)"
  RC=$?
  set -e
}

FONT_DIR="$TMP_ROOT/home/.fonts/MesloGlow"

# Caso 1: instalación inicial
: > "$CURL_LOG"
: > "$FCCACHE_LOG"
run_case RF_APPLY_FULL=1 MESLO_GLOW_FONT_DIR="$FONT_DIR" \
  MOCK_LOCATION="https://github.com/alibi85/meslo-glow/releases/download/v0.2.0/MesloGlow.zip" \
  MOCK_ZIP="$ZIP_V1"
assert_eq "0" "$RC" "instalación inicial sale 0"
assert_file "$FONT_DIR/MesloGlow-Regular.ttf" "instala MesloGlow-Regular.ttf"
assert_file "$FONT_DIR/MesloGlow-Bold.ttf" "instala MesloGlow-Bold.ttf"
assert_file "$FONT_DIR/LICENSE" "instala LICENSE"
assert_file "$FONT_DIR/NOTICE" "instala NOTICE"
assert_eq "https://github.com/alibi85/meslo-glow/releases/download/v0.2.0/MesloGlow.zip" \
  "$(cat "$FONT_DIR/.release-id")" "guarda .release-id con la versión resuelta"
assert_contains "$(cat "$FCCACHE_LOG")" "-f $FONT_DIR" "actualiza fc-cache en instalación inicial"

# Caso 2: segunda corrida con mismo release (idempotente, no re-descarga)
: > "$CURL_LOG"
: > "$FCCACHE_LOG"
run_case RF_APPLY_FULL=1 MESLO_GLOW_FONT_DIR="$FONT_DIR" \
  MOCK_LOCATION="https://github.com/alibi85/meslo-glow/releases/download/v0.2.0/MesloGlow.zip" \
  MOCK_ZIP="$ZIP_V1"
assert_eq "0" "$RC" "segunda corrida con mismo release sale 0"
assert_contains "$OUT" "ya está actualizada" "reporta que ya está actualizada"
assert_eq "1" "$(wc -l < "$CURL_LOG")" "solo hace una llamada HEAD a curl (sin descargar zip)"
assert_eq "" "$(cat "$FCCACHE_LOG")" "no ejecuta fc-cache innecesariamente"

# Caso 3: fallo de red cuando ya está instalada (conserva versión actual incluso con RF_APPLY_FULL=1)
: > "$CURL_LOG"
: > "$FCCACHE_LOG"
run_case RF_APPLY_FULL=1 MESLO_GLOW_FONT_DIR="$FONT_DIR" \
  MOCK_HEAD_FAIL=1 MOCK_ZIP="$ZIP_V1"
assert_eq "0" "$RC" "sin red y ya instalada sale 0 incluso con RF_APPLY_FULL=1"
assert_contains "$OUT" "se conserva la instalada" "avisa que conserva la instalación actual"
assert_file "$FONT_DIR/MesloGlow-Regular.ttf" "mantiene los archivos instalados"

# Caso 4: nuevo release (v0.3.0) actualiza atómicamente y limpia archivos removidos
: > "$CURL_LOG"
: > "$FCCACHE_LOG"
run_case RF_APPLY_FULL=1 MESLO_GLOW_FONT_DIR="$FONT_DIR" \
  MOCK_LOCATION="https://github.com/alibi85/meslo-glow/releases/download/v0.3.0/MesloGlow.zip" \
  MOCK_ZIP="$ZIP_V2"
assert_eq "0" "$RC" "actualización a v0.3.0 sale 0"
assert_file "$FONT_DIR/MesloGlow-Italic.ttf" "instala la nueva fuente de v0.3.0"
assert_no_file "$FONT_DIR/MesloGlow-Bold.ttf" "elimina fuentes que ya no están en v0.3.0"
assert_eq "https://github.com/alibi85/meslo-glow/releases/download/v0.3.0/MesloGlow.zip" \
  "$(cat "$FONT_DIR/.release-id")" "actualiza .release-id a v0.3.0"
assert_contains "$(cat "$FCCACHE_LOG")" "-f $FONT_DIR" "actualiza fc-cache tras actualizar"

# Caso 5: fallo de descarga sin instalación previa
FRESH_DIR="$TMP_ROOT/fresh/.fonts/MesloGlow"
run_case RF_APPLY_FULL=1 MESLO_GLOW_FONT_DIR="$FRESH_DIR" \
  MOCK_HEAD_FAIL=1 MOCK_DL_FAIL=1
assert_ne "0" "$RC" "sin instalar y sin red: RF_APPLY_FULL=1 falla"
assert_contains "$OUT" "código 22" "preserva código de error de curl"

run_case MESLO_GLOW_FONT_DIR="$FRESH_DIR" \
  MOCK_HEAD_FAIL=1 MOCK_DL_FAIL=1
assert_eq "0" "$RC" "sin instalar y sin red: chezmoi directo avisa y sale 0"
assert_contains "$OUT" "Aviso" "chezmoi directo imprime aviso"

# Caso 6: zip sin fuentes falla limpio
run_case RF_APPLY_FULL=1 MESLO_GLOW_FONT_DIR="$FRESH_DIR" \
  MOCK_LOCATION="https://github.com/alibi85/meslo-glow/releases/download/v0.9.9/MesloGlow.zip" \
  MOCK_ZIP="$ZIP_EMPTY"
assert_ne "0" "$RC" "zip sin fuentes falla con RF_APPLY_FULL=1"
assert_no_file "$FRESH_DIR" "no deja directorio destino roto tras zip vacío"

printf '  %d passed, %d failed\n' "$PASS_COUNT" "$FAIL_COUNT"
[[ "$FAIL_COUNT" -eq 0 ]]
