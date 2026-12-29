#!/usr/bin/env bash
# ==============================================================================
# test-migrate-rf-stack-update.sh — Retiro de rf-stack-update duplicado y
# migración segura al paquete rf-stack-update (>= 0.1.2).
#
# Sandbox aislado: usa HOME temporal, sysroot temporal y mocks de pacman y
# systemctl. Nunca toca $HOME real, /etc ni pacman del sistema.
# ==============================================================================
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
HOOK_TMPL="$REPO_ROOT/run_after_migrate-rf-stack-update.sh.tmpl"
MIGRATE_SCRIPT="$REPO_ROOT/scripts/migrate-rf-stack-update.sh"
CONFIG_JSON="$REPO_ROOT/.chezmoidata/rf-stack-update-migration.json"
AGENTS_DOC="$REPO_ROOT/AGENTS.md"
PACKAGES_MK="$REPO_ROOT/make/packages.mk"

PASS_COUNT=0
FAIL_COUNT=0
pass() { PASS_COUNT=$((PASS_COUNT + 1)); printf '  [PASS] %s\n' "$1"; }
fail() { FAIL_COUNT=$((FAIL_COUNT + 1)); printf '  [FAIL] %s\n' "$1" >&2; }
check() { local d="$1"; shift; if "$@"; then pass "$d"; else fail "$d"; fi; }

for tool in chezmoi jq bash make vercmp; do
  command -v "$tool" >/dev/null || { echo "falta $tool" >&2; exit 1; }
done

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
: > "$WORK/chezmoi.toml"

# --- 1. Checks estáticos y de archivos retirados ------------------------------
for obsolete in \
  dot_local/bin/executable_rf-stack-update \
  dot_config/systemd/user/rf-stack-update.service \
  dot_config/systemd/user/rf-stack-update.timer \
  dot_config/systemd/user/timers.target.wants/symlink_rf-stack-update.timer \
  run_onchange_after_enable-rf-stack-update.sh.tmpl \
  scripts/tests/test-rf-stack-update-subq.sh; do
  check "archivo obsoleto retirado: $obsolete" [ ! -e "$REPO_ROOT/$obsolete" ]
done

check "no usa .chezmoiremove" [ ! -e "$REPO_ROOT/.chezmoiremove" ]
check "hook de migración existe y es ejecutable" [ -x "$HOOK_TMPL" ]
check "hook de migración es run_after (reintentable)" \
  [ -z "$(basename "$HOOK_TMPL" | grep -E 'onchange|once' || true)" ]
check "hook sin rutas /home/<user>" \
  [ -z "$(grep -F '/home/' "$HOOK_TMPL" 2>/dev/null || true)" ]
check "script de migración existe y es ejecutable" [ -x "$MIGRATE_SCRIPT" ]
check "script de migración sin rutas /home/<user>" \
  [ -z "$(grep -F '/home/' "$MIGRATE_SCRIPT" 2>/dev/null || true)" ]
check "script de migración pasa bash -n" bash -n "$MIGRATE_SCRIPT"
if command -v shellcheck >/dev/null 2>&1; then
  check "script de migración pasa shellcheck" shellcheck "$MIGRATE_SCRIPT"
fi
check "configuración JSON válida y completa" \
  jq -e '
    .rf_stack_update_migration
    | (.package_name == "rf-stack-update")
    and (.min_version == "0.1.2")
    and (.package_binary == "/usr/bin/rf-stack-update")
    and (.package_unit_dir == "/usr/lib/systemd/user")
    and (.service_unit == "rf-stack-update.service")
    and (.timer_unit == "rf-stack-update.timer")
    and (.legacy_files | length == 3)
    and (.legacy_timer_want | length > 0)
  ' "$CONFIG_JSON" >/dev/null
check "AGENTS.md documenta en inglés que el actualizador viene del paquete" \
  grep -Fq "from the \`rf-stack-update\` package" "$AGENTS_DOC"
check "make/packages.mk apunta a /usr/bin/rf-stack-update" \
  grep -Fq '/usr/bin/rf-stack-update' "$PACKAGES_MK"

# --- 2. Matriz de perfiles en .chezmoiignore.tmpl -----------------------------
dump_scripts() {
  local profile="$1" dest="$2"
  CHEZMOI_PROFILE="$profile" chezmoi managed \
    --source="$REPO_ROOT" \
    --config="$WORK/chezmoi.toml" \
    --persistent-state="$WORK/state.boltdb" \
    --include=scripts -p relative > "$dest"
}

