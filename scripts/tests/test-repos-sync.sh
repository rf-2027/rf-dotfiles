#!/usr/bin/env bash
# ==============================================================================
# test-repos-sync.sh — Pruebas de integración de configuración y systemd
# para rf-repos-sync (delegado a `ravn-wt sync --github`).
# ==============================================================================
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
CONF="$REPO_ROOT/dot_config/ravn-wt/sync.conf"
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

# --- 1. Config declarativa, sintaxis, ShellCheck, safe.directory y cero /home/<user> ---
check_conf() {
  [[ -f "$CONF" ]] &&
    grep -Eq '^JOBS=[1-9][0-9]*$' "$CONF" &&
    grep -Eq '^COOLDOWN_MINUTES=[0-9]+$' "$CONF" &&
    grep -Eq '^FULL_SWEEP_DAYS=[0-9]+$' "$CONF" &&
    grep -Eq '^SYSTEMD_UNIT=rf-repos-sync$' "$CONF" &&
    [[ -z "$(grep -F '/home/' "$CONF" "$HOOK" || true)" ]]
}
check "sync.conf declarativo (jobs/cooldown/sweep) y sin rutas /home/<user>" check_conf

check_git_safe_dir_template() {
  grep -Eq '^[[:space:]]*directory[[:space:]]*=[[:space:]]*\*$' "$REPO_ROOT/dot_config/git/config.tmpl"
}
check "dot_config/git/config.tmpl cubre safe.directory para todos los perfiles" check_git_safe_dir_template

chezmoi execute-template --source="$REPO_ROOT" < "$HOOK" > "$WORK/hook.sh"
check_hook_lint() {
  bash -n "$WORK/hook.sh" &&
    (! command -v shellcheck >/dev/null || shellcheck "$WORK/hook.sh")
}
check "hook renderizado pasa bash -n y shellcheck" check_hook_lint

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
  grep -Fxq ".config/ravn-wt/sync.conf" <<<"$files" &&
    grep -Fxq "install-repos-sync.sh" <<<"$scripts" &&
    ! grep -Fxq ".local/bin/rf-repos-sync" <<<"$files"
}

check_profile_excluded() {
  local files scripts
  files="$(managed_list "$1" "$2" files)"
  scripts="$(managed_list "$1" "$2" scripts)"
  ! grep -Fxq ".config/ravn-wt/sync.conf" <<<"$files" &&
    ! grep -Fxq "install-repos-sync.sh" <<<"$scripts"
}

for pair in "clavis:niri" "omarchy:rollo" "nyxuri:nyxuri"; do
  p="${pair%%:*}"; u="${pair##*:}"
  check "$p ($u) incluye sync.conf + hook sin wrapper heredado" check_profile_included "$p" "$u"
done

for pair in "clavis-upstream:niri-upstream" "clavis:guest" "clavis:sandbox"; do
  p="${pair%%:*}"; u="${pair##*:}"
  check "$p ($u) excluye sync.conf y hook" check_profile_excluded "$p" "$u"
done

# --- 3. Hook systemd (headless + bus activo + limpieza del wrapper heredado) ---
SB_HOME="$WORK/sb-home"
mkdir -p "$SB_HOME/.local/bin" "$WORK/fakebin"
printf '#!/usr/bin/env bash\n' > "$SB_HOME/.local/bin/rf-repos-sync"

cat > "$WORK/fakebin/systemctl" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "${FAKE_SYSTEMCTL_LOG:?}"
exit 0
EOF
chmod +x "$WORK/fakebin/systemctl"

RF_REPOS_SYNC_HOME="$SB_HOME" \
RF_REPOS_SYNC_ETC_GITCONFIG="$WORK/etc-gitconfig" \
RF_REPOS_SYNC_SYSTEMCTL="/nonexistent/systemctl" \
  bash "$WORK/hook.sh" >/dev/null

check_hook_headless() {
  local safe_dirs d
  safe_dirs="$(git config --file "$WORK/etc-gitconfig" --get-all safe.directory 2>/dev/null || true)"
  for d in "/z" "/z/*" "/zt" "/zt/*" "/z-drive" "/z-drive/*" "/z-home-repos" "/z-home-repos/*"; do
    grep -Fxq "$d" <<<"$safe_dirs" || return 1
  done
  [[ ! -e "$SB_HOME/.local/bin/rf-repos-sync" ]] &&
    [[ -f "$SB_HOME/.config/systemd/user/rf-repos-sync.service" ]] &&
    grep -q 'ExecStart=/usr/bin/ravn-wt sync --github --from-systemd' "$SB_HOME/.config/systemd/user/rf-repos-sync.service" &&
    [[ -f "$SB_HOME/.config/systemd/user/rf-repos-sync.timer" ]] &&
    [[ -L "$SB_HOME/.config/systemd/user/timers.target.wants/rf-repos-sync.timer" ]] &&
    grep -q '^OnStartupSec=30s$' "$SB_HOME/.config/systemd/user/rf-repos-sync.timer"
}
check "hook headless instala unidades, safe.directory (/z,/zt,/z-drive,/z-home-repos) y retira wrapper" check_hook_headless

: > "$WORK/systemctl.log"
FAKE_SYSTEMCTL_LOG="$WORK/systemctl.log" \
RF_REPOS_SYNC_HOME="$SB_HOME" \
RF_REPOS_SYNC_ETC_GITCONFIG="$WORK/etc-gitconfig" \
RF_REPOS_SYNC_SYSTEMCTL="$WORK/fakebin/systemctl" \
  bash "$WORK/hook.sh" >/dev/null

check_hook_active_bus() {
  local count_root
  count_root="$(git config --file "$WORK/etc-gitconfig" --get-all safe.directory | grep -Fxc "/z-home-repos")"
  [[ "$count_root" -eq 1 ]] &&
    grep -q -- '--user daemon-reload' "$WORK/systemctl.log" &&
    grep -q -- '--user start --no-block rf-repos-sync.service' "$WORK/systemctl.log"
}
check "hook con bus activo es idempotente en safe.directory y dispara start --no-block" check_hook_active_bus

# --- 4. Integración real con `ravn-wt sync --github --config` (si >= 0.4.0) ---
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

check_ravn_wt_github_sync() {
  RAVN_HOME_REPOS_ROOT="$ZROOT" \
  BARE_HOME="$ZROOT/.bare" \
  WORKTREES_HOME="$ZROOT/repos" \
  RAVN_WT_SYNC_STATE_DIR="$STATE_DIR" \
  RAVN_WT_REPO_LIST_FILE="$WORK/repos.txt" \
  RAVN_WT_NO_NOTIFY=1 \
  USER_NAME="Test User" \
  USER_EMAIL="test@example.com" \
    ravn-wt sync --github --config "$CONF" >/dev/null &&
    [[ -f "$ZROOT/repos/demo/main/file.txt" ]]
}
check "ravn-wt sync --github consume dot_config/ravn-wt/sync.conf y clona" check_ravn_wt_github_sync

printf '\n%d passed, %d failed\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
