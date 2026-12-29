#!/usr/bin/env bash
# ==============================================================================
# scripts/migrate-rf-stack-update.sh
#
# Retira de un home existente las copias heredadas de rf-stack-update y sus
# unidades de usuario, únicamente después de verificar que el paquete
# rf-stack-update (>= min_version) y sus archivos de sistema están presentes.
#
# - Todos los nombres y rutas se leen de un archivo JSON configurable
#   (.chezmoidata/rf-stack-update-migration.json).
# - Fail-fast: si falta el paquete, la versión es anterior, falta algún archivo
#   del paquete o systemd --user falla, aborta con un mensaje claro sin tocar
#   las copias viejas para permitir reintentar en el próximo apply.
# - Nunca instala paquetes.
# - Idempotente: si no hay copias viejas, termina con 0 sin modificar nada.
# ==============================================================================
set -euo pipefail

CONFIG_FILE=""
HOME_DIR=""
SYSROOT="${RF_STACK_UPDATE_SYSROOT:-}"

PACKAGE_NAME=""
MIN_VERSION=""
PACKAGE_BINARY=""
PACKAGE_UNIT_DIR=""
SERVICE_UNIT=""
TIMER_UNIT=""
LEGACY_TIMER_WANT=""
LEGACY_FILES=()

PKG_SERVICE_UNIT=""
PKG_TIMER_UNIT=""
WAS_ENABLED=0
WAS_ACTIVE=0

log() {
  printf '==> [rf-stack-update-migrate] %s\n' "$*"
}

die() {
  printf '==> [rf-stack-update-migrate] ERROR: %s\n' "$*" >&2
  exit 1
}

usage() {
  cat <<'EOF'
Uso: migrate-rf-stack-update.sh --config <json> --home <dir> [--sysroot <dir>]
EOF
}

