#!/usr/bin/env bash
# npm -g no escribe en /usr. niri, niri-test y niri-haku reciben ~/.npmrc,
# el bin en fish y NPM_CONFIG_PREFIX en la sesión. niri-upstream no recibe
# el conf.d de fish (el resto de ~/.config/fish sigue ignorado en haku).
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
PASS_COUNT=0
FAIL_COUNT=0
pass() { PASS_COUNT=$((PASS_COUNT + 1)); printf '  [PASS] %s\n' "$1"; }
fail() { FAIL_COUNT=$((FAIL_COUNT + 1)); printf '  [FAIL] %s\n' "$1" >&2; }
check() { local d="$1"; shift; if "$@"; then pass "$d"; else fail "$d"; fi; }

command -v chezmoi >/dev/null || { echo "falta chezmoi" >&2; exit 1; }
command -v fish >/dev/null || { echo "falta fish" >&2; exit 1; }

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
: > "$WORK/chezmoi.toml"

managed() {
  local user="$1" dest="$2"
  chezmoi managed --source="$REPO_ROOT" \
    --config="$WORK/chezmoi.toml" \
    --persistent-state="$WORK/state.boltdb" \
    --override-data "{\"chezmoi\":{\"username\":\"$user\",\"homeDir\":\"$dest\"}}" \
    -p relative > "$dest"
}

has_line() { grep -Fxq "$2" "$1"; }
no_line() { ! grep -Fxq "$2" "$1"; }

for u in niri niri-test niri-haku niri-upstream; do
  managed "$u" "$WORK/managed-$u.txt"
done

for u in niri niri-test niri-haku; do
  check "$u gestiona .npmrc" has_line "$WORK/managed-$u.txt" ".npmrc"
  check "$u gestiona bashrc" has_line "$WORK/managed-$u.txt" ".bashrc"
  check "$u gestiona npm-prefix.fish" has_line "$WORK/managed-$u.txt" ".config/fish/conf.d/npm-prefix.fish"
  check "$u gestiona environment.d npm" has_line "$WORK/managed-$u.txt" ".config/environment.d/15-npm-prefix.conf"
done

check "niri-haku no recibe rf-common.fish" no_line "$WORK/managed-niri-haku.txt" ".config/fish/conf.d/rf-common.fish"
check "niri-upstream no recibe npm-prefix.fish" no_line "$WORK/managed-niri-upstream.txt" ".config/fish/conf.d/npm-prefix.fish"
check "niri y niri-test sí reciben rf-common.fish" has_line "$WORK/managed-niri.txt" ".config/fish/conf.d/rf-common.fish"

apply_user() {
  local user="$1" dest="$2"
  mkdir -p "$dest/.config/environment.d" "$dest/.config/fish/conf.d"
  chezmoi apply --source="$REPO_ROOT" --destination="$dest" \
    --config="$WORK/chezmoi.toml" \
    --persistent-state="$WORK/apply-$user.boltdb" \
    --override-data "{\"chezmoi\":{\"username\":\"$user\",\"homeDir\":\"$dest\"}}" \
    --include=files --force --no-tty \
    "$dest/.npmrc" \
    "$dest/.bashrc" \
    "$dest/.config/fish/conf.d/npm-prefix.fish" \
    "$dest/.config/environment.d/15-npm-prefix.conf"
}

for u in niri niri-test niri-haku; do
  dest="$WORK/home-$u"
  apply_user "$u" "$dest"
  check "$u npmrc apunta a su home" grep -Fxq "prefix=$dest/.npm-global" "$dest/.npmrc"
  check "$u bashrc exporta el prefix" grep -Fq 'export NPM_CONFIG_PREFIX="$HOME/.npm-global"' "$dest/.bashrc"
  check "$u environment.d apunta a su home" grep -Fxq "NPM_CONFIG_PREFIX=$dest/.npm-global" "$dest/.config/environment.d/15-npm-prefix.conf"
  check "$u fish sintaxis válida" fish -n "$dest/.config/fish/conf.d/npm-prefix.fish"
  check "$u fish define el prefix" grep -Fq 'set -gx NPM_CONFIG_PREFIX $HOME/.npm-global' "$dest/.config/fish/conf.d/npm-prefix.fish"
done

printf '\n%d passed, %d failed\n' "$PASS_COUNT" "$FAIL_COUNT"
[ "$FAIL_COUNT" -eq 0 ]
