# shellcheck shell=bash disable=SC2016  # single-quoted fixtures are meant literally
# Shared fixtures: a fake Postgres dump, ops.env and a docker shim that plays pg_dump and a restore target.
PHONE="+989120000042"
backup_env() {
  export FT_BACKUP_DIR="$SANDBOX/backups" FT_OPS_ENV="$SANDBOX/ops.env" FT_CHUNK_SIZE=1k
  mkdir -p "$FT_BACKUP_DIR"
  printf 'BALE_BOT_TOKEN=%s\nBALE_CHAT_ID=-1001\nBACKUP_PASSPHRASE=s3cret pass+/=\nFT_PUBLIC_URL=https://ft.test\n' "$BALE_BOT_TOKEN" > "$FT_OPS_ENV"
  {
    echo "COPY public.users (id, phone) FROM stdin;"; printf '1\t%s\n2\t+989120000043\n' "$PHONE"; echo '\.'
    echo "COPY public.files (id) FROM stdin;"; echo a; echo b; echo c; echo '\.'
    echo "COPY public.shares (id) FROM stdin;"; echo '\.'
    head -c 6000 /dev/urandom | od -An -tx1 | sed 's/^/-- /'   # incompressible padding: several 1k chunks
    echo "-- PostgreSQL database dump complete"
  } > "$SHIM_DIR/dump.sql"
  cat > "$SHIM_DIR/docker.sh" <<'SH'
# pg_dump serves the fixture; the restore container stores what psql is fed and counts COPY rows in it.
case "$*" in
  *pg_dump*) cat "$SHIM_DIR/dump.sql" ;;
  "run "*) echo cafe ;;
  *pg_isready*) exit 0 ;;
  "exec "*" -i "*) cat > "$SHIM_DIR/restored.sql" ;;
  *"select count(*)"*)
    t=$(printf '%s' "$*" | sed -n 's/.*public\."\([A-Za-z0-9_]*\)".*/\1/p')
    awk -v t="$t" '$0 ~ "^COPY public\\." t " " {on=1; next} on && $0 == "\\." {on=0} on {n++} END {print n+0}' "$SHIM_DIR/restored.sql" ;;
esac
SH
  for i in $(seq 1 40); do canned sendDocument "{\"ok\":true,\"result\":{\"document\":{\"file_id\":\"F$i\"}}}" "$i"; done
  canned sendMessage '{"ok":true}'
}
run_backup() { bash "$FT_SRC/backup.sh" >> "$SANDBOX/backup.log" 2>&1; }
# shellcheck disable=SC2012
manifest() { ls "$FT_BACKUP_DIR"/pg-*.bale 2>/dev/null | head -n 1; }

