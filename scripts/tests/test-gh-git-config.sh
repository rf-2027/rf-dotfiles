#!/usr/bin/env bash
# gh y git mantienen su config en ~/.config aunque XDG_CONFIG_HOME esté
# redirigido (T3 Code lo apunta a ~/.t3/opencode-subq en sus agentes).
# environment.d lo devuelve a la sesión y bash, fish y zsh lo repiten.
# shellcheck disable=SC2016 # se comparan literales: los $HOME/$VAR no deben expandirse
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

for u in niri niri-upstream; do
  managed "$u" "$WORK/managed-$u.txt"
done

check "niri gestiona environment.d gh/git" has_line "$WORK/managed-niri.txt" ".config/environment.d/25-gh-git-config.conf"
check "niri gestiona zshenv" has_line "$WORK/managed-niri.txt" ".zshenv"
check "niri gestiona bashrc" has_line "$WORK/managed-niri.txt" ".bashrc"
check "niri gestiona rf-common.fish" has_line "$WORK/managed-niri.txt" ".config/fish/conf.d/rf-common.fish"
check "niri-upstream también recibe environment.d" has_line "$WORK/managed-niri-upstream.txt" ".config/environment.d/25-gh-git-config.conf"
check "niri-upstream no recibe zshenv" no_line "$WORK/managed-niri-upstream.txt" ".zshenv"

dest="$WORK/home-niri"
mkdir -p "$dest/.config/environment.d" "$dest/.config/fish/conf.d"
chezmoi apply --source="$REPO_ROOT" --destination="$dest" \
  --config="$WORK/chezmoi.toml" \
  --persistent-state="$WORK/apply-niri.boltdb" \
  --override-data "{\"chezmoi\":{\"username\":\"niri\",\"homeDir\":\"$dest\"}}" \
  --include=files --force --no-tty \
  "$dest/.bashrc" \
  "$dest/.zshenv" \
  "$dest/.config/fish/conf.d/rf-common.fish" \
  "$dest/.config/environment.d/25-gh-git-config.conf"

env_file="$dest/.config/environment.d/25-gh-git-config.conf"
check "environment.d apunta gh a la home real" grep -Fxq "GH_CONFIG_DIR=$dest/.config/gh" "$env_file"
check "environment.d apunta git a la home real" grep -Fxq "GIT_CONFIG_GLOBAL=$dest/.config/git/config" "$env_file"
check "environment.d no deja %h literal" no_line "$env_file" 'GH_CONFIG_DIR=%h/.config/gh'
check "bashrc exporta GH_CONFIG_DIR con default" grep -Fq 'export GH_CONFIG_DIR="${GH_CONFIG_DIR:-$HOME/.config/gh}"' "$dest/.bashrc"
check "bashrc exporta GIT_CONFIG_GLOBAL con default" grep -Fq 'export GIT_CONFIG_GLOBAL="${GIT_CONFIG_GLOBAL:-$HOME/.config/git/config}"' "$dest/.bashrc"
check "zshenv exporta GH_CONFIG_DIR con default" grep -Fq 'export GH_CONFIG_DIR="${GH_CONFIG_DIR:-$HOME/.config/gh}"' "$dest/.zshenv"
check "zshenv exporta GIT_CONFIG_GLOBAL con default" grep -Fq 'export GIT_CONFIG_GLOBAL="${GIT_CONFIG_GLOBAL:-$HOME/.config/git/config}"' "$dest/.zshenv"
check "bashrc repara %h literal en GH_CONFIG_DIR" grep -Fq 'if [[ ${GH_CONFIG_DIR:-} == %h* ]]; then export GH_CONFIG_DIR="$HOME${GH_CONFIG_DIR#%h}"; fi' "$dest/.bashrc"
check "bashrc repara %h literal en GIT_CONFIG_GLOBAL" grep -Fq 'if [[ ${GIT_CONFIG_GLOBAL:-} == %h* ]]; then export GIT_CONFIG_GLOBAL="$HOME${GIT_CONFIG_GLOBAL#%h}"; fi' "$dest/.bashrc"
check "zshenv repara %h literal en GH_CONFIG_DIR" grep -Fq 'if [[ ${GH_CONFIG_DIR:-} == %h* ]]; then export GH_CONFIG_DIR="$HOME${GH_CONFIG_DIR#%h}"; fi' "$dest/.zshenv"
check "zshenv repara %h literal en GIT_CONFIG_GLOBAL" grep -Fq 'if [[ ${GIT_CONFIG_GLOBAL:-} == %h* ]]; then export GIT_CONFIG_GLOBAL="$HOME${GIT_CONFIG_GLOBAL#%h}"; fi' "$dest/.zshenv"
check "fish sintaxis válida" fish -n "$dest/.config/fish/conf.d/rf-common.fish"
check "fish define GH_CONFIG_DIR" grep -Fq 'set -gx GH_CONFIG_DIR $HOME/.config/gh' "$dest/.config/fish/conf.d/rf-common.fish"
check "fish define GIT_CONFIG_GLOBAL" grep -Fq 'set -gx GIT_CONFIG_GLOBAL $HOME/.config/git/config' "$dest/.config/fish/conf.d/rf-common.fish"

printf '\n%d passed, %d failed\n' "$PASS_COUNT" "$FAIL_COUNT"
[ "$FAIL_COUNT" -eq 0 ]
