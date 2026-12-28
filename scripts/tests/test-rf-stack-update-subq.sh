#!/usr/bin/env bash
# shellcheck disable=SC1090,SC1091,SC2016
# ==============================================================================
# test-rf-stack-update-subq.sh — helpers de haku-subq-setup y npm en
# rf-stack-update (stubs en mktemp; no toca $HOME, /z ni keys).
# ==============================================================================
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
STACK="$REPO_ROOT/dot_local/bin/executable_rf-stack-update"
SERVICE="$REPO_ROOT/dot_config/systemd/user/rf-stack-update.service"
AGENTS_DOC="$REPO_ROOT/AGENTS.md"

PASS_COUNT=0
FAIL_COUNT=0
pass() { PASS_COUNT=$((PASS_COUNT + 1)); printf '  [PASS] %s\n' "$1"; }
fail() { FAIL_COUNT=$((FAIL_COUNT + 1)); printf '  [FAIL] %s\n' "$1" >&2; }
check() { local d="$1"; shift; if "$@"; then pass "$d"; else fail "$d"; fi; }

check "rf-stack-update existe y es ejecutable" [ -x "$STACK" ]
check "rf-stack-update pasa bash -n" bash -n "$STACK"
if command -v shellcheck >/dev/null 2>&1; then
  check "rf-stack-update pasa shellcheck" shellcheck "$STACK"
fi
check "rf-stack-update sin rutas /home/<user>" \
  [ -z "$(grep -F '/home/' "$STACK" 2>/dev/null || true)" ]
check "cabecera documenta pine, mira, takt, imbue-studio e infinitary" \
  grep -Fq 'pine, mira, takt, imbue-studio, infinitary   haku-subq-setup/bin/update-*.sh' "$STACK"
check "--help cubre atomic y haku-keys" \
  grep -Fq "sed -n '2,16p'" "$STACK"
check "no instala grok-cli por pacman" \
  [ -z "$(grep -E 'upgrade_pkg grok-cli|ensure_pkg grok-cli' "$STACK" || true)" ]
PACKAGES_JSON="$REPO_ROOT/.chezmoidata/packages.json"
check "no declara monocode-git" \
  [ -z "$(grep -F 'monocode-git' "$STACK" "$PACKAGES_JSON" "$AGENTS_DOC" || true)" ]
check "ensure_pkg monocode-bin dentro del bloque pacman" \
  awk '
    /if refresh_pacman; then/ { in_block = 1 }
    in_block && /ensure_pkg monocode-bin/ { found = 1 }
    in_block && /^  fi$/ { exit }
    END { exit found ? 0 : 1 }
  ' "$STACK"
check "monocode-bin en packages.aur" \
  test "$(jq -r '.packages.aur | index("monocode-bin")' "$PACKAGES_JSON")" != null
check "monocode-bin no está en packages.personal" \
  test "$(jq -r '.packages.personal | index("monocode-bin")' "$PACKAGES_JSON")" = null
check "actualiza grok unificado con grok update" grep -Fq 'grok update' "$STACK"
check "no toca haku-keys" grep -Fq 'No toca ~/.config/haku-keys/' "$STACK"
check "upgrade_subq_script pine fuera de pacman" \
  awk '
    /upgrade_subq_script pine / { found = 1 }
    /if refresh_pacman; then/ { in_pacman = 1 }
    in_pacman && /upgrade_subq_script/ { found = 0 }
    END { exit found ? 0 : 1 }
  ' "$STACK"
check "t3code-bin dentro del bloque pacman" \
  awk '
    /if refresh_pacman; then/ { in_block = 1 }
    in_block && /upgrade_pkg t3code-bin/ { found = 1 }
    in_block && /^  fi$/ { exit }
    END { exit found ? 0 : 1 }
  ' "$STACK"
check "hermes-agent-bin dentro del bloque pacman" grep -Fq 'upgrade_pkg hermes-agent-bin' "$STACK"
check "dsh-desktop-linux no usa upgrade_pkg" \
  [ -z "$(grep -F 'upgrade_pkg dsh-desktop-linux' "$STACK" || true)" ]
check "upgrade_dsh_desktop fuera del bloque pacman" \
  awk '
    /upgrade_dsh_desktop/ { found = 1 }
    /if refresh_pacman; then/ { in_pacman = 1 }
    in_pacman && /upgrade_dsh_desktop/ { found = 0 }
    END { exit found ? 0 : 1 }
  ' "$STACK"
check "upgrade_npm_global dsh" grep -Fq 'upgrade_npm_global "@deepseek-ai/dsh" dsh' "$STACK"
check "dsh declara --allow-scripts de npm 12+" \
  grep -Fq -- '--allow-scripts=@deepseek-ai/dsh-subprocess-local,koffi,node-pty,protobufjs' "$STACK"
check "atomic se omite sin keys" grep -Fq 'sin updater sin keys; usar make atomic' "$STACK"
check "servicio conserva /usr/bin en PATH" \
  grep -Eq '^Environment=PATH=.*:/usr/bin:/bin$' "$SERVICE"