for profile in clavis omarchy nyxuri clavis-upstream; do
  dump_scripts "$profile" "$WORK/scripts-$profile.txt"
done

for profile in clavis omarchy nyxuri; do
  check "$profile incluye migrate-rf-stack-update.sh" \
    grep -Fxq 'migrate-rf-stack-update.sh' "$WORK/scripts-$profile.txt"
done
check "clavis-upstream excluye migrate-rf-stack-update.sh" \
  bash -c '! grep -Fxq "migrate-rf-stack-update.sh" "$1"' _ "$WORK/scripts-clavis-upstream.txt"

# --- 3. make stack-update -----------------------------------------------------
rc_missing=0
make -s -C "$REPO_ROOT" stack-update STACK_UPDATE_BIN="$WORK/no-existe-rf-stack-update" DRY_RUN=1 \
  >/dev/null 2>&1 || rc_missing=$?
check "make stack-update falla si falta el binario del paquete" [ "$rc_missing" -ne 0 ]

fake_pkg_bin="$WORK/fake-make-rf-stack-update"
printf '#!/usr/bin/env bash\nexit 0\n' > "$fake_pkg_bin"
chmod +x "$fake_pkg_bin"
check "make stack-update DRY_RUN=1 pasa cuando existe binario ejecutable" \
  make -s -C "$REPO_ROOT" stack-update STACK_UPDATE_BIN="$fake_pkg_bin" DRY_RUN=1 >/dev/null

# --- Helpers de sandbox para ejecución aislada --------------------------------
setup_case() {
  local name="$1"
  local dir="$WORK/case-$name"
  rm -rf "$dir"
  mkdir -p "$dir/home" "$dir/bin" "$dir/sysroot" "$dir/state"

  # Renderizar el hook real de chezmoi para este home aislado
  HOME="$dir/home" chezmoi execute-template --source="$REPO_ROOT" \
    < "$HOOK_TMPL" > "$dir/hook.sh"
  chmod +x "$dir/hook.sh"

  # Mock de pacman
  cat > "$dir/bin/pacman" <<'MOCK'
#!/usr/bin/env bash
set -euo pipefail
printf 'pacman %s\n' "$*" >> "$MOCK_LOG"
if [[ "${1:-}" == "-Q" && "${2:-}" == "rf-stack-update" ]]; then
  if [[ -n "${MOCK_PKG_VERSION:-}" ]]; then
    printf 'rf-stack-update %s\n' "$MOCK_PKG_VERSION"
    exit 0
  fi
  printf 'error: package '\''rf-stack-update'\'' was not found\n' >&2
  exit 1
fi
printf 'mock pacman: llamada inesperada: %s\n' "$*" >&2
exit 2
MOCK
  chmod +x "$dir/bin/pacman"

  # Mock de systemctl
  cat > "$dir/bin/systemctl" <<'MOCK'
#!/usr/bin/env bash
set -euo pipefail
printf 'systemctl %s\n' "$*" >> "$MOCK_LOG"
if [[ "${1:-}" != "--user" ]]; then
  printf 'mock systemctl: se esperaba --user, recibido: %s\n' "$*" >&2
  exit 2
fi
shift

if [[ "${MOCK_SYSTEMD_DOWN:-0}" == "1" ]]; then
  printf 'Failed to connect to bus: No medium found\n' >&2
  exit 1
fi

case "${1:-}" in
  is-enabled)
    unit="${2:-}"
    if [[ "${MOCK_TIMER_ENABLED:-0}" == "1" ]]; then
      printf 'enabled\n'
      exit 0
    fi
    printf 'disabled\n'
    exit 1
    ;;
  is-active)
    # Soporta: is-active --quiet <unit> o is-active <unit>
    if [[ "${MOCK_TIMER_ACTIVE:-0}" == "1" ]]; then
      [[ "${2:-}" == "--quiet" ]] || printf 'active\n'
      exit 0
    fi
    [[ "${2:-}" == "--quiet" ]] || printf 'inactive\n'
    exit 3
    ;;
  daemon-reload)
    : > "$MOCK_STATE/reloaded"
    exit 0
    ;;
  enable)
    # Soporta: enable [--now] <unit>
    unit="${*: -1}"
    mkdir -p "$HOME/.config/systemd/user/timers.target.wants"
    ln -sfn "/usr/lib/systemd/user/$unit" "$HOME/.config/systemd/user/timers.target.wants/$unit"
    : > "$MOCK_STATE/enabled"
    exit 0
    ;;
  restart)
    : > "$MOCK_STATE/restarted"
    exit 0
    ;;
  show)
    unit="${*: -1}"
    if [[ -n "${MOCK_FRAGMENT_OVERRIDE:-}" ]]; then
      printf '%s\n' "$MOCK_FRAGMENT_OVERRIDE"
      exit 0
    fi
    if [[ -e "$HOME/.config/systemd/user/$unit" ]]; then
      printf '%s\n' "$HOME/.config/systemd/user/$unit"
      exit 0
    fi
    if [[ -f "$RF_STACK_UPDATE_SYSROOT/usr/lib/systemd/user/$unit" ]]; then
      printf '/usr/lib/systemd/user/%s\n' "$unit"
      exit 0
    fi
    printf '\n'
    exit 0
    ;;
  *)
    printf 'mock systemctl: subcomando no soportado: %s\n' "$*" >&2
    exit 2
    ;;