parse_args() {
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --config)
        [[ $# -ge 2 ]] || die "falta valor para --config"
        CONFIG_FILE="$2"
        shift 2
        ;;
      --home)
        [[ $# -ge 2 ]] || die "falta valor para --home"
        HOME_DIR="$2"
        shift 2
        ;;
      --sysroot)
        [[ $# -ge 2 ]] || die "falta valor para --sysroot"
        SYSROOT="$2"
        shift 2
        ;;
      -h|--help)
        usage
        exit 0
        ;;
      *)
        die "argumento no reconocido: $1"
        ;;
    esac
  done

  [[ -n "$CONFIG_FILE" ]] || die "falta --config"
  [[ -n "$HOME_DIR" ]] || die "falta --home"
  [[ -d "$HOME_DIR" ]] || die "el directorio home no existe: $HOME_DIR"
  SYSROOT="${SYSROOT%/}"
}

require_cmd() {
  local cmd="$1"
  command -v "$cmd" >/dev/null 2>&1 || die "comando requerido no disponible: $cmd"
}

load_config() {
  require_cmd jq
  [[ -f "$CONFIG_FILE" ]] || die "archivo de configuración no encontrado: $CONFIG_FILE"

  jq -e '.rf_stack_update_migration | type == "object"' "$CONFIG_FILE" >/dev/null 2>&1 \
    || die "configuración inválida en $CONFIG_FILE"

  PACKAGE_NAME="$(jq -er '.rf_stack_update_migration.package_name' "$CONFIG_FILE")" \
    || die "falta package_name en $CONFIG_FILE"
  MIN_VERSION="$(jq -er '.rf_stack_update_migration.min_version' "$CONFIG_FILE")" \
    || die "falta min_version en $CONFIG_FILE"
  PACKAGE_BINARY="$(jq -er '.rf_stack_update_migration.package_binary' "$CONFIG_FILE")" \
    || die "falta package_binary en $CONFIG_FILE"
  PACKAGE_UNIT_DIR="$(jq -er '.rf_stack_update_migration.package_unit_dir' "$CONFIG_FILE")" \
    || die "falta package_unit_dir en $CONFIG_FILE"
  SERVICE_UNIT="$(jq -er '.rf_stack_update_migration.service_unit' "$CONFIG_FILE")" \
    || die "falta service_unit en $CONFIG_FILE"
  TIMER_UNIT="$(jq -er '.rf_stack_update_migration.timer_unit' "$CONFIG_FILE")" \
    || die "falta timer_unit en $CONFIG_FILE"
  LEGACY_TIMER_WANT="$(jq -er '.rf_stack_update_migration.legacy_timer_want' "$CONFIG_FILE")" \
    || die "falta legacy_timer_want en $CONFIG_FILE"

  mapfile -t LEGACY_FILES < <(jq -er '.rf_stack_update_migration.legacy_files[]' "$CONFIG_FILE")
  [[ "${#LEGACY_FILES[@]}" -gt 0 ]] || die "legacy_files está vacío en $CONFIG_FILE"

  PACKAGE_UNIT_DIR="${PACKAGE_UNIT_DIR%/}"
  PKG_SERVICE_UNIT="${PACKAGE_UNIT_DIR}/${SERVICE_UNIT}"
  PKG_TIMER_UNIT="${PACKAGE_UNIT_DIR}/${TIMER_UNIT}"
}

is_legacy_timer_want() {
  local link_path="$1"
  local expected_pkg_target="$2"

  if [[ ! -e "$link_path" && ! -L "$link_path" ]]; then
    return 1
  fi

  if [[ -L "$link_path" ]]; then
    local target
    target="$(readlink -- "$link_path")"
    if [[ "$target" == "$expected_pkg_target" ]]; then
      return 1
    fi
  fi

  return 0
}

has_legacy_copies() {
  local rel full

  for rel in "${LEGACY_FILES[@]}"; do
    full="${HOME_DIR}/${rel}"
    if [[ -e "$full" || -L "$full" ]]; then
      return 0
    fi
  done

  if is_legacy_timer_want "${HOME_DIR}/${LEGACY_TIMER_WANT}" "$PKG_TIMER_UNIT"; then
    return 0
  fi

  return 1
}

verify_package_ready() {
  require_cmd pacman
  require_cmd vercmp

  local pkg_line installed_version cmp
  if ! pkg_line="$(pacman -Q "$PACKAGE_NAME" 2>/dev/null)"; then
    die "el paquete '$PACKAGE_NAME' (>= $MIN_VERSION) no está instalado; se conservan las copias locales para reintentar en el próximo apply"
  fi

  installed_version="${pkg_line#* }"
  if [[ -z "$installed_version" || "$installed_version" == "$pkg_line" ]]; then
    die "no se pudo interpretar la versión de '$PACKAGE_NAME' desde 'pacman -Q': $pkg_line"
  fi

  if ! cmp="$(vercmp "$installed_version" "$MIN_VERSION" 2>&1)"; then
    die "vercmp falló al comparar '$installed_version' con '$MIN_VERSION': $cmp"
  fi

  if [[ ! "$cmp" =~ ^-?[0-9]+$ ]] || (( cmp < 0 )); then
    die "el paquete '$PACKAGE_NAME' está en versión $installed_version y se requiere >= $MIN_VERSION; se conservan las copias locales para reintentar en el próximo apply"
  fi

  local host_binary="${SYSROOT}${PACKAGE_BINARY}"
  local host_service="${SYSROOT}${PKG_SERVICE_UNIT}"
  local host_timer="${SYSROOT}${PKG_TIMER_UNIT}"

  if [[ ! -x "$host_binary" || -d "$host_binary" ]]; then
    die "falta el binario ejecutable del paquete en $PACKAGE_BINARY; se conservan las copias locales"
  fi
  if [[ ! -f "$host_service" ]]; then
    die "falta la unidad del paquete $PKG_SERVICE_UNIT; se conservan las copias locales"
  fi
  if [[ ! -f "$host_timer" ]]; then
    die "falta la unidad del paquete $PKG_TIMER_UNIT; se conservan las copias locales"
  fi
}

verify_systemd_ready() {
  require_cmd systemctl

  local probe_err
  if ! probe_err="$(systemctl --user show -p FragmentPath --value "$TIMER_UNIT" 2>&1 >/dev/null)"; then
    die "systemd --user no está disponible (${probe_err:-sin detalle}); se conservan las copias locales para reintentar en el próximo apply"
  fi
}

capture_previous_timer_state() {
  local want_path="${HOME_DIR}/${LEGACY_TIMER_WANT}"
  local enabled_state=""

  WAS_ENABLED=0
  WAS_ACTIVE=0

  if is_legacy_timer_want "$want_path" "$PKG_TIMER_UNIT"; then
    WAS_ENABLED=1
  fi

  enabled_state="$(systemctl --user is-enabled "$TIMER_UNIT" 2>/dev/null || true)"
  case "$enabled_state" in
    enabled|enabled-runtime)
      WAS_ENABLED=1
      ;;
  esac

  if systemctl --user is-active --quiet "$TIMER_UNIT" 2>/dev/null; then
    WAS_ACTIVE=1
  fi
}