check "AGENTS.md documenta el stack haku-subq-setup" \
  grep -Fq '`pine`, `mira`, `takt`, `imbue-studio`, `infinitary`' "$AGENTS_DOC"

source "$STACK"

TMPDIR_TEST="$(mktemp -d)"
trap 'rm -rf "$TMPDIR_TEST"' EXIT

SETUP="$TMPDIR_TEST/haku-subq-setup"
mkdir -p "$SETUP/bin"
export RF_SUBQ_SETUP_DIR="$SETUP"

PINE_DIR="$TMPDIR_TEST/appimages/pine"
MIRA_DIR="$TMPDIR_TEST/appimages/mira"
mkdir -p "$PINE_DIR" "$MIRA_DIR"
export RF_PINE_APPIMAGE_LINK="$PINE_DIR/Pine.AppImage"
export RF_MIRA_APPIMAGE_LINK="$MIRA_DIR/Mira.AppImage"

MOCK_BIN="$TMPDIR_TEST/bin"
mkdir -p "$MOCK_BIN"
export PATH="$MOCK_BIN:$PATH"

point_appimage() {
  local dir=$1 name=$2 ver=$3
  ln -sfn "${name}-${ver}-x86_64.AppImage" "$dir/${name}.AppImage"
}

write_updater() {
  local script=$1
  cat >"$SETUP/bin/$script"
  chmod +x "$SETUP/bin/$script"
}

rm_updater() {
  rm -f "$SETUP/bin/$1"
}

run_subq_to() {
  local dest=$1
  shift
  updated=()
  failed=()
  upgrade_subq_script "$@" >"$dest" 2>&1
}

# --- pine / mira (AppImage) --------------------------------------------------
for spec in "pine:update-pine.sh:pine_ver:Pine:$PINE_DIR" "mira:update-mira.sh:mira_ver:Mira:$MIRA_DIR"; do
  IFS=: read -r label script vfn app dir <<< "$spec"
  rm_updater "$script"
  point_appimage "$dir" "$app" "0.96.0"
  run_subq_to "$TMPDIR_TEST/out-skip-$label" "$label" "$script" "$vfn"
  check "$label skip: script ausente" grep -q "$script no encontrado" "$TMPDIR_TEST/out-skip-$label"
  check "$label skip: sin failed" [ "${#failed[@]}" -eq 0 ]
  check "$label skip: sin updated" [ "${#updated[@]}" -eq 0 ]

  if [[ "$label" == pine ]]; then
    write_updater "$script" <<'STUB'
#!/usr/bin/env bash
set -euo pipefail
ln -sfn "Pine-0.98.0-x86_64.AppImage" "$RF_PINE_APPIMAGE_LINK"
STUB
  else
    write_updater "$script" <<'STUB'
#!/usr/bin/env bash
set -euo pipefail
ln -sfn "Mira-0.98.0-x86_64.AppImage" "$RF_MIRA_APPIMAGE_LINK"
STUB
  fi
  point_appimage "$dir" "$app" "0.96.0"
  run_subq_to "$TMPDIR_TEST/out-up-$label" "$label" "$script" "$vfn"
  check "$label update: enlace 0.98.0" \
    [ "$(readlink "$dir/${app}.AppImage")" = "${app}-0.98.0-x86_64.AppImage" ]
  check "$label update: note_update 0.96.0 → 0.98.0" \
    grep -qE "${label}[[:space:]]+0\\.96\\.0 → 0\\.98\\.0" "$TMPDIR_TEST/out-up-$label"
  check "$label update: anota updated" [ "${#updated[@]}" -eq 1 ]
  check "$label update: sin failed" [ "${#failed[@]}" -eq 0 ]

  write_updater "$script" <<'STUB'
#!/usr/bin/env bash
exit 0
STUB
  point_appimage "$dir" "$app" "0.98.0"
  run_subq_to "$TMPDIR_TEST/out-same-$label" "$label" "$script" "$vfn"
  check "$label same: note_same 0.98.0" \
    grep -qE "${label}[[:space:]]+0\\.98\\.0$" "$TMPDIR_TEST/out-same-$label"
  check "$label same: sin updated" [ "${#updated[@]}" -eq 0 ]

  write_updater "$script" <<'STUB'
#!/usr/bin/env bash
exit 2
STUB
  point_appimage "$dir" "$app" "0.98.0"
  run_subq_to "$TMPDIR_TEST/out-fail-$label" "$label" "$script" "$vfn"
  check "$label fail: note_fail" \
    grep -qE "${label}[[:space:]]+FALLÓ: ${script} salió distinto de 0" "$TMPDIR_TEST/out-fail-$label"
  check "$label fail: failed=$label" [ "${failed[*]:-}" = "$label" ]
  check "$label fail: enlace intacto" \
    [ "$(readlink "$dir/${app}.AppImage")" = "${app}-0.98.0-x86_64.AppImage" ]
done

# --- takt (takt --version) ---------------------------------------------------
printf '%s\n' '#!/usr/bin/env bash
echo "takt ${TAKT_VER:-}"
' >"$MOCK_BIN/takt"
chmod +x "$MOCK_BIN/takt"