esac
MOCK
  chmod +x "$dir/bin/systemctl"

  : > "$dir/log.txt"
  printf '%s' "$dir"
}

seed_legacy_home() {
  local home="$1"
  mkdir -p "$home/.local/bin" "$home/.config/systemd/user/timers.target.wants"
  printf '#!/usr/bin/env bash\necho old\n' > "$home/.local/bin/rf-stack-update"
  chmod +x "$home/.local/bin/rf-stack-update"
  printf '[Unit]\nDescription=old service\n' > "$home/.config/systemd/user/rf-stack-update.service"
  printf '[Unit]\nDescription=old timer\n' > "$home/.config/systemd/user/rf-stack-update.timer"
  ln -sfn '../rf-stack-update.timer' "$home/.config/systemd/user/timers.target.wants/rf-stack-update.timer"
  printf '[Unit]\nDescription=other unit\n' > "$home/.config/systemd/user/other.timer"
}

seed_package_files() {
  local sysroot="$1"
  mkdir -p "$sysroot/usr/bin" "$sysroot/usr/lib/systemd/user"
  printf '#!/usr/bin/env bash\necho pkg\n' > "$sysroot/usr/bin/rf-stack-update"
  chmod +x "$sysroot/usr/bin/rf-stack-update"
  printf '[Unit]\nDescription=pkg service\n' > "$sysroot/usr/lib/systemd/user/rf-stack-update.service"
  printf '[Unit]\nDescription=pkg timer\n' > "$sysroot/usr/lib/systemd/user/rf-stack-update.timer"
}

assert_legacy_intact() {
  local home="$1"
  [ -x "$home/.local/bin/rf-stack-update" ] &&
  [ -f "$home/.config/systemd/user/rf-stack-update.service" ] &&
  [ -f "$home/.config/systemd/user/rf-stack-update.timer" ] &&
  [ -L "$home/.config/systemd/user/timers.target.wants/rf-stack-update.timer" ] &&
  [ "$(readlink -- "$home/.config/systemd/user/timers.target.wants/rf-stack-update.timer")" = "../rf-stack-update.timer" ]
}

run_hook() {
  local dir="$1"
  shift
  env \
    HOME="$dir/home" \
    PATH="$dir/bin:$PATH" \
    MOCK_LOG="$dir/log.txt" \
    MOCK_STATE="$dir/state" \
    RF_STACK_UPDATE_SYSROOT="$dir/sysroot" \
    "$@" \
    bash "$dir/hook.sh"
}

# Verificar sintaxis y shellcheck del hook renderizado
c0="$(setup_case syntax)"
check "hook renderizado sin placeholders {{" \
  [ -z "$(grep -F '{{' "$c0/hook.sh" || true)" ]
check "hook renderizado pasa bash -n" bash -n "$c0/hook.sh"
if command -v shellcheck >/dev/null 2>&1; then
  check "hook renderizado pasa shellcheck" shellcheck "$c0/hook.sh"
fi

# --- 4. Caso A: sin copias viejas -> no-op sin tocar nada ---------------------
ca="$(setup_case no-legacy)"
mkdir -p "$ca/home/.config/systemd/user"
printf 'keep\n' > "$ca/home/.config/systemd/user/other.timer"
check "sin copias viejas: termina con 0" run_hook "$ca" MOCK_PKG_VERSION=""
check "sin copias viejas: no invoca pacman ni systemctl" [ ! -s "$ca/log.txt" ]
check "sin copias viejas: conserva otras unidades" [ -f "$ca/home/.config/systemd/user/other.timer" ]

