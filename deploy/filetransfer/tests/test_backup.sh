# shellcheck shell=bash disable=SC2016  # single-quoted fixtures are meant literally
# shellcheck source=fixtures.sh
source "$TESTS_DIR/fixtures.sh"

test_no_ops_env_unchanged() {
  backup_env; rm "$FT_OPS_ENV"; run_backup || fail "backup failed"
  ls "$FT_BACKUP_DIR"/pg-*.sql.gz >/dev/null || fail "no local dump"
  assert_eq "$(calls sendDocument)" 0; assert_eq "$(manifest)" ""
}

test_placeholder_ops_env_skips() {
  backup_env; sed -i.bak 's/^BALE_CHAT_ID=.*/BALE_CHAT_ID=CHANGE_ME/' "$FT_OPS_ENV"
  run_backup || fail "backup failed"; assert_eq "$(calls sendDocument)" 0
  assert_contains "$SANDBOX/backup.log" "off-box copy skipped"
}

test_uploads_chunks_and_manifest() {
  backup_env; run_backup || fail "backup failed: $(cat "$SANDBOX/backup.log")"
  m=$(manifest); [ -n "$m" ] || fail "no manifest"
  n=$(calls sendDocument); [ "$n" -ge 3 ] || fail "only $n chunks"
  assert_contains "$m" "parts=$n"; assert_contains "$m" "part1=F1"; assert_contains "$m" "part$n=F$n"
  assert_contains "$m" "count_users=2"; assert_contains "$m" "count_files=3"; assert_contains "$m" "count_shares=0"
  assert_contains "$m" "status=complete"
  assert_eq "$(stat -c %a "$m" 2>/dev/null || stat -f %Lp "$m")" 600
  assert_contains "$SHIM_LOG" "part 1/$n sha256="
  assert_contains "$SHIM_LOG" "backup ok"
}

test_partial_upload_fails_safe() {
  backup_env; canned_exit sendDocument 7 2
  if run_backup; then fail "expected non-zero exit"; fi
  assert_eq "$(manifest)" ""
  ls "$FT_BACKUP_DIR"/pg-*.sql.gz >/dev/null || fail "local dump was removed"
  assert_contains "$SHIM_LOG" "backup upload FAILED"
  [ -z "$(find "$FT_BACKUP_DIR" -name '.tmp-*' -o -name '*.part')" ] || fail "temp files left behind"
}

test_encrypted_not_plaintext() {
  backup_env; run_backup || fail "backup failed"
  cat "$SHIM_DIR"/uploads/* > "$SANDBOX/all.enc"
  assert_absent "$SANDBOX/all.enc" "$PHONE"
  BACKUP_PASSPHRASE='s3cret pass+/=' openssl enc -d -aes-256-cbc -pbkdf2 -iter 200000 -pass env:BACKUP_PASSPHRASE \
    -in "$SANDBOX/all.enc" | gunzip -c > "$SANDBOX/round.sql" || fail "decrypt failed"
  cmp -s "$SANDBOX/round.sql" "$SHIM_DIR/dump.sql" || fail "round trip differs"
}

test_offbox_disabled_for_deploys() {
  backup_env; canned_exit sendDocument 7
  FT_OFFBOX=0 run_backup || fail "FT_OFFBOX=0 must not touch Bale"
  assert_eq "$(calls sendDocument)" 0
}

test_deploy_backup_is_local_only() { grep -q 'FT_OFFBOX=0 "$ROOT/backup.sh"' "$FT_SRC/ft-deploy" || fail "ft-deploy must run backup.sh with FT_OFFBOX=0"; }

test_missing_bale_sh_keeps_local_backup() {
  backup_env; mkdir -p "$SANDBOX/box"; cp "$FT_SRC/backup.sh" "$SANDBOX/box/"
  bash "$SANDBOX/box/backup.sh" >> "$SANDBOX/backup.log" 2>&1 || fail "backup without bale.sh failed: $(cat "$SANDBOX/backup.log")"
  FT_OFFBOX=0 bash "$SANDBOX/box/backup.sh" >> "$SANDBOX/backup.log" 2>&1 || fail "deploy backup without bale.sh failed"
}
