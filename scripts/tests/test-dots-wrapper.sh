#!/usr/bin/env bash
# shellcheck disable=SC2016
# ==============================================================================
# test-dots-wrapper.sh — Verifica el wrapper `dots` (~/.local/bin/dots) y la
# configuración `dot_config/chezmoi/chezmoi.toml` (sourceDir = "/z/rf-dotfiles").
# Sandboxes: no toca $HOME ni /z/rf-dotfiles ni la red.
# ==============================================================================
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
DOTS="$REPO_ROOT/dot_local/bin/executable_dots"
CZ_TOML="$REPO_ROOT/dot_config/chezmoi/chezmoi.toml"

PASS_COUNT=0
FAIL_COUNT=0
pass() { PASS_COUNT=$((PASS_COUNT + 1)); printf '  [PASS] %s\n' "$1"; }
fail() { FAIL_COUNT=$((FAIL_COUNT + 1)); printf '  [FAIL] %s\n' "$1" >&2; }
check() { local d="$1"; shift; if "$@"; then pass "$d"; else fail "$d"; fi; }

for tool in chezmoi python3; do
  command -v "$tool" >/dev/null || { echo "falta $tool" >&2; exit 1; }
done

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

check "dots existe y es ejecutable" [ -x "$DOTS" ]
check "dots no hardcodea /home/<user>" [ -z "$(grep -F '/home/' "$DOTS" || true)" ]
if command -v shellcheck >/dev/null 2>&1; then
  check "dots pasa shellcheck" shellcheck "$DOTS"
fi
check "dot_config/chezmoi/chezmoi.toml es TOML válido con sourceDir = /z/rf-dotfiles" \
  python3 - "$CZ_TOML" << 'PY'
import sys, tomllib
from pathlib import Path
data = tomllib.loads(Path(sys.argv[1]).read_text(encoding="utf-8"))
sys.exit(0 if data == {"sourceDir": "/z/rf-dotfiles"} else 1)
PY

# --- Perfiles: incluido en clavis/omarchy/nyxuri, excluido en clavis-upstream ---
: > "$WORK/managed.toml"
managed_files() {
  CHEZMOI_PROFILE="$1" chezmoi managed \
    --source="$REPO_ROOT" \
    --config="$WORK/managed.toml" \
    --persistent-state="$WORK/managed.boltdb" \
    --include=files -p relative
}
for profile in clavis omarchy nyxuri; do
  check "$profile gestiona .local/bin/dots" \
    grep -Fxq '.local/bin/dots' <(managed_files "$profile")
  if [[ -f /z/rf-dotfiles/.chezmoiignore.tmpl ]]; then
    check "$profile gestiona .config/chezmoi/chezmoi.toml" \
      grep -Fxq '.config/chezmoi/chezmoi.toml' <(managed_files "$profile")
  fi
done
check "clavis-upstream excluye .local/bin/dots" \
  [ -z "$(managed_files clavis-upstream | grep -F '.local/bin/dots' || true)" ]
check "clavis-upstream excluye .config/chezmoi/chezmoi.toml" \
  [ -z "$(managed_files clavis-upstream | grep -F '.config/chezmoi/' || true)" ]

# --- Sandbox con binarios dobles (git, chezmoi, make) -------------------------
sb="$(mktemp -d "$WORK/sb.XXXX")"
mkdir -p "$sb/bin" "$sb/source" "$sb/logs"
: > "$sb/source/.chezmoiignore.tmpl"

cat > "$sb/bin/git" << EOF
#!/usr/bin/env bash
printf '%s\n' "\$*" >> "$sb/logs/git.log"
if [[ "\$*" == *"rev-parse --is-inside-work-tree"* ]]; then
  exit 0
fi
if [[ "\$*" == *"status --porcelain"* ]]; then
  if [[ -f "$sb/dirty" ]]; then
    printf ' M README.md\n'
  fi
  exit 0
fi
exit 0
EOF
cat > "$sb/bin/chezmoi" << EOF
#!/usr/bin/env bash
printf '%s\n' "\$*" >> "$sb/logs/chezmoi.log"
if [[ "\${1:-}" == "source-path" ]]; then
  printf '%s\n' "$sb/source"
fi
exit 0
EOF
cat > "$sb/bin/make" << EOF
#!/usr/bin/env bash
printf '%s\n' "\$*" >> "$sb/logs/make.log"
exit 0
EOF
chmod +x "$sb/bin/git" "$sb/bin/chezmoi" "$sb/bin/make"

