#!/usr/bin/env bash
# ==============================================================================
# test-install-skills-sync.sh — Pruebas de run_onchange_after_install-skills-sync
# Sin red: construye un repositorio git bare local que replica el contrato de
# robert-flo/skills@personal y valida instalación, idempotencia, actualización,
# modo headless (sin bus systemd --user), fallo offline y exclusiones chezmoi.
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

assert_file() {
  local path="$1" msg="$2"
  if [[ -e "$path" ]]; then
    pass "$msg"
  else
    fail "$msg (falta $path)"
  fi
}

assert_symlink() {
  local path="$1" msg="$2"
  if [[ -L "$path" && -e "$path" ]]; then
    pass "$msg"
  else
    fail "$msg (no es symlink válido: $path)"
  fi
}

assert_not_exists() {
  local path="$1" msg="$2"
  if [[ ! -e "$path" && ! -L "$path" ]]; then
    pass "$msg"
  else
    fail "$msg (no debía existir: $path)"
  fi
}

command -v chezmoi >/dev/null || { echo "falta chezmoi" >&2; exit 1; }
command -v git >/dev/null || { echo "falta git" >&2; exit 1; }

TMP_ROOT="$(mktemp -d)"
trap 'rm -rf "$TMP_ROOT"' EXIT

# ------------------------------------------------------------------------------
# Fixture: repositorio bare local emulando robert-flo/skills (rama personal)
# ------------------------------------------------------------------------------
REMOTE_BARE="$TMP_ROOT/skills.git"
SEED_WORK="$TMP_ROOT/seed"
git init --quiet --bare "$REMOTE_BARE"
git init --quiet -b personal "$SEED_WORK"
git -C "$SEED_WORK" config user.name "Test"
git -C "$SEED_WORK" config user.email "test@example.com"
git -C "$SEED_WORK" config commit.gpgsign false

mkdir -p "$SEED_WORK/scripts" "$SEED_WORK/systemd" \
  "$SEED_WORK/skills/alpha-skill" \
  "$SEED_WORK/skills/beta-skill" \
  "$SEED_WORK/skills/deprecated/old-skill"

cat >"$SEED_WORK/skills/alpha-skill/SKILL.md" <<'EOF'
---
name: alpha-skill
description: Alpha skill
---
EOF
cat >"$SEED_WORK/skills/beta-skill/SKILL.md" <<'EOF'
---
name: beta-skill
description: Beta skill
---
EOF
cat >"$SEED_WORK/skills/deprecated/old-skill/SKILL.md" <<'EOF'
---
name: old-skill
description: Deprecated skill
---
EOF

cat >"$SEED_WORK/scripts/link-skills.sh" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
REPO="$(cd "$(dirname "$0")/.." && pwd)"
for DEST in "$HOME/.claude/skills" "$HOME/.agents/skills"; do
  mkdir -p "$DEST"
  while IFS= read -r -d '' skill_md; do
    src="$(dirname "$skill_md")"
    name="$(basename "$src")"
    ln -sfn "$src" "$DEST/$name"
    echo "linked $name -> $src ($DEST)"
  done < <(find "$REPO/skills" -name SKILL.md -not -path '*/deprecated/*' -print0)
done
EOF
chmod +x "$SEED_WORK/scripts/link-skills.sh"

cat >"$SEED_WORK/scripts/skills-sync.sh" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
REPO="$(cd "$(dirname "$0")/.." && pwd)"
cd "$REPO"
git fetch --quiet origin personal
git merge --ff-only --quiet origin/personal
"$REPO/scripts/link-skills.sh" >/dev/null
EOF
chmod +x "$SEED_WORK/scripts/skills-sync.sh"

cat >"$SEED_WORK/systemd/skills-sync.service" <<'EOF'
[Unit]
Description=Update the skills clone and relink its skills

[Service]
Type=oneshot
TimeoutStartSec=5min
ExecStart=%h/Work/tries/pj-fleet/fo-skills/scripts/skills-sync.sh
EOF

cat >"$SEED_WORK/systemd/skills-sync.timer" <<'EOF'
[Unit]
Description=Check the skills repo for updates every 15 minutes

[Timer]
OnBootSec=2min
OnUnitActiveSec=15min
Persistent=true

[Install]
WantedBy=timers.target
EOF

git -C "$SEED_WORK" add -A
git -C "$SEED_WORK" commit --quiet -m "initial skills"
git -C "$SEED_WORK" remote add origin "$REMOTE_BARE"
git -C "$SEED_WORK" push --quiet -u origin personal
git -C "$REMOTE_BARE" symbolic-ref HEAD refs/heads/personal