rm_updater update-takt.sh
export TAKT_VER=1.2.0
run_subq_to "$TMPDIR_TEST/out-skip-takt" takt update-takt.sh takt_ver
check "takt skip: script ausente" grep -q 'update-takt.sh no encontrado' "$TMPDIR_TEST/out-skip-takt"

write_updater update-takt.sh <<'STUB'
#!/usr/bin/env bash
printf 'TAKT_VER=1.4.0\n' > "$TAKT_VER_FILE"
STUB
export TAKT_VER_FILE="$TMPDIR_TEST/takt.ver"
printf 'TAKT_VER=1.2.0\n' > "$TAKT_VER_FILE"
# takt lee TAKT_VER del entorno; el updater escribe un archivo que el stub recarga.
cat >"$MOCK_BIN/takt" <<'STUB'
#!/usr/bin/env bash
# shellcheck disable=SC1090
if [[ -n "${TAKT_VER_FILE:-}" && -f "$TAKT_VER_FILE" ]]; then
  # shellcheck disable=SC1090
  source "$TAKT_VER_FILE"
fi
echo "takt ${TAKT_VER:-0}"
STUB
chmod +x "$MOCK_BIN/takt"
printf 'TAKT_VER=1.2.0\n' > "$TAKT_VER_FILE"
run_subq_to "$TMPDIR_TEST/out-up-takt" takt update-takt.sh takt_ver
check "takt update: 1.2.0 → 1.4.0" \
  grep -qE 'takt[[:space:]]+1\.2\.0 → 1\.4\.0' "$TMPDIR_TEST/out-up-takt"

write_updater update-takt.sh <<'STUB'
#!/usr/bin/env bash
exit 0
STUB
printf 'TAKT_VER=1.4.0\n' > "$TAKT_VER_FILE"
run_subq_to "$TMPDIR_TEST/out-same-takt" takt update-takt.sh takt_ver
check "takt same: 1.4.0" grep -qE 'takt[[:space:]]+1\.4\.0$' "$TMPDIR_TEST/out-same-takt"

write_updater update-takt.sh <<'STUB'
#!/usr/bin/env bash
exit 3
STUB
run_subq_to "$TMPDIR_TEST/out-fail-takt" takt update-takt.sh takt_ver
check "takt fail: note_fail" grep -q 'FALLÓ: update-takt.sh salió distinto de 0' "$TMPDIR_TEST/out-fail-takt"

# takt sin versión: el script informa "actualizado"
rm -f "$MOCK_BIN/takt"
write_updater update-takt.sh <<'STUB'
#!/usr/bin/env bash
echo "takt actualizado"
STUB
run_subq_to "$TMPDIR_TEST/out-takt-empty" takt update-takt.sh takt_ver
check "takt sin versión: note_update actualizado" \
  grep -qE 'takt[[:space:]]+ausente → actualizado' "$TMPDIR_TEST/out-takt-empty"

# --- imbue-studio (AppImage) -------------------------------------------------
IMBUE_DIR="$TMPDIR_TEST/appimages/imbue-studio"
mkdir -p "$IMBUE_DIR"
export RF_IMBUE_STUDIO_APPIMAGE_LINK="$IMBUE_DIR/ImbueStudio.AppImage"

point_imbue() {
  ln -sfn "ImbueStudio-$1-x86_64.AppImage" "$RF_IMBUE_STUDIO_APPIMAGE_LINK"
}

rm_updater update-imbue-studio.sh
point_imbue "0.11.0-oldbuildid"
run_subq_to "$TMPDIR_TEST/out-skip-imbue" imbue-studio update-imbue-studio.sh imbue_studio_ver
check "imbue-studio skip: script ausente" grep -q 'update-imbue-studio.sh no encontrado' "$TMPDIR_TEST/out-skip-imbue"
check "imbue-studio skip: sin failed" [ "${#failed[@]}" -eq 0 ]

write_updater update-imbue-studio.sh <<'STUB'
#!/usr/bin/env bash
set -euo pipefail
ln -sfn "ImbueStudio-0.12.0-261216ozwk59xqz-x86_64.AppImage" "$RF_IMBUE_STUDIO_APPIMAGE_LINK"
STUB
point_imbue "0.11.0-oldbuildid"
run_subq_to "$TMPDIR_TEST/out-up-imbue" imbue-studio update-imbue-studio.sh imbue_studio_ver
check "imbue-studio update: enlace 0.12.0-261216ozwk59xqz" \
  [ "$(readlink "$RF_IMBUE_STUDIO_APPIMAGE_LINK")" = "ImbueStudio-0.12.0-261216ozwk59xqz-x86_64.AppImage" ]
check "imbue-studio update: note_update" \
  grep -qE 'imbue-studio[[:space:]]+0\.11\.0-oldbuildid → 0\.12\.0-261216ozwk59xqz' "$TMPDIR_TEST/out-up-imbue"
check "imbue-studio update: anota updated" [ "${#updated[@]}" -eq 1 ]

