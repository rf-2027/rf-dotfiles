#!/usr/bin/env bash
# ==============================================================================
# test-kaku-board-sync.sh — Pruebas de aceptación para rf-kaku-board-sync
# (comando de respaldo horario del tablero KakuBoard con guardas).
#
# Autocontenido en directorios temporales: nunca toca /z/kaku-board,
# /z/kaku-board-sync ni el $HOME real.
# ==============================================================================
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
SYNC_BIN="$REPO_ROOT/dot_local/bin/executable_rf-kaku-board-sync"

PASS_COUNT=0
FAIL_COUNT=0
pass() { PASS_COUNT=$((PASS_COUNT + 1)); printf '  [PASS] %s\n' "$1"; }
fail() { FAIL_COUNT=$((FAIL_COUNT + 1)); printf '  [FAIL] %s\n' "$1" >&2; }
check() { local d="$1"; shift; if "$@"; then pass "$d"; else fail "$d"; fi; }

for tool in bash git make sqlite3 flock; do
  command -v "$tool" >/dev/null || { echo "falta $tool" >&2; exit 1; }
done

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

# --- 1. Guardas estáticas y --help --------------------------------------------
check_no_home_paths() { [[ -f "$SYNC_BIN" ]] && ! grep -Fq '/home/' "$SYNC_BIN"; }
check_help_long() { "$SYNC_BIN" --help | grep -qi 'rf-kaku-board-sync'; }
check_help_short() { "$SYNC_BIN" -h >/dev/null; }
check_no_forbidden_make() {
  [[ -f "$SYNC_BIN" ]] &&
    ! grep -Ev '^[[:space:]]*#' "$SYNC_BIN" | grep -Eq '(MAKE_BIN|make)[[:space:]].*\b(diff|bajar|sync)\b'
}

check "executable_rf-kaku-board-sync existe y es ejecutable" [ -x "$SYNC_BIN" ]
check "sin rutas /home/<user> codificadas" check_no_home_paths
check "pasa bash -n" bash -n "$SYNC_BIN"
if command -v shellcheck >/dev/null 2>&1; then
  check "pasa shellcheck" shellcheck "$SYNC_BIN"
fi
check "--help sale con 0 y muestra uso" check_help_long
check "-h sale con 0" check_help_short
check "nunca invoca make diff, make bajar ni make sync" check_no_forbidden_make

# --- Entorno aislado para pruebas de comportamiento ---------------------------
TEST_HOME="$WORK/home"
TEST_GITCONFIG="$WORK/gitconfig"
FAKE_BIN="$WORK/fakebin"
mkdir -p "$TEST_HOME" "$FAKE_BIN"

cat > "$TEST_GITCONFIG" <<'EOF'
[user]
	name = Roberto Flores
	email = test@example.com
[commit]
	gpgsign = false
[init]
	defaultBranch = main
EOF

# Notificador falso: registra cada invocación exitosa como una línea en FAKE_NOTIFY_LOG
cat > "$FAKE_BIN/notify-send" <<'EOF'
#!/usr/bin/env bash
if [[ "${FAKE_NOTIFY_RC:-0}" -ne 0 ]]; then
  exit "${FAKE_NOTIFY_RC}"
fi
printf '%s\n' "$*" >> "${FAKE_NOTIFY_LOG:?}"
EOF
chmod +x "$FAKE_BIN/notify-send"