# --- 5. Caso B: paquete ausente -> aborta y conserva copias viejas ------------
cb="$(setup_case pkg-missing)"
seed_legacy_home "$cb/home"
rc=0
err="$(run_hook "$cb" MOCK_PKG_VERSION="" 2>&1)" || rc=$?
check "paquete ausente: falla con código != 0" [ "$rc" -ne 0 ]
check "paquete ausente: muestra error claro" grep -Fq 'no está instalado' <<<"$err"
check "paquete ausente: conserva las 4 copias viejas" assert_legacy_intact "$cb/home"
check "paquete ausente: no llama a systemctl" \
  bash -c '! grep -Fq "systemctl" "$1"' _ "$cb/log.txt"

# Reintento en el mismo home cuando se instala >= 0.1.2
seed_package_files "$cb/sysroot"
check "reintento tras instalar 0.1.2-1: completa con 0" \
  run_hook "$cb" MOCK_PKG_VERSION="0.1.2-1" MOCK_TIMER_ENABLED=1 MOCK_TIMER_ACTIVE=1 >/dev/null
check "reintento tras instalar 0.1.2-1: retira copias viejas" \
  [ ! -e "$cb/home/.local/bin/rf-stack-update" ]

# --- 6. Caso C: versión anterior a 0.1.2 -> aborta sin tocar copias viejas ----
cc="$(setup_case pkg-old)"
seed_legacy_home "$cc/home"
seed_package_files "$cc/sysroot"
rc=0
err="$(run_hook "$cc" MOCK_PKG_VERSION="0.1.0-1" 2>&1)" || rc=$?
check "versión 0.1.0-1 (< 0.1.2): falla con código != 0" [ "$rc" -ne 0 ]
check "versión 0.1.0-1 (< 0.1.2): muestra error con versión requerida" grep -Fq '0.1.2' <<<"$err"
check "versión 0.1.0-1 (< 0.1.2): conserva las 4 copias viejas" assert_legacy_intact "$cc/home"
check "versión 0.1.0-1 (< 0.1.2): no llama a systemctl" \
  bash -c '! grep -Fq "systemctl" "$1"' _ "$cc/log.txt"

# --- 7. Caso D: falta archivo del paquete -> aborta sin tocar copias viejas ---
cd_case="$(setup_case pkg-missing-unit)"
seed_legacy_home "$cd_case/home"
seed_package_files "$cd_case/sysroot"
rm -f "$cd_case/sysroot/usr/lib/systemd/user/rf-stack-update.timer"
rc=0
err="$(run_hook "$cd_case" MOCK_PKG_VERSION="0.1.2-1" 2>&1)" || rc=$?
check "falta timer del paquete: falla con código != 0" [ "$rc" -ne 0 ]
check "falta timer del paquete: muestra error claro" grep -Fq 'rf-stack-update.timer' <<<"$err"
check "falta timer del paquete: conserva copias viejas" assert_legacy_intact "$cd_case/home"

# --- 8. Caso E: versión 0.1.2 con timer habilitado y activo + 2da corrida -----
ce="$(setup_case pkg-012-active)"
seed_legacy_home "$ce/home"
seed_package_files "$ce/sysroot"
check "versión 0.1.2-1: migración termina con 0" \
  run_hook "$ce" MOCK_PKG_VERSION="0.1.2-1" MOCK_TIMER_ENABLED=1 MOCK_TIMER_ACTIVE=1 >/dev/null
check "versión 0.1.2-1: retira ~/.local/bin/rf-stack-update" \
  [ ! -e "$ce/home/.local/bin/rf-stack-update" ]
check "versión 0.1.2-1: retira ~/.config/systemd/user/rf-stack-update.service" \
  [ ! -e "$ce/home/.config/systemd/user/rf-stack-update.service" ]
check "versión 0.1.2-1: retira ~/.config/systemd/user/rf-stack-update.timer" \
  [ ! -e "$ce/home/.config/systemd/user/rf-stack-update.timer" ]
check "versión 0.1.2-1: enlace timers.target.wants apunta ahora a /usr/lib/systemd/user" \
  [ "$(readlink -- "$ce/home/.config/systemd/user/timers.target.wants/rf-stack-update.timer")" = "/usr/lib/systemd/user/rf-stack-update.timer" ]
check "versión 0.1.2-1: conserva otras unidades del usuario" \
  [ -f "$ce/home/.config/systemd/user/other.timer" ]