run_dots() {
  RF_DOTFILES_SOURCE="$sb/source" \
    GIT_BIN="$sb/bin/git" \
    CHEZMOI_BIN="$sb/bin/chezmoi" \
    MAKE_BIN="$sb/bin/make" \
    "$DOTS" "$@"
}

# Caso 1: dots sin argumentos -> pull --ff-only + chezmoi apply --source=...
: > "$sb/logs/git.log"
: > "$sb/logs/chezmoi.log"
check "dots por defecto termina con 0" run_dots >/dev/null
check "dots por defecto hace git pull --ff-only origin master" \
  grep -Fq -- "-C $sb/source pull --ff-only origin master" "$sb/logs/git.log"
check "dots por defecto ejecuta chezmoi apply --source=<source> sin --force" \
  bash -c 'grep -Fxq "apply --source=$1" "$2"' _ "$sb/source" "$sb/logs/chezmoi.log"

# Caso 2: dots -f -> pull + chezmoi apply --source=... --force
: > "$sb/logs/git.log"
: > "$sb/logs/chezmoi.log"
check "dots -f termina con 0" run_dots -f >/dev/null
check "dots -f pasa --force a chezmoi apply" \
  bash -c 'grep -Fxq "apply --source=$1 --force" "$2"' _ "$sb/source" "$sb/logs/chezmoi.log"

# Caso 3: dots -n -> sin pull + apply
: > "$sb/logs/git.log"
: > "$sb/logs/chezmoi.log"
check "dots -n termina con 0" run_dots -n >/dev/null
check "dots -n omite git pull" [ ! -s "$sb/logs/git.log" ]
check "dots -n ejecuta chezmoi apply" \
  bash -c 'grep -Fxq "apply --source=$1" "$2"' _ "$sb/source" "$sb/logs/chezmoi.log"

# Caso 4: dots --dry-run -> sin pull + --dry-run --verbose
: > "$sb/logs/git.log"
: > "$sb/logs/chezmoi.log"
check "dots --dry-run termina con 0" run_dots --dry-run >/dev/null
check "dots --dry-run omite git pull" [ ! -s "$sb/logs/git.log" ]
check "dots --dry-run pasa --dry-run --verbose" \
  bash -c 'grep -Fxq "apply --source=$1 --dry-run --verbose" "$2"' _ "$sb/source" "$sb/logs/chezmoi.log"

# Caso 5: repo sucio -> avisa, omite pull, igual aplica la copia local
touch "$sb/dirty"
: > "$sb/logs/git.log"
: > "$sb/logs/chezmoi.log"
dirty_err="$(run_dots 2>&1 >/dev/null || true)"
check "repo sucio: omite git pull" [ -z "$(grep -F 'pull --ff-only' "$sb/logs/git.log" || true)" ]
check "repo sucio: avisa claramente" grep -Fq 'cambios sin commit' <<<"$dirty_err"
check "repo sucio: igual aplica la copia local" \
  bash -c 'grep -Fxq "apply --source=$1" "$2"' _ "$sb/source" "$sb/logs/chezmoi.log"
rm -f "$sb/dirty"

# Caso 6: subcomandos diff, status, lose, source y --help
: > "$sb/logs/make.log"
: > "$sb/logs/chezmoi.log"
check "dots diff delega a make -C <source> diff" bash -c '
  RF_DOTFILES_SOURCE="$1" GIT_BIN="$2" CHEZMOI_BIN="$3" MAKE_BIN="$4" "$5" diff \
  && grep -Fxq -- "-C $1 --no-print-directory diff" "$6"
' _ "$sb/source" "$sb/bin/git" "$sb/bin/chezmoi" "$sb/bin/make" "$DOTS" "$sb/logs/make.log"

check "dots status ejecuta chezmoi status --source=<source>" bash -c '
  RF_DOTFILES_SOURCE="$1" GIT_BIN="$2" CHEZMOI_BIN="$3" MAKE_BIN="$4" "$5" status \
  && grep -Fxq -- "status --source=$1" "$6"
' _ "$sb/source" "$sb/bin/git" "$sb/bin/chezmoi" "$sb/bin/make" "$DOTS" "$sb/logs/chezmoi.log"

check "dots source imprime la fuente" [ "$(run_dots source)" == "$sb/source" ]
check "dots --help sale con 0" run_dots --help >/dev/null

rc=0
run_dots --opcion-invalida >/dev/null 2>&1 || rc=$?
check "opción inválida devuelve 2" [ "$rc" -eq 2 ]

printf '\n%d passed, %d failed\n' "$PASS_COUNT" "$FAIL_COUNT"
[ "$FAIL_COUNT" -eq 0 ]