write_updater update-imbue-studio.sh <<'STUB'
#!/usr/bin/env bash
exit 0
STUB
point_imbue "0.12.0-261216ozwk59xqz"
run_subq_to "$TMPDIR_TEST/out-same-imbue" imbue-studio update-imbue-studio.sh imbue_studio_ver
check "imbue-studio same: note_same" \
  grep -qE 'imbue-studio[[:space:]]+0\.12\.0-261216ozwk59xqz$' "$TMPDIR_TEST/out-same-imbue"
check "imbue-studio same: sin updated" [ "${#updated[@]}" -eq 0 ]

write_updater update-imbue-studio.sh <<'STUB'
#!/usr/bin/env bash
exit 2
STUB
run_subq_to "$TMPDIR_TEST/out-fail-imbue" imbue-studio update-imbue-studio.sh imbue_studio_ver
check "imbue-studio fail: note_fail" \
  grep -q 'FALLÓ: update-imbue-studio.sh salió distinto de 0' "$TMPDIR_TEST/out-fail-imbue"

# --- infinitary (pacman -Q) --------------------------------------------------
cat >"$MOCK_BIN/pacman" <<'STUB'
#!/usr/bin/env bash
if [[ "${1:-}" == -Q ]]; then
  pkg="${2:-}"
  file="${PACMAN_VER_DIR:-/nonexistent}/$pkg"
  if [[ -f "$file" ]]; then
    printf '%s %s\n' "$pkg" "$(cat "$file")"
    exit 0
  fi
  exit 1
fi
echo "pacman mock: $*" >&2
exit 99
STUB
chmod +x "$MOCK_BIN/pacman"
export PACMAN_VER_DIR="$TMPDIR_TEST/pacman-q"
mkdir -p "$PACMAN_VER_DIR"

rm_updater update-infinitary.sh
printf '0.1.0-1\n' > "$PACMAN_VER_DIR/infinitary-bin"
run_subq_to "$TMPDIR_TEST/out-skip-inf" infinitary update-infinitary.sh infinitary_ver
check "infinitary skip: script ausente" grep -q 'update-infinitary.sh no encontrado' "$TMPDIR_TEST/out-skip-inf"

write_updater update-infinitary.sh <<'STUB'
#!/usr/bin/env bash
printf '0.2.0-1\n' > "$PACMAN_VER_DIR/infinitary-bin"
STUB
printf '0.1.0-1\n' > "$PACMAN_VER_DIR/infinitary-bin"
run_subq_to "$TMPDIR_TEST/out-up-inf" infinitary update-infinitary.sh infinitary_ver
check "infinitary update: 0.1.0-1 → 0.2.0-1" \
  grep -qE 'infinitary[[:space:]]+0\.1\.0-1 → 0\.2\.0-1' "$TMPDIR_TEST/out-up-inf"

write_updater update-infinitary.sh <<'STUB'
#!/usr/bin/env bash
exit 0
STUB
run_subq_to "$TMPDIR_TEST/out-same-inf" infinitary update-infinitary.sh infinitary_ver
check "infinitary same: 0.2.0-1" \
  grep -qE 'infinitary[[:space:]]+0\.2\.0-1$' "$TMPDIR_TEST/out-same-inf"

write_updater update-infinitary.sh <<'STUB'
#!/usr/bin/env bash
exit 4
STUB
run_subq_to "$TMPDIR_TEST/out-fail-inf" infinitary update-infinitary.sh infinitary_ver
check "infinitary fail: note_fail" \
  grep -q 'FALLÓ: update-infinitary.sh salió distinto de 0' "$TMPDIR_TEST/out-fail-inf"

# --- upgrade_npm_global ------------------------------------------------------
NPM_PREFIX="$TMPDIR_TEST/npm-global"
export NPM_GLOBAL_PREFIX="$NPM_PREFIX"
PKG_JSON="$NPM_PREFIX/lib/node_modules/@deepseek-ai/dsh/package.json"

write_pkg() {
  mkdir -p "$(dirname "$PKG_JSON")"
  printf '{ "name": "@deepseek-ai/dsh", "version": "%s" }\n' "$1" > "$PKG_JSON"
}

DSH_ALLOW_SCRIPTS='--allow-scripts=@deepseek-ai/dsh-subprocess-local,koffi,node-pty,protobufjs'

run_npm_to() {
  local dest=$1
  shift
  updated=()
  failed=()
  upgrade_npm_global "@deepseek-ai/dsh" dsh "$@" >"$dest" 2>&1
}

rm -rf "$NPM_PREFIX"
run_npm_to "$TMPDIR_TEST/out-npm-skip"
check "dsh skip: no instalado" grep -qE 'dsh[[:space:]]+no instalado' "$TMPDIR_TEST/out-npm-skip"
check "dsh skip: sin updated" [ "${#updated[@]}" -eq 0 ]

