#!/usr/bin/env bash
# ==============================================================================
# test-repos-sync.sh — Pruebas de comportamiento real para rf-repos-sync
# (sin red ni tocar /z-home-repos ni $HOME).
# ==============================================================================
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
CLI="$REPO_ROOT/dot_local/bin/executable_rf-repos-sync"
HOOK="$REPO_ROOT/run_onchange_after_install-repos-sync.sh.tmpl"

PASS=0
FAIL=0
pass() { PASS=$((PASS + 1)); printf '  [PASS] %s\n' "$1"; }
fail() { FAIL=$((FAIL + 1)); printf '  [FAIL] %s\n' "$1" >&2; }
check() { local d="$1"; shift; if "$@"; then pass "$d"; else fail "$d"; fi; }

for tool in chezmoi git ravn-wt flock; do
  command -v "$tool" >/dev/null || { echo "falta $tool" >&2; exit 1; }
done

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
: > "$WORK/chezmoi.toml"

# --- 1. Sintaxis, ShellCheck y sin rutas /home/<user> ---
check_cli_lint() {
  bash -n "$CLI" && (! command -v shellcheck >/dev/null || shellcheck "$CLI")
}
check "CLI pasa bash -n y shellcheck" check_cli_lint

chezmoi execute-template --source="$REPO_ROOT" < "$HOOK" > "$WORK/hook.sh"
check_hook_lint() {
  bash -n "$WORK/hook.sh" &&
    [[ -z "$(grep -F '/home/' "$CLI" "$HOOK" || true)" ]] &&
    (! command -v shellcheck >/dev/null || shellcheck "$WORK/hook.sh")
}
check "hook renderizado pasa bash -n y shellcheck sin /home/<user>" check_hook_lint

# --- 2. Matriz de perfiles (clavis/omarchy/nyxuri vs clavis-upstream/guest/sandbox) ---
managed_list() {
  local profile="$1" user="$2" kind="$3"
  CHEZMOI_PROFILE="$profile" chezmoi managed \
    --source="$REPO_ROOT" \
    --config="$WORK/chezmoi.toml" \
    --persistent-state="$WORK/state-${profile}-${user}.boltdb" \
    --override-data "{\"chezmoi\":{\"username\":\"$user\",\"homeDir\":\"$WORK/h-$user\"}}" \
    --include="$kind" -p relative
}

check_profile_included() {
  local files scripts
  files="$(managed_list "$1" "$2" files)"
  scripts="$(managed_list "$1" "$2" scripts)"
  grep -Fxq ".local/bin/rf-repos-sync" <<<"$files" && grep -Fxq "install-repos-sync.sh" <<<"$scripts"
}

check_profile_excluded() {
  local files scripts
  files="$(managed_list "$1" "$2" files)"
  scripts="$(managed_list "$1" "$2" scripts)"
  ! grep -Fxq ".local/bin/rf-repos-sync" <<<"$files" && ! grep -Fxq "install-repos-sync.sh" <<<"$scripts"
}

for pair in "clavis:niri" "omarchy:rollo" "nyxuri:nyxuri"; do
  p="${pair%%:*}"; u="${pair##*:}"
  check "$p ($u) incluye rf-repos-sync y hook" check_profile_included "$p" "$u"
done

for pair in "clavis-upstream:niri-upstream" "clavis:guest" "clavis:sandbox"; do
  p="${pair%%:*}"; u="${pair##*:}"
  check "$p ($u) excluye rf-repos-sync y hook" check_profile_excluded "$p" "$u"
done

# --- 3. Clonado real con ravn-wt + actualización segura estilo forkhub ---
REMOTE_DIR="$WORK/remotes/demo.git"
SEED_DIR="$WORK/seed"
ZROOT="$WORK/z-home-repos"
STATE_DIR="$WORK/state"
mkdir -p "$WORK/remotes" "$ZROOT" "$STATE_DIR"

git init --bare -b main "$REMOTE_DIR" >/dev/null 2>&1
git clone -q "$REMOTE_DIR" "$SEED_DIR"
git -C "$SEED_DIR" config user.name "Test User"
git -C "$SEED_DIR" config user.email "test@example.com"
git -C "$SEED_DIR" config commit.gpgsign false
printf 'v1\n' > "$SEED_DIR/file.txt"
git -C "$SEED_DIR" add file.txt
git -C "$SEED_DIR" commit -q -m "initial"
git -C "$SEED_DIR" push -q -u origin main

printf '%s\n' "$REMOTE_DIR" > "$WORK/repos.txt"

run_sync() {
  RAVN_HOME_REPOS_ROOT="$ZROOT" \
  RF_REPOS_SYNC_STATE_DIR="$STATE_DIR" \
  RF_REPOS_SYNC_REPO_LIST_FILE="$WORK/repos.txt" \
  RF_REPOS_SYNC_NO_NOTIFY=1 \
  RF_REPOS_SYNC_JOBS=1 \
  USER_NAME="Test User" \
  USER_EMAIL="test@example.com" \
    bash "$CLI" "$@"
}

