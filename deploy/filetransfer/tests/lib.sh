# shellcheck shell=bash
# Test helpers. Each test runs in its own subshell inside a fresh sandbox.
TESTS_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
export FT_SRC; FT_SRC="$(cd "$TESTS_DIR/.." && pwd)"

setup_sandbox() {
  SANDBOX="$(mktemp -d)"
  export SHIM_DIR="$SANDBOX/shim" SHIM_LOG="$SANDBOX/shim.log"
  mkdir -p "$SHIM_DIR/uploads" "$SHIM_DIR/files"
  : > "$SHIM_LOG"
  export PATH="$TESTS_DIR/bin:$PATH"
  export BALE_API="https://bale.test" BALE_BOT_TOKEN="123456:SECRET-TOKEN-xyz" BALE_CHAT_ID="-1001"
  # shellcheck disable=SC2064
  trap "rm -rf '$SANDBOX'" EXIT
}

# canned <key> <body> [n]: response of the shimmed curl for URL key (nth call if n given)
canned() { if [ -n "${3:-}" ]; then printf '%s' "$2" > "$SHIM_DIR/curl.$1.$3"; else printf '%s' "$2" > "$SHIM_DIR/curl.$1"; fi; }
# canned_exit <key> <code> [n]
canned_exit() { if [ -n "${3:-}" ]; then echo "$2" > "$SHIM_DIR/curl.$1.$3.exit"; else echo "$2" > "$SHIM_DIR/curl.$1.exit"; fi; }
calls() { grep -c "^curl $1 " "$SHIM_LOG" || true; }

fail() { echo "    assertion failed: $*" >&2; exit 1; }
assert_eq() { [ "$1" = "$2" ] || fail "${3:-} expected [$2] got [$1]"; }
assert_contains() { grep -qF -- "$2" "$1" || fail "$1 does not contain [$2]"; }
assert_absent() { ! grep -qF -- "$2" "$1" || fail "$1 contains [$2]"; }