check "versión 0.1.2-1: conserva archivos del paquete" \
  [ -x "$ce/sysroot/usr/bin/rf-stack-update" ]
check "versión 0.1.2-1: ejecuta daemon-reload" [ -f "$ce/state/reloaded" ]
check "versión 0.1.2-1: restablece timer con enable --now" \
  grep -Fq 'systemctl --user enable --now rf-stack-update.timer' "$ce/log.txt"
check "versión 0.1.2-1: reinicia timer que estaba activo" [ -f "$ce/state/restarted" ]
check "versión 0.1.2-1: verifica FragmentPath de service y timer" \
  bash -c 'grep -Fq "show -p FragmentPath --value rf-stack-update.service" "$1" && grep -Fq "show -p FragmentPath --value rf-stack-update.timer" "$1"' _ "$ce/log.txt"

# Segunda ejecución: idempotencia total sin cambios
: > "$ce/log.txt"
check "segunda ejecución: termina con 0" \
  run_hook "$ce" MOCK_PKG_VERSION="0.1.2-1" MOCK_TIMER_ENABLED=1 MOCK_TIMER_ACTIVE=1 >/dev/null
check "segunda ejecución: no invoca pacman ni systemctl" [ ! -s "$ce/log.txt" ]
check "segunda ejecución: conserva enlace del paquete en timers.target.wants" \
  [ "$(readlink -- "$ce/home/.config/systemd/user/timers.target.wants/rf-stack-update.timer")" = "/usr/lib/systemd/user/rf-stack-update.timer" ]

# --- 9. Caso F: versión > 0.1.2 con timer deshabilitado e inactivo ------------
cf="$(setup_case pkg-020-disabled)"
mkdir -p "$cf/home/.local/bin" "$cf/home/.config/systemd/user"
printf '#!/usr/bin/env bash\necho old\n' > "$cf/home/.local/bin/rf-stack-update"
chmod +x "$cf/home/.local/bin/rf-stack-update"
seed_package_files "$cf/sysroot"
check "versión 0.2.0-1 (timer inactivo): termina con 0" \
  run_hook "$cf" MOCK_PKG_VERSION="0.2.0-1" MOCK_TIMER_ENABLED=0 MOCK_TIMER_ACTIVE=0 >/dev/null
check "versión 0.2.0-1: retira ~/.local/bin/rf-stack-update" \
  [ ! -e "$cf/home/.local/bin/rf-stack-update" ]
check "versión 0.2.0-1: ejecuta daemon-reload" [ -f "$cf/state/reloaded" ]
check "versión 0.2.0-1: no habilita un timer que estaba deshabilitado" \
  [ ! -f "$cf/state/enabled" ]
check "versión 0.2.0-1: no reinicia un timer que estaba inactivo" \
  [ ! -f "$cf/state/restarted" ]

# --- 10. Caso G: FragmentPath inesperado -> falla con error visible -----------
cg="$(setup_case bad-fragment)"
seed_legacy_home "$cg/home"
seed_package_files "$cg/sysroot"
rc=0
err="$(run_hook "$cg" MOCK_PKG_VERSION="0.1.2-1" MOCK_TIMER_ENABLED=1 MOCK_TIMER_ACTIVE=0 MOCK_FRAGMENT_OVERRIDE="/tmp/otro.unit" 2>&1)" || rc=$?
check "FragmentPath fuera de /usr/lib/systemd/user: falla con código != 0" [ "$rc" -ne 0 ]
check "FragmentPath fuera de /usr/lib/systemd/user: reporta error visible" \
  grep -Fq '/usr/lib/systemd/user/' <<<"$err"

# --- 11. Caso H: systemd --user caído -> aborta antes de borrar copias viejas -
ch="$(setup_case systemd-down)"
seed_legacy_home "$ch/home"
seed_package_files "$ch/sysroot"
rc=0
err="$(run_hook "$ch" MOCK_PKG_VERSION="0.1.2-1" MOCK_SYSTEMD_DOWN=1 2>&1)" || rc=$?
check "systemd --user no disponible: falla con código != 0" [ "$rc" -ne 0 ]
check "systemd --user no disponible: reporta error visible" \
  grep -Fq 'systemd --user no está disponible' <<<"$err"
check "systemd --user no disponible: conserva copias viejas para reintento" \
  assert_legacy_intact "$ch/home"

printf '\n%d passed, %d failed\n' "$PASS_COUNT" "$FAIL_COUNT"
[ "$FAIL_COUNT" -eq 0 ]
