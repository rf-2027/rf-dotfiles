#!/usr/bin/env bash
# Helpers de prueba: esquema OpenBoard en singular (project/task/lane/label).
# Sourcear desde test-kaku-board-*.sh. No ejecutar.

kaku_fixture_root() {
  local here
  here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
  printf '%s' "$(cd "$here/.." && pwd)/fixtures"
}

KAKU_OPENBOARD_SCHEMA="${KAKU_OPENBOARD_SCHEMA:-$(kaku_fixture_root)/openboard-min.sql}"
KAKU_STATS_BIN="${KAKU_STATS_BIN:-}"

kaku_init_store() {
  local db="$1" uv="${2:-7}"
  mkdir -p "$(dirname "$db")"
  rm -f "$db" "${db}-wal" "${db}-shm"
  sqlite3 -bail "$db" <"$KAKU_OPENBOARD_SCHEMA"
  sqlite3 "$db" "PRAGMA journal_mode=WAL; PRAGMA user_version=${uv};" >/dev/null
}

kaku_seed_named() {
  local db="$1" project_name="$2" task_title="$3"
  sqlite3 "$db" "
    INSERT INTO project(id, name, notes, archived, sort_order, created_at, key)
      VALUES ('p1', '${project_name}', '', 0, 0, 0, 'P1');
    INSERT INTO lane(id, project_id, name, sort_order) VALUES ('l1', 'p1', 'Todo', 0);
    INSERT INTO label(id, name, color) VALUES ('lb1', 'bug', '#ff0000');
    INSERT INTO task(id, project_id, lane_id, title, description, sort_order)
      VALUES ('t1', 'p1', 'l1', '${task_title}', '', 1);
  "
}

kaku_seed_demo() { kaku_seed_named "$1" "Demo" "Demo task"; }
kaku_seed_p1() { kaku_seed_named "$1" "P1" "Inicial"; }

kaku_insert_task() {
  local db="$1" id="$2" title="$3" sort="${4:-0}"
  sqlite3 "$db" "INSERT INTO task(id, project_id, lane_id, title, sort_order) VALUES ('${id}', 'p1', 'l1', '${title}', ${sort});"
}

kaku_dump_sql() {
  local db="$1" dest="$2"
  {
    sqlite3 -cmd ".timeout 5000" "$db" ".dump"
    printf 'PRAGMA user_version=%s;\n' "$(sqlite3 -cmd ".timeout 5000" "$db" "PRAGMA user_version;")"
  } >"$dest"
}

# Makefile de clon de prueba: replica las guardas de kaku-board-data#10
# (ALLOW_DROP=1, SNAPSHOT_DIR, LARGE_DROP, snapshot junto al STORE si no hay dir).
kaku_write_contract_makefile() {
  local dest="$1"
  cat >"$dest/Makefile" <<'EOF'
SHELL := /usr/bin/env bash
STORE   ?= /z/kaku-board/OpenBoard.sqlite
DUMP    ?= board.sql
SQLITE3 ?= sqlite3
ALLOW_DROP ?= 0
SNAPSHOT_DIR ?=
FAKE_SUBIR_FAIL ?= 0

DUMP_STORE = ( $(SQLITE3) -cmd ".timeout 5000" "$(STORE)" ".dump" && \
	printf 'PRAGMA user_version=%s;\n' "$$($(SQLITE3) -cmd ".timeout 5000" "$(STORE)" "PRAGMA user_version;")" )

.PHONY: subir diff bajar sync
subir:
	@set -euo pipefail; \
	if [ ! -f "$(STORE)" ]; then printf "ERROR: No existe STORE\n" >&2; exit 1; fi; \
	integrity="$$($(SQLITE3) -cmd ".timeout 5000" "$(STORE)" "PRAGMA integrity_check;")"; \
	if [ "$$integrity" != "ok" ]; then printf "ERROR: integrity_check=%s\n" "$$integrity" >&2; exit 1; fi; \
	uv="$$($(SQLITE3) -cmd ".timeout 5000" "$(STORE)" "PRAGMA user_version;")"; \
	if [ "$$uv" = "0" ]; then printf "ERROR: user_version=0\n" >&2; exit 1; fi; \
	snapdir="$(SNAPSHOT_DIR)"; \
	if [ -z "$$snapdir" ]; then snapdir="$$(dirname "$(STORE)")/.snapshots"; fi; \
	mkdir -p "$$snapdir"; \
	$(SQLITE3) "$(STORE)" ".backup '$$snapdir/OpenBoard-make-$$(date +%Y%m%d-%H%M%S).sqlite'" >/dev/null; \
	local_t="$$($(SQLITE3) "$(STORE)" "SELECT COUNT(*) FROM task;" 2>/dev/null || echo 0)"; \
	head_t=0; \
	if [ -f "$(DUMP)" ]; then \
	  _td="$$(mktemp)"; \
	  if $(SQLITE3) -bail "$$_td" < "$(DUMP)" >/dev/null 2>&1; then \
	    head_t="$$($(SQLITE3) "$$_td" "SELECT COUNT(*) FROM task;" 2>/dev/null || echo 0)"; \
	  fi; \
	  rm -f "$$_td"; \
	fi; \
	if [ "$$head_t" -gt 0 ] && [ "$$((local_t * 100))" -lt "$$((head_t * 50))" ] && [ "$(ALLOW_DROP)" != "1" ]; then \
	  printf "ERROR: LARGE_DROP: las tareas caen de %s a %s. Reintentá con ALLOW_DROP=1.\n" "$$head_t" "$$local_t" >&2; \
	  exit 1; \
	fi; \
	if [ "$(FAKE_SUBIR_FAIL)" = "1" ]; then printf "ERROR: FAKE_SUBIR_FAIL\n" >&2; exit 1; fi; \
	tmp="$$(mktemp "$(CURDIR)/.board.sql.XXXXXX.tmp")"; \
	trap 'rm -f "$$tmp"' EXIT; \
	$(DUMP_STORE) > "$$tmp"; \
	if [ ! -s "$$tmp" ] || ! grep -q '^COMMIT;' "$$tmp"; then exit 1; fi; \
	mv -f "$$tmp" "$(DUMP)"; \
	if [ -z "$$(git status --porcelain -- "$(DUMP)")" ]; then exit 0; fi; \
	git add -- "$(DUMP)"; \
	git commit --quiet -m "sync: actualizar $(DUMP)"; \
	git push --quiet; \
	printf "OK: %s actualizado y sincronizado.\n" "$(DUMP)"

diff bajar sync:
	@printf "ERROR: target prohibido $@ invocado\n" >&2; exit 99
EOF
}