cat >"$MOCK_BIN/npm" <<'STUB'
#!/usr/bin/env bash
if [[ "${1:-}" == install && "${2:-}" == -g ]]; then
  prefix=""
  pkg=""
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --prefix) prefix="$2"; shift 2 ;;
      @deepseek-ai/dsh@latest)
        mkdir -p "$prefix/lib/node_modules/@deepseek-ai/dsh"
        printf '{ "name": "@deepseek-ai/dsh", "version": "2.0.0" }\n' \
          > "$prefix/lib/node_modules/@deepseek-ai/dsh/package.json"
        exit 0
        ;;
      *) shift ;;
    esac
  done
  exit 1
fi
exit 1
STUB
chmod +x "$MOCK_BIN/npm"
write_pkg "1.0.0"
run_npm_to "$TMPDIR_TEST/out-npm-up"
check "dsh update: 1.0.0 → 2.0.0" \
  grep -qE 'dsh[[:space:]]+1\.0\.0 → 2\.0\.0' "$TMPDIR_TEST/out-npm-up"
check "dsh update: anota updated" [ "${#updated[@]}" -eq 1 ]

cat >"$MOCK_BIN/npm" <<'STUB'
#!/usr/bin/env bash
exit 0
STUB
chmod +x "$MOCK_BIN/npm"
write_pkg "2.0.0"
run_npm_to "$TMPDIR_TEST/out-npm-same"
check "dsh same: 2.0.0" grep -qE 'dsh[[:space:]]+2\.0\.0$' "$TMPDIR_TEST/out-npm-same"
check "dsh same: sin updated" [ "${#updated[@]}" -eq 0 ]

cat >"$MOCK_BIN/npm" <<'STUB'
#!/usr/bin/env bash
exit 5
STUB
chmod +x "$MOCK_BIN/npm"
write_pkg "2.0.0"
run_npm_to "$TMPDIR_TEST/out-npm-fail"
check "dsh fail: note_fail" grep -q 'FALLÓ: npm install -g salió distinto de 0' "$TMPDIR_TEST/out-npm-fail"
check "dsh fail: failed=dsh" [ "${failed[*]:-}" = dsh ]

cat >"$MOCK_BIN/npm" <<'STUB'
#!/usr/bin/env bash
if [[ "${1:-}" == --version ]]; then
  printf '%s\n' "${NPM_MOCK_VERSION:-0.0.0}"
  exit 0
fi
if [[ -n "${NPM_ARGV_FILE:-}" ]]; then
  printf '%s\n' "$*" > "$NPM_ARGV_FILE"
fi
if [[ "${1:-}" == install && "${2:-}" == -g ]]; then
  prefix=""
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --prefix) prefix="$2"; shift 2 ;;
      @deepseek-ai/dsh@latest)
        mkdir -p "$prefix/lib/node_modules/@deepseek-ai/dsh"
        printf '{ "name": "@deepseek-ai/dsh", "version": "2.0.0" }\n' \
          > "$prefix/lib/node_modules/@deepseek-ai/dsh/package.json"
        exit 0
        ;;
      *) shift ;;
    esac
  done
  exit 1
fi
exit 1
STUB
chmod +x "$MOCK_BIN/npm"

export NPM_MOCK_VERSION=12.6.1
export NPM_ARGV_FILE="$TMPDIR_TEST/npm-argv-12"
write_pkg "1.0.0"
run_npm_to "$TMPDIR_TEST/out-npm-allow-12" "$DSH_ALLOW_SCRIPTS"
check "dsh npm 12: pasa --allow-scripts" \
  grep -Fq -- "$DSH_ALLOW_SCRIPTS" "$NPM_ARGV_FILE"
check "dsh npm 12: update 1.0.0 → 2.0.0" \
  grep -qE 'dsh[[:space:]]+1\.0\.0 → 2\.0\.0' "$TMPDIR_TEST/out-npm-allow-12"

export NPM_MOCK_VERSION=11.5.2
export NPM_ARGV_FILE="$TMPDIR_TEST/npm-argv-11"
write_pkg "1.0.0"
run_npm_to "$TMPDIR_TEST/out-npm-allow-11" "$DSH_ALLOW_SCRIPTS"
if grep -Fq -- '--allow-scripts=' "$NPM_ARGV_FILE"; then
  fail "dsh npm 11: omite --allow-scripts"
else
  pass "dsh npm 11: omite --allow-scripts"
fi
check "dsh npm 11: instala @latest" \
  grep -Fq '@deepseek-ai/dsh@latest' "$NPM_ARGV_FILE"
check "dsh npm 11: update 1.0.0 → 2.0.0" \
  grep -qE 'dsh[[:space:]]+1\.0\.0 → 2\.0\.0' "$TMPDIR_TEST/out-npm-allow-11"

# --- atomic skip si está en PATH ---------------------------------------------
printf '%s\n' '#!/usr/bin/env bash
exit 0
' >"$MOCK_BIN/atomic"
chmod +x "$MOCK_BIN/atomic"
updated=()
failed=()
skip_atomic >"$TMPDIR_TEST/out-atomic" 2>&1
check "atomic: note_skip sin keys" \
  grep -q 'sin updater sin keys; usar make atomic' "$TMPDIR_TEST/out-atomic"
check "atomic: no corre update" [ "${#updated[@]}" -eq 0 ]