check_initial_clone() {
  run_sync >/dev/null && [[ -d "$ZROOT/.bare/demo.git" && -f "$ZROOT/repos/demo/main/file.txt" ]]
}
check "clon inicial crea .bare/demo.git y repos/demo/main" check_initial_clone

WT="$ZROOT/repos/demo/main"
REV1="$(git -C "$WT" rev-parse HEAD)"

# 3b. Nuevo commit en remoto: --dry-run no mueve HEAD; sync real hace ff-only + backup ref
printf 'v2\n' > "$SEED_DIR/file.txt"
git -C "$SEED_DIR" commit -q -am "v2"
git -C "$SEED_DIR" push -q origin main
REV2="$(git -C "$SEED_DIR" rev-parse HEAD)"

run_sync --dry-run >/dev/null
check "--dry-run no modifica HEAD del worktree" test "$(git -C "$WT" rev-parse HEAD)" = "$REV1"

run_sync >/dev/null
check "sync real hace fast-forward limpio a REV2" test "$(git -C "$WT" rev-parse HEAD)" = "$REV2"

check_backup_ref() {
  git --git-dir="$ZROOT/.bare/demo.git" for-each-ref refs/rf-repos-sync/backup/main/ | grep -q "$REV1"
}
check "sync guarda ref de respaldo antes del fast-forward" check_backup_ref

# 3c. Árbol sucio: nunca pisa ni actualiza
printf 'v3\n' > "$SEED_DIR/file.txt"
git -C "$SEED_DIR" commit -q -am "v3"
git -C "$SEED_DIR" push -q origin main
printf 'local dirty\n' > "$WT/untracked.txt"

run_sync >/dev/null
check_dirty_preserved() {
  [[ "$(git -C "$WT" rev-parse HEAD)" == "$REV2" && -f "$WT/untracked.txt" ]]
}
check "worktree sucio se omite intacto (HEAD y untracked preservados)" check_dirty_preserved
rm -f "$WT/untracked.txt"

# 3d. Worktree divergido (commit local + commit remoto): nunca reset --hard
git -C "$WT" config commit.gpgsign false
printf 'local commit\n' > "$WT/local.txt"
git -C "$WT" add local.txt
git -C "$WT" commit -q -m "local work"
LOCAL_REV="$(git -C "$WT" rev-parse HEAD)"

run_sync >/dev/null
check "worktree divergido se omite intacto (sin reset --hard)" \
  test "$(git -C "$WT" rev-parse HEAD)" = "$LOCAL_REV"

# 3e. Lock concurrente (flock -n): segunda instancia sale 0 y avisa sin competir
LOCK="$ZROOT/.rf-repos-sync.lock"
out_locked="$(
  flock "$LOCK" env \
    RAVN_HOME_REPOS_ROOT="$ZROOT" \
    RF_REPOS_SYNC_STATE_DIR="$STATE_DIR" \
    RF_REPOS_SYNC_REPO_LIST_FILE="$WORK/repos.txt" \
    RF_REPOS_SYNC_NO_NOTIFY=1 \
    bash "$CLI" 2>&1
)"
check "flock concurrente sale limpiamente sin competir" grep -q "ya está en curso" <<<"$out_locked"

# --- 4. Hook systemd: instala unidades + symlink timers.target.wants (headless y bus activo) ---
SB_HOME="$WORK/sb-home"
mkdir -p "$SB_HOME/.local/bin" "$WORK/fakebin"
cp "$CLI" "$SB_HOME/.local/bin/rf-repos-sync"
chmod +x "$SB_HOME/.local/bin/rf-repos-sync"

cat > "$WORK/fakebin/systemctl" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "${FAKE_SYSTEMCTL_LOG:?}"
exit 0
EOF
chmod +x "$WORK/fakebin/systemctl"

RF_REPOS_SYNC_HOME="$SB_HOME" \
RF_REPOS_SYNC_SYSTEMCTL="/nonexistent/systemctl" \
  bash "$WORK/hook.sh" >/dev/null

check_hook_headless() {
  [[ -f "$SB_HOME/.config/systemd/user/rf-repos-sync.service" ]] &&
    [[ -f "$SB_HOME/.config/systemd/user/rf-repos-sync.timer" ]] &&
    [[ -L "$SB_HOME/.config/systemd/user/timers.target.wants/rf-repos-sync.timer" ]] &&
    grep -q '^OnStartupSec=30s$' "$SB_HOME/.config/systemd/user/rf-repos-sync.timer"
}
check "hook headless instala service, timer y symlink timers.target.wants" check_hook_headless

: > "$WORK/systemctl.log"
FAKE_SYSTEMCTL_LOG="$WORK/systemctl.log" \
RF_REPOS_SYNC_HOME="$SB_HOME" \
RF_REPOS_SYNC_SYSTEMCTL="$WORK/fakebin/systemctl" \
  bash "$WORK/hook.sh" >/dev/null

check_hook_active_bus() {
  grep -q -- '--user daemon-reload' "$WORK/systemctl.log" &&
    grep -q -- '--user start --no-block rf-repos-sync.service' "$WORK/systemctl.log"
}
check "hook con bus activo habilita timer y dispara start --no-block" check_hook_active_bus

printf '\n%d passed, %d failed\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
