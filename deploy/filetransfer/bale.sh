# shellcheck shell=bash
# Bale bot helper for filetransfer.ir ops scripts. Source it; needs BALE_BOT_TOKEN and BALE_CHAT_ID.
#   bale_msg <text>             send a message
#   bale_doc <file> <caption>   upload a file, print its file_id
#   bale_fetch <file_id> <out>  download a file the bot uploaded (Bale serves bots at most 20 MB)
# The token is in every URL, so URLs go to curl on stdin (-K -), never on the command line,
# and curl's own error output is dropped: some curl errors repeat the URL.
BALE_API="${BALE_API:-https://tapi.bale.ai}"

_bale_curl() { # <url-path> <timeout> [curl args...]: prints the body, returns curl's exit code
  local path="$1" timeout="$2"; shift 2
  printf 'url = "%s/%s"\n' "$BALE_API" "$path" | curl -sS --max-time "$timeout" -K - "$@" 2>/dev/null
}

_bale_ok() { # <method> <body>: 0 when Bale said ok, else prints why on stderr
  if printf '%s' "$2" | grep -Eq '"ok": *true'; then return 0; fi
  local why; why=$(printf '%s' "$2" | sed -n 's/.*"description": *"\([^"]*\)".*/\1/p')
  echo "bale: $1 rejected: ${why:-no ok in reply}" >&2
  return 1
}

bale_msg() {
  local body
  body=$(_bale_curl "bot$BALE_BOT_TOKEN/sendMessage" 60 \
    --data-urlencode "chat_id=$BALE_CHAT_ID" --data-urlencode "text=[filetransfer] $1") \
    || { echo "bale: sendMessage failed (network or timeout)" >&2; return 1; }
  _bale_ok sendMessage "$body"
}

bale_doc() {
  local body id
  body=$(_bale_curl "bot$BALE_BOT_TOKEN/sendDocument" 300 \
    --form-string "chat_id=$BALE_CHAT_ID" --form-string "caption=[filetransfer] $2" -F "document=@$1") \
    || { echo "bale: sendDocument failed (network or timeout)" >&2; return 1; }
  _bale_ok sendDocument "$body" || return 1
  id=$(printf '%s' "$body" | sed -n 's/.*"document": *{[^}]*"file_id": *"\([^"]*\)".*/\1/p')
  [ -n "$id" ] || { echo "bale: sendDocument reply has no document file_id" >&2; return 1; }
  printf '%s\n' "$id"
}

bale_fetch() {
  local body fpath
  body=$(_bale_curl "bot$BALE_BOT_TOKEN/getFile" 60 --data-urlencode "file_id=$1") \
    || { echo "bale: getFile failed (network or timeout)" >&2; return 1; }
  _bale_ok getFile "$body" || return 1
  fpath=$(printf '%s' "$body" | sed -n 's/.*"file_path": *"\([^"]*\)".*/\1/p')
  [ -n "$fpath" ] || { echo "bale: getFile reply has no file_path" >&2; return 1; }
  _bale_curl "file/bot$BALE_BOT_TOKEN/$fpath" 300 -f -o "$2" \
    || { rm -f "$2"; echo "bale: download of $1 failed" >&2; return 1; }
}

load_ops_env() { # <file>: export the ops keys from KEY=VALUE lines; never executes the file
  local f="$1" k v
  [ -f "$f" ] || { echo "ops: $f missing" >&2; return 1; }
  if grep -Eq '^[A-Z_]+=.*CHANGE_ME' "$f"; then echo "ops: $f still has CHANGE_ME placeholders" >&2; return 1; fi
  while IFS= read -r line || [ -n "$line" ]; do
    k="${line%%=*}"; v="${line#*=}"
    case "$k" in BALE_BOT_TOKEN|BALE_CHAT_ID|BACKUP_PASSPHRASE|FT_PUBLIC_URL) export "$k=$v" ;; esac
  done < "$f"
  [ -n "${BALE_BOT_TOKEN:-}" ] && [ -n "${BALE_CHAT_ID:-}" ] || { echo "ops: $f lacks BALE_BOT_TOKEN or BALE_CHAT_ID" >&2; return 1; }
}

# Tehran wall-clock time, whatever the box's timezone: Iran has kept UTC+03:30 all year since 2022,
# and a POSIX TZ string needs no tzdata. Usage: tehran_time %H%M
tehran_time() { TZ=IRST-3:30 date "+$1"; }