# --- upgrade_dsh_desktop (GitHub Releases, no repos ni AUR) ------------------
DSH_REL="$TMPDIR_TEST/dsh-release"
mkdir -p "$DSH_REL"
export RF_DSH_DESKTOP_ARCH=x86_64
export PACMAN_U_LOG="$TMPDIR_TEST/pacman-u.log"
: > "$PACMAN_U_LOG"
# shellcheck disable=SC2034
sudo_cmd=()

cat >"$MOCK_BIN/vercmp" <<'STUB'
#!/usr/bin/env bash
a=${1:-}
b=${2:-}
if [[ "$a" == "$b" ]]; then
  printf '0\n'
  exit 0
fi
newer="$(printf '%s\n%s\n' "$a" "$b" | sort -V | tail -n1)"
if [[ "$newer" == "$a" ]]; then
  printf '1\n'
else
  printf -- '-1\n'
fi
STUB
chmod +x "$MOCK_BIN/vercmp"

cat >"$MOCK_BIN/pacman" <<'STUB'
#!/usr/bin/env bash
if [[ "${1:-}" == -Q ]]; then
  pkg="${2:-}"
  file="${PACMAN_VER_DIR:-/nonexistent}/$pkg"
  if [[ -f "$file" ]]; then
    printf '%s %s\n' "$pkg" "$(cat "$file")"
    exit 0
  fi
  exit 1
fi
if [[ "${1:-}" == -U ]]; then
  printf '%s\n' "$*" >> "${PACMAN_U_LOG:-/dev/null}"
  pkgfile=""
  for arg in "$@"; do
    case "$arg" in
      *.pkg.tar.zst) pkgfile="$arg" ;;
    esac
  done
  base="$(basename "${pkgfile:-}")"
  ver="${base#dsh-desktop-linux-}"
  ver="${ver%-x86_64.pkg.tar.zst}"
  mkdir -p "${PACMAN_VER_DIR:-/nonexistent}"
  printf '%s\n' "$ver" > "${PACMAN_VER_DIR}/dsh-desktop-linux"
  exit 0
fi
echo "pacman mock: $*" >&2
exit 99
STUB
chmod +x "$MOCK_BIN/pacman"

write_dsh_release() {
  local ver=$1 sums_mode=${2:-ok}
  local pkg="dsh-desktop-linux-${ver}-x86_64.pkg.tar.zst"
  printf 'pkg-%s\n' "$ver" > "$DSH_REL/$pkg"
  local hash
  hash="$(sha256sum "$DSH_REL/$pkg" | awk '{print $1}')"
  if [[ "$sums_mode" == bad ]]; then
    hash="$(printf '0%.0s' {1..64})"
  fi
  printf '%s  %s\n' "$hash" "$pkg" > "$DSH_REL/SHA256SUMS"
  jq -n --arg pkg "$pkg" --arg pkgurl "file://$DSH_REL/$pkg" \
    --arg sumsurl "file://$DSH_REL/SHA256SUMS" \
    '{
      tag_name: "vtest",
      assets: [
        {name: $pkg, browser_download_url: $pkgurl},
        {name: "SHA256SUMS", browser_download_url: $sumsurl}
      ]
    }' > "$DSH_REL/release.json"
  export RF_DSH_DESKTOP_RELEASE_JSON="$DSH_REL/release.json"
}

run_dsh_to() {
  local dest=$1
  updated=()
  failed=()
  : > "$PACMAN_U_LOG"
  upgrade_dsh_desktop >"$dest" 2>&1
}

rm -f "$PACMAN_VER_DIR/dsh-desktop-linux"
run_dsh_to "$TMPDIR_TEST/out-dsh-skip"
check "dsh-desktop skip: no instalado" \
  grep -qE 'dsh-desktop-linux[[:space:]]+no instalado' "$TMPDIR_TEST/out-dsh-skip"
check "dsh-desktop skip: sin updated" [ "${#updated[@]}" -eq 0 ]
check "dsh-desktop skip: sin failed" [ "${#failed[@]}" -eq 0 ]
check "dsh-desktop skip: sin pacman -U" [ ! -s "$PACMAN_U_LOG" ]

write_dsh_release "0.3.0rc3-1"
printf '0.3.0rc3-1\n' > "$PACMAN_VER_DIR/dsh-desktop-linux"
run_dsh_to "$TMPDIR_TEST/out-dsh-same"
check "dsh-desktop same: 0.3.0rc3-1" \
  grep -qE 'dsh-desktop-linux[[:space:]]+0\.3\.0rc3-1$' "$TMPDIR_TEST/out-dsh-same"
check "dsh-desktop same: sin updated" [ "${#updated[@]}" -eq 0 ]
check "dsh-desktop same: sin failed" [ "${#failed[@]}" -eq 0 ]
check "dsh-desktop same: sin pacman -U" [ ! -s "$PACMAN_U_LOG" ]