# Makefile compatible con el contrato real `subir` de kaku-board-data
write_contract_makefile() {
  local dest="$1"
  cat > "$dest/Makefile" <<'EOF'
SHELL := /usr/bin/env bash
STORE   ?= /z/kaku-board/OpenBoard.sqlite
DUMP    ?= board.sql
SQLITE3 ?= sqlite3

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

git_iso() {
  GIT_CONFIG_GLOBAL="$TEST_GITCONFIG" GIT_CONFIG_NOSYSTEM=1 HOME="$TEST_HOME" git "$@"
}

setup_case() {
  local dir="$WORK/case-$1"
  mkdir -p "$dir/store" "$dir/state" "$dir/runtime"
  : > "$dir/notify.log"

  git_iso init --quiet --bare -b main "$dir/remote.git"
  git_iso clone --quiet "$dir/remote.git" "$dir/clone" 2>/dev/null
  git_iso -C "$dir/clone" checkout --quiet -b main 2>/dev/null || true

  sqlite3 "$dir/store/OpenBoard.sqlite" \
    "PRAGMA journal_mode=WAL; CREATE TABLE tasks(id INTEGER PRIMARY KEY, title TEXT NOT NULL); INSERT INTO tasks(title) VALUES ('Inicial'); PRAGMA user_version=7;" >/dev/null

  write_contract_makefile "$dir/clone"
  {
    sqlite3 -cmd ".timeout 5000" "$dir/store/OpenBoard.sqlite" ".dump"
    printf 'PRAGMA user_version=%s;\n' "$(sqlite3 -cmd ".timeout 5000" "$dir/store/OpenBoard.sqlite" "PRAGMA user_version;")"
  } > "$dir/clone/board.sql"

  git_iso -C "$dir/clone" add Makefile board.sql
  git_iso -C "$dir/clone" commit --quiet -m "init board"
  git_iso -C "$dir/clone" push --quiet -u origin main

  git_iso clone --quiet "$dir/remote.git" "$dir/peer"
  printf '%s\n' "$dir"
}

run_sync() {
  local dir="$1"
  shift
  env \
    HOME="$TEST_HOME" \
    GIT_CONFIG_GLOBAL="$TEST_GITCONFIG" \
    GIT_CONFIG_NOSYSTEM=1 \
    XDG_RUNTIME_DIR="$dir/runtime" \
    FAKE_NOTIFY_LOG="$dir/notify.log" \
    RF_KAKU_BOARD_STORE="$dir/store/OpenBoard.sqlite" \
    RF_KAKU_BOARD_SYNC_DIR="$dir/clone" \
    RF_KAKU_BOARD_REPO_URL="$dir/remote.git" \
    RF_KAKU_BOARD_STATE_DIR="$dir/state" \
    RF_KAKU_BOARD_LOCK="$dir/runtime/rf-kaku-board-sync.lock" \
    RF_KAKU_BOARD_NOTIFY="$FAKE_BIN/notify-send" \
    "$@" \
    "$SYNC_BIN"
}

remote_head() { git_iso --git-dir="$1/remote.git" rev-parse refs/heads/main; }
remote_count() { git_iso --git-dir="$1/remote.git" rev-list --count refs/heads/main; }
notify_count() { wc -l < "$1/notify.log" | tr -d ' '; }
file_sha() { sha256sum "$1" | awk '{print $1}'; }
remote_board_has() { git_iso --git-dir="$1/remote.git" show refs/heads/main:board.sql | grep -Fq "$2"; }

# --- 2. Sin cambios -----------------------------------------------------------
C_NOOP="$(setup_case noop)"
head_before="$(remote_head "$C_NOOP")"
rc=0
run_sync "$C_NOOP" >/dev/null 2>&1 || rc=$?
check "sin cambios: sale con 0" [ "$rc" -eq 0 ]
check "sin cambios: no crea commit ni push en remoto" [ "$(remote_head "$C_NOOP")" = "$head_before" ]
check "sin cambios: no emite notificación" [ "$(notify_count "$C_NOOP")" -eq 0 ]

# --- 3. Con cambios -----------------------------------------------------------
C_CHANGE="$(setup_case change)"
head_before="$(remote_head "$C_CHANGE")"
sqlite3 "$C_CHANGE/store/OpenBoard.sqlite" "INSERT INTO tasks(title) VALUES ('Nueva tarea');"
rc=0
run_sync "$C_CHANGE" >/dev/null 2>&1 || rc=$?
check "con cambios: sale con 0" [ "$rc" -eq 0 ]
check "con cambios: crea un commit nuevo en remoto" [ "$(remote_head "$C_CHANGE")" != "$head_before" ]
check "con cambios: remoto contiene el nuevo registro en board.sql" remote_board_has "$C_CHANGE" "Nueva tarea"
check "con cambios: no emite notificación" [ "$(notify_count "$C_CHANGE")" -eq 0 ]

# --- 3b. Store faltante -------------------------------------------------------
C_NOSTORE="$(setup_case nostore)"
rm -f "$C_NOSTORE/store/OpenBoard.sqlite"
rc=0
run_sync "$C_NOSTORE" >/dev/null 2>&1 || rc=$?
check "store faltante: sale distinto de 0" [ "$rc" -ne 0 ]
check "store faltante: emite notificación" [ "$(notify_count "$C_NOSTORE")" -eq 1 ]

# --- 3c. Commit local pendiente de push (tras fallo transitorio previo) -------
C_STRANDED="$(setup_case stranded)"
sqlite3 "$C_STRANDED/store/OpenBoard.sqlite" "INSERT INTO tasks(title) VALUES ('Pendiente de push');"
{
  sqlite3 -cmd ".timeout 5000" "$C_STRANDED/store/OpenBoard.sqlite" ".dump"
  printf 'PRAGMA user_version=%s;\n' "$(sqlite3 -cmd ".timeout 5000" "$C_STRANDED/store/OpenBoard.sqlite" "PRAGMA user_version;")"
} > "$C_STRANDED/clone/board.sql"
git_iso -C "$C_STRANDED/clone" add board.sql
git_iso -C "$C_STRANDED/clone" commit --quiet -m "sync: commit local sin push"
printf '%s' 'subir-failed' > "$C_STRANDED/state/last-alert"
stranded_local_head="$(git_iso -C "$C_STRANDED/clone" rev-parse HEAD)"
rc=0
run_sync "$C_STRANDED" >/dev/null 2>&1 || rc=$?
check "commit local pendiente: sale con 0 y empuja sin perder el respaldo" [ "$rc" -eq 0 ]
check "commit local pendiente: remoto alcanza el HEAD local" [ "$(remote_head "$C_STRANDED")" = "$stranded_local_head" ]
check "commit local pendiente: remoto contiene el cambio pendiente" remote_board_has "$C_STRANDED" "Pendiente de push"
check "commit local pendiente: limpia la alerta previa tras empujar" [ ! -e "$C_STRANDED/state/last-alert" ]

# --- 4. Origin adelante -------------------------------------------------------
C_AHEAD="$(setup_case ahead)"
printf '%s\n' '-- cambio remoto' >> "$C_AHEAD/peer/board.sql"
git_iso -C "$C_AHEAD/peer" add board.sql
git_iso -C "$C_AHEAD/peer" commit --quiet -m "remote update"
git_iso -C "$C_AHEAD/peer" push --quiet
sqlite3 "$C_AHEAD/store/OpenBoard.sqlite" "INSERT INTO tasks(title) VALUES ('Cambio local');"
r_head_before="$(remote_head "$C_AHEAD")"
c_head_before="$(git_iso -C "$C_AHEAD/clone" rev-parse HEAD)"
board_hash_before="$(file_sha "$C_AHEAD/clone/board.sql")"
rc=0
run_sync "$C_AHEAD" >/dev/null 2>&1 || rc=$?
check "origin adelante: sale distinto de 0" [ "$rc" -ne 0 ]
check "origin adelante: no altera HEAD remoto" [ "$(remote_head "$C_AHEAD")" = "$r_head_before" ]
check "origin adelante: no altera HEAD del clon local" [ "$(git_iso -C "$C_AHEAD/clone" rev-parse HEAD)" = "$c_head_before" ]
check "origin adelante: no toca board.sql del clon local" [ "$(file_sha "$C_AHEAD/clone/board.sql")" = "$board_hash_before" ]
check "origin adelante: emite notificación" [ "$(notify_count "$C_AHEAD")" -eq 1 ]

# --- 5. Clon a medias (rebase, stash, board.sql sin commitear) ----------------
# 5a. Rebase en curso
C_REBASE="$(setup_case rebase)"
mkdir -p "$C_REBASE/clone/.git/rebase-merge"
sqlite3 "$C_REBASE/store/OpenBoard.sqlite" "INSERT INTO tasks(title) VALUES ('Con rebase');"
r_head_before="$(remote_head "$C_REBASE")"
c_head_before="$(git_iso -C "$C_REBASE/clone" rev-parse HEAD)"
rc=0
run_sync "$C_REBASE" >/dev/null 2>&1 || rc=$?
check_rebase_untouched() {
  [[ "$(remote_head "$C_REBASE")" == "$r_head_before" ]] &&
    [[ "$(git_iso -C "$C_REBASE/clone" rev-parse HEAD)" == "$c_head_before" ]] &&
    [[ -d "$C_REBASE/clone/.git/rebase-merge" ]]
}
check "clon a medias (rebase): sale distinto de 0" [ "$rc" -ne 0 ]
check "clon a medias (rebase): no toca remoto ni clon" check_rebase_untouched
check "clon a medias (rebase): emite notificación" [ "$(notify_count "$C_REBASE")" -eq 1 ]

# 5b. Stash pendiente
C_STASH="$(setup_case stash)"
printf '%s\n' '-- borrador en stash' >> "$C_STASH/clone/board.sql"
git_iso -C "$C_STASH/clone" stash push --quiet -m "wip"
sqlite3 "$C_STASH/store/OpenBoard.sqlite" "INSERT INTO tasks(title) VALUES ('Con stash');"
r_head_before="$(remote_head "$C_STASH")"
rc=0
run_sync "$C_STASH" >/dev/null 2>&1 || rc=$?
check_stash_untouched() {
  [[ "$(remote_head "$C_STASH")" == "$r_head_before" ]] &&
    [[ -n "$(git_iso -C "$C_STASH/clone" stash list)" ]]
}
check "clon a medias (stash): sale distinto de 0" [ "$rc" -ne 0 ]
check "clon a medias (stash): no toca remoto y conserva el stash" check_stash_untouched
check "clon a medias (stash): emite notificación" [ "$(notify_count "$C_STASH")" -eq 1 ]

# 5c. board.sql modificado sin commitear
C_DIRTY="$(setup_case dirty)"
printf '%s\n' '-- cambio manual sin commitear' >> "$C_DIRTY/clone/board.sql"
board_hash_before="$(file_sha "$C_DIRTY/clone/board.sql")"
sqlite3 "$C_DIRTY/store/OpenBoard.sqlite" "INSERT INTO tasks(title) VALUES ('Con dirty');"
r_head_before="$(remote_head "$C_DIRTY")"
rc=0
run_sync "$C_DIRTY" >/dev/null 2>&1 || rc=$?
check_dirty_untouched() {
  [[ "$(remote_head "$C_DIRTY")" == "$r_head_before" ]] &&
    [[ "$(file_sha "$C_DIRTY/clone/board.sql")" == "$board_hash_before" ]]
}
check "clon a medias (board.sql sucio): sale distinto de 0" [ "$rc" -ne 0 ]
check "clon a medias (board.sql sucio): no toca remoto ni pisa board.sql" check_dirty_untouched
check "clon a medias (board.sql sucio): emite notificación" [ "$(notify_count "$C_DIRTY")" -eq 1 ]

# --- 6. Base corrupta ---------------------------------------------------------
C_CORRUPT="$(setup_case corrupt)"
rm -f "$C_CORRUPT/store/OpenBoard.sqlite-wal" "$C_CORRUPT/store/OpenBoard.sqlite-shm"
printf 'archivo corrupto no es sqlite\n' > "$C_CORRUPT/store/OpenBoard.sqlite"
r_head_before="$(remote_head "$C_CORRUPT")"
board_hash_before="$(file_sha "$C_CORRUPT/clone/board.sql")"
rc=0
corrupt_out="$(run_sync "$C_CORRUPT" 2>&1)" || rc=$?
check_corrupt_untouched() {
  [[ "$(remote_head "$C_CORRUPT")" == "$r_head_before" ]] &&
    [[ "$(file_sha "$C_CORRUPT/clone/board.sql")" == "$board_hash_before" ]]
}
check "base corrupta: sale distinto de 0" [ "$rc" -ne 0 ]
check "base corrupta: detecta fallo de integrity_check" grep -qi 'integrity_check\|integridad' <<<"$corrupt_out"
check "base corrupta: no empuja ni altera remoto ni clon" check_corrupt_untouched
check "base corrupta: emite notificación" [ "$(notify_count "$C_CORRUPT")" -eq 1 ]

# --- 7. Clon faltante (auto-clonación) ----------------------------------------
C_NOCLONE="$(setup_case noclone)"
sqlite3 "$C_NOCLONE/store/OpenBoard.sqlite" "INSERT INTO tasks(title) VALUES ('Desde clon auto');"
r_head_before="$(remote_head "$C_NOCLONE")"
auto_clone="$C_NOCLONE/nested/auto-clone"
rc=0
run_sync "$C_NOCLONE" RF_KAKU_BOARD_SYNC_DIR="$auto_clone" >/dev/null 2>&1 || rc=$?
check_noclone_pushed() {
  [[ "$(remote_head "$C_NOCLONE")" != "$r_head_before" ]] &&
    remote_board_has "$C_NOCLONE" "Desde clon auto"
}
check "clon faltante: clona automáticamente y sale con 0" [ "$rc" -eq 0 ]
check "clon faltante: creó el repositorio git en destino" [ -d "$auto_clone/.git" ]
check "clon faltante: sincronizó cambios hacia remoto" check_noclone_pushed
check "clon faltante: no emite notificación" [ "$(notify_count "$C_NOCLONE")" -eq 0 ]

# --- 8. Lock exclusivo (dos corridas simultáneas) -----------------------------
C_LOCK="$(setup_case lock)"
sqlite3 "$C_LOCK/store/OpenBoard.sqlite" "INSERT INTO tasks(title) VALUES ('Con lock');"
commits_before="$(remote_count "$C_LOCK")"
: > "$C_LOCK/make-calls.log"

cat > "$C_LOCK/slow-make" <<'EOF'
#!/usr/bin/env bash
printf 'make-call\n' >> "${SLOW_MAKE_LOG:?}"
if [[ ! -f "${SLOW_MAKE_ENTERED:?}" ]]; then
  : > "$SLOW_MAKE_ENTERED"
  for _ in $(seq 1 100); do
    [[ -f "${SLOW_MAKE_RELEASE:?}" ]] && break
    sleep 0.05
  done
fi
exec make "$@"
EOF
chmod +x "$C_LOCK/slow-make"

run_sync "$C_LOCK" \
  RF_KAKU_BOARD_MAKE="$C_LOCK/slow-make" \
  SLOW_MAKE_LOG="$C_LOCK/make-calls.log" \
  SLOW_MAKE_ENTERED="$C_LOCK/entered" \
  SLOW_MAKE_RELEASE="$C_LOCK/release" >/dev/null 2>&1 &
pid1=$!

for _ in $(seq 1 100); do
  [[ -f "$C_LOCK/entered" ]] && break
  sleep 0.05
done

rc2=0
run_sync "$C_LOCK" \
  RF_KAKU_BOARD_MAKE="$C_LOCK/slow-make" \
  SLOW_MAKE_LOG="$C_LOCK/make-calls.log" \
  SLOW_MAKE_ENTERED="$C_LOCK/entered" \
  SLOW_MAKE_RELEASE="$C_LOCK/release" >/dev/null 2>&1 || rc2=$?

: > "$C_LOCK/release"
rc1=0
wait "$pid1" || rc1=$?

make_calls="$(wc -l < "$C_LOCK/make-calls.log" | tr -d ' ')"
commits_after="$(remote_count "$C_LOCK")"
check "lock: primera corrida sale con 0" [ "$rc1" -eq 0 ]
check "lock: segunda corrida simultánea sale con 0 sin error" [ "$rc2" -eq 0 ]
check "lock: solo una corrida avanza (make invocado 1 vez)" [ "$make_calls" -eq 1 ]
check "lock: solo se crea 1 commit en remoto" [ "$commits_after" -eq $((commits_before + 1)) ]
check "lock: no emite notificación" [ "$(notify_count "$C_LOCK")" -eq 0 ]

# --- 9. Aviso deduplicado y recuperación tras corrida sana --------------------
C_DEDUP="$(setup_case dedup)"
printf '%s\n' '-- sucio 1' >> "$C_DEDUP/clone/board.sql"
rc=0; run_sync "$C_DEDUP" >/dev/null 2>&1 || rc=$?
check "aviso deduplicado: primer fallo sale distinto de 0" [ "$rc" -ne 0 ]
check "aviso deduplicado: primer fallo notifica 1 vez" [ "$(notify_count "$C_DEDUP")" -eq 1 ]

rc=0; run_sync "$C_DEDUP" >/dev/null 2>&1 || rc=$?
check "aviso deduplicado: segundo fallo igual sale distinto de 0" [ "$rc" -ne 0 ]
check "aviso deduplicado: segundo fallo igual no repite notificación" [ "$(notify_count "$C_DEDUP")" -eq 1 ]

git_iso -C "$C_DEDUP/clone" checkout -- board.sql
rc=0; run_sync "$C_DEDUP" >/dev/null 2>&1 || rc=$?
check "aviso deduplicado: tras resolver, corrida sana sale con 0" [ "$rc" -eq 0 ]
check "aviso deduplicado: corrida sana no agrega notificación" [ "$(notify_count "$C_DEDUP")" -eq 1 ]

printf '%s\n' '-- sucio 2' >> "$C_DEDUP/clone/board.sql"
rc=0; run_sync "$C_DEDUP" >/dev/null 2>&1 || rc=$?
check "aviso deduplicado: al reaparecer el problema vuelve a fallar" [ "$rc" -ne 0 ]
check "aviso deduplicado: al reaparecer el problema vuelve a notificar (total=2)" [ "$(notify_count "$C_DEDUP")" -eq 2 ]

# 9b. Aviso no entregado (ej. linger sin daemon de notificaciones) no debe silenciar futuros avisos
C_LINGER_ALERT="$(setup_case linger-alert)"
printf '%s\n' '-- sucio sin daemon' >> "$C_LINGER_ALERT/clone/board.sql"
rc=0; run_sync "$C_LINGER_ALERT" FAKE_NOTIFY_RC=1 >/dev/null 2>&1 || rc=$?
check "aviso bajo linger: fallo con notify-send no disponible sale distinto de 0" [ "$rc" -ne 0 ]
check "aviso bajo linger: no registra entrega fallida" [ "$(notify_count "$C_LINGER_ALERT")" -eq 0 ]
rc=0; run_sync "$C_LINGER_ALERT" FAKE_NOTIFY_RC=0 >/dev/null 2>&1 || rc=$?
check "aviso bajo linger: cuando el daemon vuelve, sí entrega la notificación" [ "$(notify_count "$C_LINGER_ALERT")" -eq 1 ]
rc=0; run_sync "$C_LINGER_ALERT" FAKE_NOTIFY_RC=0 >/dev/null 2>&1 || rc=$?
check "aviso bajo linger: tras entrega exitosa sí deduplica" [ "$(notify_count "$C_LINGER_ALERT")" -eq 1 ]

# --- 10. Sin prompts (git y ssh sin terminal) ---------------------------------
C_SSH="$(setup_case ssh)"
mkdir -p "$C_SSH/sshbin"
: > "$C_SSH/ssh.log"
cat > "$C_SSH/sshbin/ssh" <<'EOF'
#!/usr/bin/env bash
{
  printf 'GIT_TERMINAL_PROMPT=%s\n' "${GIT_TERMINAL_PROMPT:-}"
  printf 'GIT_ASKPASS=%s\n' "${GIT_ASKPASS:-}"
  printf 'SSH_ASKPASS=%s\n' "${SSH_ASKPASS:-}"
  printf 'SSH_ASKPASS_REQUIRE=%s\n' "${SSH_ASKPASS_REQUIRE:-}"
  printf 'GCM_INTERACTIVE=%s\n' "${GCM_INTERACTIVE:-}"
  printf 'ARGS=%s\n' "$*"
} >> "${FAKE_SSH_LOG:?}"
exit 255
EOF
chmod +x "$C_SSH/sshbin/ssh"
git_iso -C "$C_SSH/clone" remote set-url origin "ssh://git@invalid.example.test/robert-flo/kaku-board-data.git"

rc=0
timeout 10 env \
  HOME="$TEST_HOME" \
  GIT_CONFIG_GLOBAL="$TEST_GITCONFIG" \
  GIT_CONFIG_NOSYSTEM=1 \
  XDG_RUNTIME_DIR="$C_SSH/runtime" \
  PATH="$C_SSH/sshbin:$PATH" \
  FAKE_SSH_LOG="$C_SSH/ssh.log" \
  FAKE_NOTIFY_LOG="$C_SSH/notify.log" \
  RF_KAKU_BOARD_STORE="$C_SSH/store/OpenBoard.sqlite" \
  RF_KAKU_BOARD_SYNC_DIR="$C_SSH/clone" \
  RF_KAKU_BOARD_REPO_URL="ssh://git@invalid.example.test/robert-flo/kaku-board-data.git" \
  RF_KAKU_BOARD_STATE_DIR="$C_SSH/state" \
  RF_KAKU_BOARD_LOCK="$C_SSH/runtime/rf-kaku-board-sync.lock" \
  RF_KAKU_BOARD_NOTIFY="$FAKE_BIN/notify-send" \
  "$SYNC_BIN" </dev/null >/dev/null 2>&1 || rc=$?

check_ssh_fast_fail() { [[ "$rc" -ne 0 && "$rc" -ne 124 ]]; }
check_ssh_no_askpass() {
  grep -Fxq 'SSH_ASKPASS_REQUIRE=never' "$C_SSH/ssh.log" &&
    grep -Fxq 'GCM_INTERACTIVE=never' "$C_SSH/ssh.log"
}
check "sin prompts: falla rápido sin colgarse (rc!=0 y rc!=124)" check_ssh_fast_fail
check "sin prompts: exporta GIT_TERMINAL_PROMPT=0" grep -Fxq 'GIT_TERMINAL_PROMPT=0' "$C_SSH/ssh.log"
check "sin prompts: pasa BatchMode=yes a ssh" grep -Fq 'BatchMode=yes' "$C_SSH/ssh.log"
check "sin prompts: desactiva askpass y GCM interactivo" check_ssh_no_askpass
check "sin prompts: emite notificación tras fallar fetch" [ "$(notify_count "$C_SSH")" -eq 1 ]

# --- 11. Notificador ausente no rompe el script -------------------------------
C_NONOTIFY="$(setup_case nonotify)"
rm -f "$C_NONOTIFY/store/OpenBoard.sqlite"
rc=0
nonotify_err="$(run_sync "$C_NONOTIFY" RF_KAKU_BOARD_NOTIFY="/nonexistent/notify-send" 2>&1)" || rc=$?
check_nonotify_clean() { [[ "$rc" -eq 1 ]] && ! grep -qi 'notify-send' <<<"$nonotify_err"; }
check "notificador ausente: sale con 1 limpio sin error de notify-send" check_nonotify_clean

printf '\n%d passed, %d failed\n' "$PASS_COUNT" "$FAIL_COUNT"
[ "$FAIL_COUNT" -eq 0 ]
