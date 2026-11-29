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
  assert_contains "$SHIM_LOG" "docker rm -f ft-restore-test"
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
  assert_contains "$SHIM_LOG" "restore-test FAIL"; assert_contains "$SHIM_LOG" "docker rm -f ft-restore-test"
}

test_container_removed_on_load_failure() {
  restore_env
  printf 'case "$*" in "run "*) echo cafe;; *pg_isready*) exit 0;; "exec "*" -i "*) cat >/dev/null; exit 3;; esac\n' > "$SHIM_DIR/docker.sh"
  if run_restore; then fail "expected failure"; fi
  assert_contains "$SHIM_LOG" "restore-test FAIL"; assert_contains "$SHIM_LOG" "docker rm -f ft-restore-test"
}