write_dsh_release "0.3.0rc4-1"
printf '0.3.0rc3-1\n' > "$PACMAN_VER_DIR/dsh-desktop-linux"
run_dsh_to "$TMPDIR_TEST/out-dsh-up"
check "dsh-desktop update: 0.3.0rc3-1 → 0.3.0rc4-1" \
  grep -qE 'dsh-desktop-linux[[:space:]]+0\.3\.0rc3-1 → 0\.3\.0rc4-1' "$TMPDIR_TEST/out-dsh-up"
check "dsh-desktop update: anota updated" [ "${#updated[@]}" -eq 1 ]
check "dsh-desktop update: sin failed" [ "${#failed[@]}" -eq 0 ]
check "dsh-desktop update: pacman -U" \
  grep -q -- '-U --noconfirm' "$PACMAN_U_LOG"
check "dsh-desktop update: instala 0.3.0rc4-1" \
  [ "$(cat "$PACMAN_VER_DIR/dsh-desktop-linux")" = "0.3.0rc4-1" ]

write_dsh_release "0.3.0rc4-1" bad
printf '0.3.0rc3-1\n' > "$PACMAN_VER_DIR/dsh-desktop-linux"
run_dsh_to "$TMPDIR_TEST/out-dsh-fail"
check "dsh-desktop fail: SHA256SUMS inválido" \
  grep -qE 'dsh-desktop-linux[[:space:]]+FALLÓ:' "$TMPDIR_TEST/out-dsh-fail"
check "dsh-desktop fail: failed=dsh-desktop-linux" \
  [ "${failed[*]:-}" = dsh-desktop-linux ]
check "dsh-desktop fail: sin updated" [ "${#updated[@]}" -eq 0 ]
check "dsh-desktop fail: no ejecuta pacman -U" [ ! -s "$PACMAN_U_LOG" ]
check "dsh-desktop fail: versión instalada intacta" \
  [ "$(cat "$PACMAN_VER_DIR/dsh-desktop-linux")" = "0.3.0rc3-1" ]

# --- grok unificado ----------------------------------------------------------
GROK_HOME="$TMPDIR_TEST/grokhome"
mkdir -p "$GROK_HOME/.grok/bin" "$GROK_HOME/.local/bin"
GROK_VER_FILE="$TMPDIR_TEST/grok.ver"
printf '0.1.0\n' > "$GROK_VER_FILE"
cat > "$GROK_HOME/.grok/bin/agent-host" << EOF
#!/usr/bin/env bash
set -euo pipefail
if [[ "\${1:-}" == "--version" ]]; then
  echo "grok \$(cat "$GROK_VER_FILE")"
  exit 0
fi
if [[ "\${1:-}" == "update" ]]; then
  printf '0.2.0\n' > "$GROK_VER_FILE"
  exit 0
fi
exit 1
EOF
chmod +x "$GROK_HOME/.grok/bin/agent-host"
ln -sfn agent-host "$GROK_HOME/.grok/bin/grok"
ln -sfn "$GROK_HOME/.grok/bin/grok" "$GROK_HOME/.local/bin/grok"

run_grok_to() {
  local dest=$1
  updated=()
  failed=()
  HOME="$GROK_HOME" upgrade_grok_unified >"$dest" 2>&1
}

run_grok_to "$TMPDIR_TEST/out-grok-up"
check "grok update: 0.1.0 → 0.2.0" \
  grep -qE 'grok[[:space:]]+0\.1\.0 → 0\.2\.0' "$TMPDIR_TEST/out-grok-up"
check "grok update: anota updated" [ "${#updated[@]}" -eq 1 ]
check "grok update: sin failed" [ "${#failed[@]}" -eq 0 ]

run_grok_to "$TMPDIR_TEST/out-grok-same"
check "grok same: 0.2.0" grep -qE 'grok[[:space:]]+0\.2\.0$' "$TMPDIR_TEST/out-grok-same"
check "grok same: sin updated" [ "${#updated[@]}" -eq 0 ]

cat > "$GROK_HOME/.grok/bin/agent-host" << EOF
#!/usr/bin/env bash
if [[ "\${1:-}" == "--version" ]]; then
  echo "grok 0.2.0"
  exit 0
fi
exit 3
EOF
chmod +x "$GROK_HOME/.grok/bin/agent-host"
run_grok_to "$TMPDIR_TEST/out-grok-fail"
check "grok fail: note_fail" grep -q 'FALLÓ: grok update salió distinto de 0' "$TMPDIR_TEST/out-grok-fail"
check "grok fail: failed=grok" [ "${failed[*]:-}" = grok ]

rm -rf "$GROK_HOME/.grok" "$GROK_HOME/.local"
updated=()
failed=()
HOME="$GROK_HOME" upgrade_grok_unified >"$TMPDIR_TEST/out-grok-skip" 2>&1
check "grok skip: no instalado" grep -qE 'grok[[:space:]]+no instalado' "$TMPDIR_TEST/out-grok-skip"

# --- ensure_pkg: pacman repo vs AUR ------------------------------------------
# shellcheck disable=SC2034
sudo_cmd=()
export PACMAN_VER_DIR="$TMPDIR_TEST/pacman-q"
mkdir -p "$PACMAN_VER_DIR"
export YAY_LOG="$TMPDIR_TEST/yay.log"
export PACMAN_S_LOG="$TMPDIR_TEST/pacman-s.log"
: > "$YAY_LOG"
: > "$PACMAN_S_LOG"

