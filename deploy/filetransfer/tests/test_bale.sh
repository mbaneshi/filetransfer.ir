# shellcheck shell=bash
# shellcheck source=/dev/null
load_bale() { source "$FT_SRC/bale.sh"; }

test_msg_ok() {
  load_bale; canned sendMessage '{"ok":true,"result":{}}'
  bale_msg "hello" || fail "bale_msg returned non-zero"
  assert_contains "$SHIM_LOG" "curl sendMessage"
  assert_contains "$SHIM_LOG" "chat_id=-1001"
  assert_contains "$SHIM_LOG" "[filetransfer] hello"
}

test_msg_fail_hides_token() {
  load_bale; canned_exit sendMessage 7
  if bale_msg "x" > "$SANDBOX/out" 2>&1; then fail "expected failure"; fi
  assert_absent "$SANDBOX/out" "$BALE_BOT_TOKEN"
  [ -s "$SANDBOX/out" ] || fail "no error message"
}

test_msg_rejected_returns_1() {
  load_bale; canned sendMessage '{"ok":false,"error_code":400,"description":"chat not found"}'
  if bale_msg "x" 2> "$SANDBOX/err"; then fail "expected failure"; fi
  assert_contains "$SANDBOX/err" "chat not found"
}

test_doc_returns_file_id() {
  load_bale; echo data > "$SANDBOX/f"
  canned sendDocument '{"ok":true,"result":{"message_id":5,"document":{"file_id":"F1","file_name":"f"}}}'
  id=$(bale_doc "$SANDBOX/f" "cap") || fail "bale_doc failed"
  assert_eq "$id" "F1"
  assert_contains "$SHIM_DIR/uploads/001" "data"
}

test_fetch_downloads() {
  load_bale; mkdir -p "$SHIM_DIR/files/p"; echo payload > "$SHIM_DIR/files/p/x"
  canned getFile '{"ok":true,"result":{"file_id":"F1","file_path":"p/x"}}'
  bale_fetch F1 "$SANDBOX/got" || fail "bale_fetch failed"
  assert_eq "$(cat "$SANDBOX/got")" "payload"
}

test_fetch_missing_file_fails() {
  load_bale; canned getFile '{"ok":true,"result":{"file_id":"F1","file_path":"p/none"}}'
  if bale_fetch F1 "$SANDBOX/got" 2>/dev/null; then fail "expected failure"; fi
}
