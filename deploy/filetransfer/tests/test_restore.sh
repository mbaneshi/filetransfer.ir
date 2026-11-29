# shellcheck shell=bash disable=SC2016  # single-quoted fixtures are meant literally
# shellcheck source=fixtures.sh
source "$TESTS_DIR/fixtures.sh"

# A real backup run produces encrypted chunks; serve them back through getFile + download.
restore_env() {
  backup_env; run_backup || fail "fixture backup failed: $(cat "$SANDBOX/backup.log")"
  mkdir -p "$SHIM_DIR/files/u"
  for u in "$SHIM_DIR"/uploads/*; do
    k=$(basename "$u"); cp "$u" "$SHIM_DIR/files/u/$k"
    canned getFile "{\"ok\":true,\"result\":{\"file_id\":\"F$((10#$k))\",\"file_path\":\"u/$k\"}}" "$((10#$k))"
  done
  : > "$SHIM_LOG"
}
run_restore() { bash "$FT_SRC/restore-test" >> "$SANDBOX/restore.log" 2>&1; }

test_pass_when_counts_match() {
  restore_env; run_restore || fail "restore failed: $(cat "$SANDBOX/restore.log")"
  assert_contains "$SHIM_LOG" "restore-test PASS"; assert_contains "$SHIM_LOG" "users=2"
  cmp -s "$SHIM_DIR/restored.sql" "$SHIM_DIR/dump.sql" || fail "restored SQL differs from the dump"
  assert_contains "$SHIM_LOG" "docker run -d --name ft-restore-test --network none"
  assert_contains "$SHIM_LOG" "docker rm -fv ft-restore-test"
}

test_fail_on_sha_mismatch() {
  restore_env; printf 'X' >> "$SHIM_DIR/files/u/002"
  if run_restore; then fail "expected failure"; fi
  assert_contains "$SHIM_LOG" "restore-test FAIL"; assert_contains "$SHIM_LOG" "sha256"
}

test_fail_on_count_mismatch() {
  restore_env; m=$(ls "$FT_BACKUP_DIR"/pg-*.bale); sed -i.bak 's/^count_users=2$/count_users=99/' "$m"; rm -f "$m.bak"
  if run_restore; then fail "expected failure"; fi
  assert_contains "$SHIM_LOG" "restore-test FAIL"; assert_contains "$SHIM_LOG" "users"
}

test_no_manifest_reports_fail() {
  restore_env; rm -f "$FT_BACKUP_DIR"/pg-*.bale
  if run_restore; then fail "expected failure"; fi
  assert_contains "$SHIM_LOG" "restore-test FAIL"; assert_contains "$SHIM_LOG" "no complete"
}

test_incomplete_manifest_ignored() {
  restore_env; m=$(ls "$FT_BACKUP_DIR"/pg-*.bale); grep -v '^status=' "$m" > "$m.x"; mv "$m.x" "$m"
  if run_restore; then fail "expected failure"; fi
  assert_contains "$SHIM_LOG" "no complete"
}

test_container_removed_on_decrypt_failure() {
  restore_env; sed -i.bak 's/^BACKUP_PASSPHRASE=.*/BACKUP_PASSPHRASE=wrong/' "$FT_OPS_ENV"
  if run_restore; then fail "expected failure"; fi
  assert_contains "$SHIM_LOG" "restore-test FAIL"; assert_contains "$SHIM_LOG" "docker rm -fv ft-restore-test"
}

test_container_removed_on_load_failure() {
  restore_env
  printf 'case "$*" in "run "*) echo cafe;; *pg_isready*) exit 0;; "exec "*" -i "*) cat >/dev/null; exit 3;; esac\n' > "$SHIM_DIR/docker.sh"
  if run_restore; then fail "expected failure"; fi
  assert_contains "$SHIM_LOG" "restore-test FAIL"; assert_contains "$SHIM_LOG" "docker rm -fv ft-restore-test"
}

test_if_due_skips_other_times() {
  restore_env; FT_TEHRAN_NOW=1504 bash "$FT_SRC/restore-test" --if-due || fail "skip must exit 0"
  assert_eq "$(calls getFile)" 0
}

test_if_due_runs_on_the_first_at_four() {
  restore_env; FT_TEHRAN_NOW=0104 bash "$FT_SRC/restore-test" --if-due >> "$SANDBOX/restore.log" 2>&1 || fail "due run failed"
  assert_contains "$SHIM_LOG" "restore-test PASS"
}

test_cron_file() {
  c="$FT_SRC/cron.watch"
  grep -Eq '^\*/5 \* \* \* \* root /opt/filetransfer/ft-watch >> /var/log/ft-watch.log 2>&1$' "$c" || fail "ft-watch line"
  grep -Eq '^0 \* \* \* \* root /opt/filetransfer/restore-test --if-due >> /var/log/ft-restore-test.log 2>&1$' "$c" || fail "restore line"
  [ "$(grep -cv '^\(#\|$\|[A-Z_]*=\)' "$c")" = 2 ] || fail "unexpected cron lines"
}

test_container_removed_with_its_volume() {
  restore_env; run_restore || fail "restore failed"
  assert_contains "$SHIM_LOG" "docker rm -fv ft-restore-test"
}

test_temp_files_on_backup_disk_not_tmp() {
  restore_env
  printf 'case "$*" in "run "*) find "$FT_BACKUP_DIR" -maxdepth 1 -name ".restore-*" > "$SHIM_DIR/tmpseen";; esac\n' >> "$SHIM_DIR/docker.sh"
  run_restore || fail "restore failed"
  [ -s "$SHIM_DIR/tmpseen" ] || fail "restore temp dir is not under the backup dir"
  [ -z "$(find "$FT_BACKUP_DIR" -maxdepth 1 -name '.restore-*')" ] || fail "temp dir left behind"
}
