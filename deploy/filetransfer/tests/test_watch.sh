# shellcheck shell=bash disable=SC2016  # single-quoted fixtures are meant literally
# ft-watch tests. Defaults: everything healthy; each test breaks one thing.
watch_env() {
  printf 'BALE_BOT_TOKEN=%s\nBALE_CHAT_ID=-1001\nBACKUP_PASSPHRASE=pw\nFT_PUBLIC_URL=https://ft.test\n' "$BALE_BOT_TOKEN" > "$SANDBOX/ops.env"
  export FT_TEHRAN_NOW=1200 FT_OPS_ENV="$SANDBOX/ops.env" FT_STATE_DIR="$SANDBOX/state" FT_BACKUP_DIR="$SANDBOX/backups"
  mkdir -p "$FT_BACKUP_DIR"; echo dump > "$FT_BACKUP_DIR/pg-20261129-034500.sql.gz"
  printf "parts=1\nstatus=complete\n" > "$FT_BACKUP_DIR/pg-20261129-034500.bale"
  canned version.json '{"version": "0.1.5", "commit": "abc"}'
  canned me '{"error":"unauthenticated"}'; echo 401 > "$SHIM_DIR/curl.me.code"
  canned sendMessage '{"ok":true}'
  printf 'Filesystem 1024-blocks Used Available Capacity Mounted on\n/dev/vda1 100 40 60 40%% /\n' > "$SHIM_DIR/df"
  printf 'case "$1" in inspect) echo healthy;; esac\n' > "$SHIM_DIR/docker.sh"
}
run_watch() { bash "$FT_SRC/ft-watch" "$@" >> "$SANDBOX/watch.log" 2>&1; }
web_down() { echo 502 > "$SHIM_DIR/curl.version.json.code"; }
web_up() { rm -f "$SHIM_DIR/curl.version.json.code"; }

test_all_ok_sends_nothing() { watch_env; run_watch; run_watch; assert_eq "$(calls sendMessage)" 0; }

test_first_failure_silent() { watch_env; web_down; run_watch; assert_eq "$(calls sendMessage)" 0; }

test_second_failure_alerts_once() {
  watch_env; web_down; run_watch; run_watch; run_watch
  assert_eq "$(calls sendMessage)" 1
  assert_contains "$SHIM_LOG" "DOWN: web"
}

test_recovery_message() {
  watch_env; web_down; run_watch; run_watch; web_up; run_watch; run_watch
  assert_eq "$(calls sendMessage)" 2
  assert_contains "$SHIM_LOG" "RECOVERED: web"
}

test_single_blip_no_alert() { watch_env; web_down; run_watch; web_up; run_watch; assert_eq "$(calls sendMessage)" 0; }

test_bale_down_retries() {
  watch_env; web_down; run_watch
  canned_exit sendMessage 7; run_watch          # alert due, Bale unreachable
  rm -f "$SHIM_DIR/curl.sendMessage.exit"; run_watch
  assert_eq "$(grep -c 'DOWN: web' "$SHIM_LOG")" 2   # the failed attempt and the retry
}

test_api_must_be_the_401() { watch_env; echo 500 > "$SHIM_DIR/curl.me.code"; run_watch; run_watch; assert_contains "$SHIM_LOG" "DOWN: api"; }

test_unhealthy_container() {
  watch_env; printf 'case "$1" in inspect) [ "${@: -1}" = ft-api ] && echo unhealthy || echo healthy;; esac\n' > "$SHIM_DIR/docker.sh"
  run_watch; run_watch
  assert_contains "$SHIM_LOG" "DOWN: containers"; assert_contains "$SHIM_LOG" "ft-api=unhealthy"
}

test_disk_full() {
  watch_env; printf 'Filesystem 1024-blocks Used Available Capacity Mounted on\n/dev/vda1 100 85 15 85%% /\n' > "$SHIM_DIR/df"
  run_watch; run_watch; assert_contains "$SHIM_LOG" "DOWN: disk"
}

test_incomplete_offbox_copy_alerts() {
  watch_env; printf 'parts=1\n' > "$FT_BACKUP_DIR/pg-20261129-034500.bale"; run_watch; run_watch
  assert_contains "$SHIM_LOG" "no complete off-box copy"
}

test_stale_backup() {
  watch_env; touch -t 202001010000 "$FT_BACKUP_DIR/pg-20261129-034500.sql.gz"
  run_watch; run_watch; assert_contains "$SHIM_LOG" "DOWN: backup"
}

test_no_ops_env_is_quiet() {
  watch_env; rm "$FT_OPS_ENV"; web_down; run_watch; run_watch
  assert_eq "$(calls sendMessage)" 0; assert_contains "$SANDBOX/watch.log" "ops.env"
}

test_heartbeat_healthy() {
  watch_env; run_watch heartbeat
  assert_eq "$(calls sendMessage)" 1
  assert_contains "$SHIM_LOG" "OK heartbeat"; assert_contains "$SHIM_LOG" "v0.1.5"; assert_contains "$SHIM_LOG" "disk 40%"
  assert_contains "$SHIM_LOG" "failing: none"
}

test_heartbeat_lists_failures() {
  watch_env; web_down; run_watch heartbeat
  assert_contains "$SHIM_LOG" "failing: web"
}

test_heartbeat_sent_in_the_0900_window() {
  watch_env; FT_TEHRAN_NOW=0902 run_watch
  assert_eq "$(calls sendMessage)" 1; assert_contains "$SHIM_LOG" "OK heartbeat"
}

test_no_heartbeat_outside_window() { watch_env; FT_TEHRAN_NOW=0905 run_watch; FT_TEHRAN_NOW=0859 run_watch; assert_eq "$(calls sendMessage)" 0; }

test_tehran_clock_is_utc_plus_0330() {
  # shellcheck source=/dev/null
  source "$FT_SRC/bale.sh"
  assert_eq "$(tehran_time %H%M 2>/dev/null)" "$(TZ=UTC date -d "@$(( $(date +%s) + 12600 ))" +%H%M 2>/dev/null || TZ=UTC date -r "$(( $(date +%s) + 12600 ))" +%H%M)"
}

test_heartbeat_window_read_before_slow_checks() {
  watch_env
  # the clock is 09:04 when the run starts; checks take so long it is 09:05 afterwards
  printf '#!/usr/bin/env bash\ngrep -q "^curl " "$SHIM_LOG" && echo 0905 || echo 0904\n' > "$SHIM_DIR/clock"; chmod +x "$SHIM_DIR/clock"
  unset FT_TEHRAN_NOW; FT_TEHRAN_CLOCK="$SHIM_DIR/clock" run_watch
  assert_contains "$SHIM_LOG" "OK heartbeat"
}

test_stale_offbox_copy_alerts() {
  watch_env; rm "$FT_BACKUP_DIR"/pg-*.bale; run_watch; run_watch
  assert_contains "$SHIM_LOG" "DOWN: backup"; assert_contains "$SHIM_LOG" "off-box"
}

test_fresh_offbox_copy_is_ok() {
  watch_env
  run_watch; run_watch; assert_eq "$(calls sendMessage)" 0
}