remove_legacy_copies() {
  local rel full

  for rel in "${LEGACY_FILES[@]}"; do
    full="${HOME_DIR}/${rel}"
    if [[ -e "$full" || -L "$full" ]]; then
      rm -f -- "$full"
      if [[ -e "$full" || -L "$full" ]]; then
        die "no se pudo eliminar la copia heredada: $full"
      fi
      log "retirado: $full"
    fi
  done

  local want_path="${HOME_DIR}/${LEGACY_TIMER_WANT}"
  if is_legacy_timer_want "$want_path" "$PKG_TIMER_UNIT"; then
    rm -f -- "$want_path"
    if [[ -e "$want_path" || -L "$want_path" ]]; then
      die "no se pudo eliminar el enlace heredado: $want_path"
    fi
    log "retirado enlace heredado: $want_path"
  fi
}

verify_unit_loaded_from_package() {
  local unit="$1"
  local expected_path="$2"
  local actual_path

  if ! actual_path="$(systemctl --user show -p FragmentPath --value "$unit" 2>&1)"; then
    die "no se pudo consultar FragmentPath de $unit en systemd --user: $actual_path"
  fi

  if [[ "$actual_path" != "$expected_path" ]]; then
    die "systemd --user cargó $unit desde '${actual_path:-<vacío>}' y se esperaba '$expected_path'"
  fi
}

reload_and_restore_systemd() {
  local out

  if ! out="$(systemctl --user daemon-reload 2>&1)"; then
    die "falló 'systemctl --user daemon-reload': $out"
  fi

  if (( WAS_ENABLED == 1 || WAS_ACTIVE == 1 )); then
    if ! out="$(systemctl --user enable --now "$TIMER_UNIT" 2>&1)"; then
      die "falló 'systemctl --user enable --now $TIMER_UNIT': $out"
    fi
    if (( WAS_ACTIVE == 1 )); then
      if ! out="$(systemctl --user restart "$TIMER_UNIT" 2>&1)"; then
        die "falló 'systemctl --user restart $TIMER_UNIT': $out"
      fi
    fi
    log "restablecido $TIMER_UNIT desde $PACKAGE_UNIT_DIR"
  fi

  verify_unit_loaded_from_package "$SERVICE_UNIT" "$PKG_SERVICE_UNIT"
  verify_unit_loaded_from_package "$TIMER_UNIT" "$PKG_TIMER_UNIT"
}

main() {
  parse_args "$@"
  load_config

  if ! has_legacy_copies; then
    exit 0
  fi

  verify_package_ready
  verify_systemd_ready
  capture_previous_timer_state
  remove_legacy_copies
  reload_and_restore_systemd

  log "migración completada hacia el paquete $PACKAGE_NAME ($PACKAGE_UNIT_DIR)"
}

main "$@"