cat >"$MOCK_BIN/pacman" <<'STUB'
#!/usr/bin/env bash
case "${1:-}" in
  -Q)
    pkg="${2:-}"
    file="${PACMAN_VER_DIR:-/nonexistent}/$pkg"
    if [[ -f "$file" ]]; then
      printf '%s %s\n' "$pkg" "$(cat "$file")"
      exit 0
    fi
    exit 1
    ;;
  -Si)
    pkg="${2:-}"
    if [[ -f "${PACMAN_SI_DIR:-/nonexistent}/$pkg" ]]; then
      printf 'Version         : %s\n' "$(cat "${PACMAN_SI_DIR}/$pkg")"
      exit 0
    fi
    exit 1
    ;;
  -S)
    printf '%s\n' "$*" >> "${PACMAN_S_LOG:-/dev/null}"
    pkg=""
    for arg in "$@"; do
      case "$arg" in
        -*) ;;
        *) pkg="$arg" ;;
      esac
    done
    mkdir -p "${PACMAN_VER_DIR:-/nonexistent}"
    printf '1.0-1\n' > "${PACMAN_VER_DIR}/$pkg"
    exit 0
    ;;
esac
echo "pacman mock: $*" >&2
exit 99
STUB
chmod +x "$MOCK_BIN/pacman"

cat >"$MOCK_BIN/yay" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "${YAY_LOG:-/dev/null}"
pkg=""
for arg in "$@"; do
  case "$arg" in
    -*) ;;
    *) pkg="$arg" ;;
  esac
done
mkdir -p "${PACMAN_VER_DIR:-/nonexistent}"
printf '0.16.0-1\n' > "${PACMAN_VER_DIR}/${pkg}"
exit 0
STUB
chmod +x "$MOCK_BIN/yay"

run_ensure_to() {
  local dest=$1 pkg=$2
  updated=()
  failed=()
  : > "$YAY_LOG"
  : > "$PACMAN_S_LOG"
  ensure_pkg "$pkg" >"$dest" 2>&1
}

export PACMAN_SI_DIR="$TMPDIR_TEST/pacman-si"
mkdir -p "$PACMAN_SI_DIR"
rm -f "$PACMAN_VER_DIR/cursor-bin" "$PACMAN_VER_DIR/monocode-bin"
printf '1.2.3-1\n' > "$PACMAN_SI_DIR/cursor-bin"

run_ensure_to "$TMPDIR_TEST/out-ensure-pacman" cursor-bin
check "ensure_pkg repo: instala con pacman -S" grep -q -- '-S --noconfirm --needed cursor-bin' "$PACMAN_S_LOG"
check "ensure_pkg repo: no llama a yay" [ ! -s "$YAY_LOG" ]
check "ensure_pkg repo: ausente → 1.0-1" \
  grep -qE 'cursor-bin[[:space:]]+ausente → 1\.0-1' "$TMPDIR_TEST/out-ensure-pacman"
check "ensure_pkg repo: anota updated" [ "${#updated[@]}" -eq 1 ]
check "ensure_pkg repo: sin failed" [ "${#failed[@]}" -eq 0 ]

run_ensure_to "$TMPDIR_TEST/out-ensure-aur" monocode-bin
check "ensure_pkg AUR: instala con yay -S" grep -q -- '-S --noconfirm --needed' "$YAY_LOG"
check "ensure_pkg AUR: pide monocode-bin" grep -q 'monocode-bin' "$YAY_LOG"
check "ensure_pkg AUR: no llama a pacman -S" [ ! -s "$PACMAN_S_LOG" ]
check "ensure_pkg AUR: ausente → 0.16.0-1" \
  grep -qE 'monocode-bin[[:space:]]+ausente → 0\.16\.0-1' "$TMPDIR_TEST/out-ensure-aur"
check "ensure_pkg AUR: anota updated" [ "${#updated[@]}" -eq 1 ]
check "ensure_pkg AUR: sin failed" [ "${#failed[@]}" -eq 0 ]

rm -f "$MOCK_BIN/yay"
NO_YAY_PATH=""
IFS=:
for dir in $PATH; do
  [[ -n "$dir" && -x "$dir/yay" ]] && continue
  NO_YAY_PATH="${NO_YAY_PATH:+$NO_YAY_PATH:}$dir"
done
unset IFS
PATH="$NO_YAY_PATH" run_ensure_to "$TMPDIR_TEST/out-ensure-no-yay" monocode-bin
check "ensure_pkg AUR sin yay: note_fail" \
  grep -q 'FALLÓ: no está en los repos y yay no está' "$TMPDIR_TEST/out-ensure-no-yay"
check "ensure_pkg AUR sin yay: failed=monocode-bin" \
  [ "${failed[*]:-}" = monocode-bin ]

printf '\n%d passed, %d failed\n' "$PASS_COUNT" "$FAIL_COUNT"
[[ "$FAIL_COUNT" -eq 0 ]]