# Render del template para un usuario simulado
RENDERED="$TMP_ROOT/install-skills-sync.sh"
FAKE_HOME="$TMP_ROOT/home-live"
mkdir -p "$FAKE_HOME/.agents/skills/terminal-dark-theme-standard"
printf '# dark\n' >"$FAKE_HOME/.agents/skills/terminal-dark-theme-standard/SKILL.md"

HOME="$FAKE_HOME" chezmoi execute-template \
  -S "$REPO_ROOT" \
  --override-data "{\"chezmoi\":{\"username\":\"niri-classic\",\"homeDir\":\"$FAKE_HOME\"}}" \
  <"$REPO_ROOT/run_onchange_after_install-skills-sync.sh.tmpl" >"$RENDERED"
chmod +x "$RENDERED"

# Fake systemctl con bus activo
BIN_DIR="$TMP_ROOT/bin"
mkdir -p "$BIN_DIR"
SYSCTL_LOG="$TMP_ROOT/systemctl.log"
cat >"$BIN_DIR/systemctl-live" <<EOF
#!/usr/bin/env bash
printf '%s\n' "\$*" >>"$SYSCTL_LOG"
case "\$*" in
  *"is-enabled"*|*"is-active"*) exit 1 ;;
  *) exit 0 ;;
esac
EOF
chmod +x "$BIN_DIR/systemctl-live"

# Fake systemctl sin bus (headless)
cat >"$BIN_DIR/systemctl-nobus" <<'EOF'
#!/usr/bin/env bash
exit 1
EOF
chmod +x "$BIN_DIR/systemctl-nobus"

# ------------------------------------------------------------------------------
# Caso 1: instalación inicial con bus systemd --user activo
# ------------------------------------------------------------------------------
echo "==> Caso 1: instalación inicial con bus systemd --user activo"
RF_SKILLS_REPO_URL="$REMOTE_BARE" \
RF_SKILLS_HOME="$FAKE_HOME" \
RF_SKILLS_SYSTEMCTL="$BIN_DIR/systemctl-live" \
  bash "$RENDERED" >/dev/null

assert_file "$FAKE_HOME/.local/share/rf-skills/.git" "clon creado en ~/.local/share/rf-skills"
assert_symlink "$FAKE_HOME/.agents/skills/alpha-skill" "alpha-skill enlazada en ~/.agents/skills"
assert_symlink "$FAKE_HOME/.agents/skills/beta-skill" "beta-skill enlazada en ~/.agents/skills"
assert_symlink "$FAKE_HOME/.claude/skills/alpha-skill" "alpha-skill enlazada en ~/.claude/skills"
assert_not_exists "$FAKE_HOME/.agents/skills/old-skill" "skill deprecated no se enlaza"
assert_file "$FAKE_HOME/.agents/skills/terminal-dark-theme-standard/SKILL.md" "preserva skill existente de chezmoi"
assert_file "$FAKE_HOME/.config/systemd/user/skills-sync.service" "instala skills-sync.service"
assert_file "$FAKE_HOME/.config/systemd/user/skills-sync.timer" "instala skills-sync.timer"
assert_symlink "$FAKE_HOME/.config/systemd/user/timers.target.wants/skills-sync.timer" "crea symlink timers.target.wants"

if grep -Fq "ExecStart=\"$FAKE_HOME/.local/share/rf-skills/scripts/skills-sync.sh\"" \
    "$FAKE_HOME/.config/systemd/user/skills-sync.service"; then
  pass "ExecStart apunta al clon del usuario"
else
  fail "ExecStart no apunta al clon del usuario"
fi

if grep -qxF -- "--user enable --now skills-sync.timer" "$SYSCTL_LOG"; then
  pass "habilita y arranca skills-sync.timer"
else
  fail "no llamó systemctl --user enable --now skills-sync.timer"
fi

# ------------------------------------------------------------------------------
# Caso 2: segunda corrida idempotente + actualización upstream con borrado de skill
# ------------------------------------------------------------------------------
echo "==> Caso 2: idempotencia y actualización upstream"
RF_SKILLS_REPO_URL="$REMOTE_BARE" \
RF_SKILLS_HOME="$FAKE_HOME" \
RF_SKILLS_SYSTEMCTL="$BIN_DIR/systemctl-live" \
  bash "$RENDERED" >/dev/null
pass "segunda corrida sin cambios termina con 0"

mkdir -p "$SEED_WORK/skills/gamma-skill"
cat >"$SEED_WORK/skills/gamma-skill/SKILL.md" <<'EOF'
---
name: gamma-skill
description: Gamma skill
---
EOF
rm -rf "$SEED_WORK/skills/beta-skill"
git -C "$SEED_WORK" add -A
git -C "$SEED_WORK" commit --quiet -m "add gamma, remove beta"
git -C "$SEED_WORK" push --quiet origin personal

