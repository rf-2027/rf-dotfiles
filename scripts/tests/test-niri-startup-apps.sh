#!/usr/bin/env bash
# Autostart de la app GUI de Pine y de X Bookmarks en el escritorio 2,
# para niri/niri-classic (perfil Clavis).
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
CONFIG="$REPO_ROOT/.personal/niri/config.kdl"
PACKAGES_JSON="$REPO_ROOT/.chezmoidata/packages.json"
TMPL="$REPO_ROOT/dot_config/niri/config.kdl.tmpl"
IGNORE="$REPO_ROOT/.chezmoiignore.tmpl"

PINE_SPAWN='spawn-at-startup "gtk-launch" "pine-desktop"'
BOOKMARKS_SPAWN='spawn-at-startup "gtk-launch" "X Bookmarks"'
PINE_MATCH='match at-startup=true app-id=r#"^pine-desktop$"#'
BOOKMARKS_MATCH='match at-startup=true app-id=r#"^chrome-robert-flo\.github\.io__x-bookmarks_-Default$"#'
OPEN_ON_2='open-on-workspace "2"'

PASS_COUNT=0
FAIL_COUNT=0
pass() { PASS_COUNT=$((PASS_COUNT + 1)); printf '  [PASS] %s\n' "$1"; }
fail() { FAIL_COUNT=$((FAIL_COUNT + 1)); printf '  [FAIL] %s\n' "$1" >&2; }
check() { local d="$1"; shift; if "$@" > /dev/null; then pass "$d"; else fail "$d"; fi; }
check_absent() {
  local d="$1" pat="$2" file="$3"
  if ! grep -qF -- "$pat" "$file"; then pass "$d"; else fail "$d"; fi
}
check_absent_regex() {
  local d="$1" pat="$2" file="$3"
  if ! grep -qE -- "$pat" "$file"; then pass "$d"; else fail "$d"; fi
}

for tool in chezmoi jq; do
  command -v "$tool" > /dev/null || { echo "falta $tool" >&2; exit 1; }
done

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

render_config() {
  chezmoi execute-template --source="$REPO_ROOT" \
    --override-data "{\"chezmoi\":{\"username\":\"$1\"}}" < "$TMPL"
}

check "existe .personal/niri/config.kdl" test -f "$CONFIG"
check "sin rutas /home/<user> hardcodeadas" [ -z "$(grep -F '/home/' "$CONFIG" || true)" ]
check "gtk3 declarado en packages.json official (gtk-launch)" \
  jq -e '.packages.official | index("gtk3") != null' "$PACKAGES_JSON"
check "spawn de Pine GUI con gtk-launch pine-desktop" grep -Fq "$PINE_SPAWN" "$CONFIG"
check "spawn de X Bookmarks con gtk-launch" grep -Fq "$BOOKMARKS_SPAWN" "$CONFIG"
check_absent "no usa el .desktop TUI pine.desktop" '"pine.desktop"' "$CONFIG"
check "declara workspace \"1\"" grep -qx 'workspace "1"' "$CONFIG"
check "declara workspace \"2\"" grep -qx 'workspace "2"' "$CONFIG"
check "workspace \"1\" va antes que workspace \"2\"" \
  awk '/^workspace "1"$/{a=NR} /^workspace "2"$/{b=NR} END{exit !(a && b && a < b)}' "$CONFIG"
check "regla de Pine con at-startup y app-id exacto" grep -Fq "$PINE_MATCH" "$CONFIG"
check "regla de X Bookmarks con at-startup y app-id exacto" grep -Fq "$BOOKMARKS_MATCH" "$CONFIG"
check "dos reglas con open-on-workspace \"2\"" [ "$(grep -cF "$OPEN_ON_2" "$CONFIG")" -eq 2 ]

for u in niri niri-classic niri-test; do
  render_config "$u" > "$WORK/config-$u.kdl"
  check "render $u: spawn de Pine" grep -Fq "$PINE_SPAWN" "$WORK/config-$u.kdl"
  check "render $u: spawn de X Bookmarks" grep -Fq "$BOOKMARKS_SPAWN" "$WORK/config-$u.kdl"
  check "render $u: regla de Pine" grep -Fq "$PINE_MATCH" "$WORK/config-$u.kdl"
  check "render $u: regla de X Bookmarks" grep -Fq "$BOOKMARKS_MATCH" "$WORK/config-$u.kdl"
  check_absent "render $u: sin placeholders" "{{" "$WORK/config-$u.kdl"
done

check "niri y niri-classic renderizan igual" diff -q "$WORK/config-niri.kdl" "$WORK/config-niri-classic.kdl"
check "niri y niri-test renderizan igual" diff -q "$WORK/config-niri.kdl" "$WORK/config-niri-test.kdl"

for u in niri-upstream niri-haku; do
  render_config "$u" > "$WORK/config-$u.kdl"
  check_absent_regex "render $u sin Pine ni X Bookmarks" "pine-desktop|X Bookmarks" "$WORK/config-$u.kdl"
done

for u in niri niri-classic niri-test; do
  chezmoi execute-template --source="$REPO_ROOT" \
    --override-data "{\"chezmoi\":{\"username\":\"$u\"}}" < "$IGNORE" > "$WORK/ignore-$u.txt"
  check_absent_regex "$u no ignora .config/niri" '^\.config/niri(/|$)' "$WORK/ignore-$u.txt"
done

if command -v niri > /dev/null; then
  NIRI_DIR="$WORK/niri"
  mkdir -p "$NIRI_DIR/clavis"
  for f in "$REPO_ROOT"/dot_config/niri/*.kdl; do
    [ -e "$f" ] || continue
    cp "$f" "$NIRI_DIR/"
  done
  for f in "$REPO_ROOT"/dot_config/niri/*.kdl.tmpl; do
    [ -e "$f" ] || continue
    base=$(basename "$f" .tmpl)
    chezmoi execute-template --source="$REPO_ROOT" \
      --override-data '{"chezmoi":{"username":"niri"}}' < "$f" > "$NIRI_DIR/$base"
  done
  cp "$REPO_ROOT"/dot_config/niri/clavis/*.kdl "$NIRI_DIR/clavis/"
  printf 'output "DP-2" {\n    mode "1920x1080@60.000"\n    scale 1.0\n}\n' > "$NIRI_DIR/clavis/outputs.kdl"
  validate_rc=0
  niri validate -c "$NIRI_DIR/config.kdl" > "$WORK/niri-validate.log" 2>&1 || validate_rc=$?
  check "niri validate del config renderizado (rc=$validate_rc)" [ "$validate_rc" -eq 0 ]
  check "niri validate reporta config is valid" grep -q 'config is valid' "$WORK/niri-validate.log"
fi

printf '\n%d passed, %d failed\n' "$PASS_COUNT" "$FAIL_COUNT"
[ "$FAIL_COUNT" -eq 0 ]