RF_SKILLS_REPO_URL="$REMOTE_BARE" \
RF_SKILLS_HOME="$FAKE_HOME" \
RF_SKILLS_SYSTEMCTL="$BIN_DIR/systemctl-live" \
  bash "$RENDERED" >/dev/null

assert_symlink "$FAKE_HOME/.agents/skills/gamma-skill" "nueva gamma-skill enlazada tras actualización"
assert_not_exists "$FAKE_HOME/.agents/skills/beta-skill" "symlink roto de beta-skill purgado"
assert_not_exists "$FAKE_HOME/.claude/skills/beta-skill" "symlink roto de beta-skill purgado en ~/.claude/skills"

# ------------------------------------------------------------------------------
# Caso 3: modo headless (sin bus systemd --user, ej. sudo -u niri -H)
# ------------------------------------------------------------------------------
echo "==> Caso 3: modo headless sin bus systemd --user"
HEADLESS_HOME="$TMP_ROOT/home-headless"
mkdir -p "$HEADLESS_HOME"
RENDERED_HEADLESS="$TMP_ROOT/install-skills-sync-headless.sh"
HOME="$HEADLESS_HOME" chezmoi execute-template \
  -S "$REPO_ROOT" \
  --override-data "{\"chezmoi\":{\"username\":\"niri\",\"homeDir\":\"$HEADLESS_HOME\"}}" \
  <"$REPO_ROOT/run_onchange_after_install-skills-sync.sh.tmpl" >"$RENDERED_HEADLESS"
chmod +x "$RENDERED_HEADLESS"

RF_SKILLS_REPO_URL="$REMOTE_BARE" \
RF_SKILLS_HOME="$HEADLESS_HOME" \
RF_SKILLS_SYSTEMCTL="$BIN_DIR/systemctl-nobus" \
  bash "$RENDERED_HEADLESS" >/dev/null

assert_symlink "$HEADLESS_HOME/.agents/skills/gamma-skill" "headless enlaza skills"
assert_symlink "$HEADLESS_HOME/.config/systemd/user/timers.target.wants/skills-sync.timer" "headless habilita timer vía symlink"

# ------------------------------------------------------------------------------
# Caso 4: fallo de clonación (tolerante por defecto, estricto con RF_APPLY_FULL=1)
# ------------------------------------------------------------------------------
echo "==> Caso 4: fallo de red / clonación"
OFFLINE_HOME="$TMP_ROOT/home-offline"
mkdir -p "$OFFLINE_HOME"
RF_SKILLS_REPO_URL="$TMP_ROOT/no-existe.git" \
RF_SKILLS_HOME="$OFFLINE_HOME" \
RF_SKILLS_SYSTEMCTL="$BIN_DIR/systemctl-nobus" \
  bash "$RENDERED_HEADLESS" >/dev/null
pass "fallo de clone sin RF_APPLY_FULL avisa y sale con 0"

rc=0
RF_APPLY_FULL=1 \
RF_SKILLS_REPO_URL="$TMP_ROOT/no-existe.git" \
RF_SKILLS_HOME="$OFFLINE_HOME" \
RF_SKILLS_SYSTEMCTL="$BIN_DIR/systemctl-nobus" \
  bash "$RENDERED_HEADLESS" >/dev/null 2>&1 || rc=$?
assert_eq "1" "$rc" "fallo de clone con RF_APPLY_FULL=1 devuelve exit 1"

# ------------------------------------------------------------------------------
# Caso 5: exclusiones en .chezmoiignore.tmpl
# ------------------------------------------------------------------------------
echo "==> Caso 5: exclusiones de perfiles en .chezmoiignore.tmpl"
check_ignored() {
  local user="$1" expect_ignored="$2"
  local ignored_list is_ign="no"
  ignored_list="$(HOME="$TMP_ROOT" chezmoi ignored -S "$REPO_ROOT" \
    --override-data "{\"chezmoi\":{\"username\":\"$user\"}}" 2>/dev/null || true)"
  if grep -qxF "install-skills-sync.sh" <<<"$ignored_list"; then
    is_ign="yes"
  fi
  assert_eq "$expect_ignored" "$is_ign" "usuario $user: install-skills-sync.sh ignorado=$expect_ignored"
}

check_ignored "niri" "no"
check_ignored "niri-classic" "no"
check_ignored "omarchy" "no"
check_ignored "niri-upstream" "yes"
check_ignored "niri-haku" "yes"
check_ignored "guest" "yes"
check_ignored "sandbox" "yes"

printf '\n%d passed, %d failed\n' "$PASS_COUNT" "$FAIL_COUNT"
[[ "$FAIL_COUNT" -eq 0 ]]
