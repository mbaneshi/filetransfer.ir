#!/usr/bin/env bash
# Postgres dump for filetransfer.ir. Runs before every deploy and nightly from /etc/cron.d. Keeps 14 days.
# A dump only counts once pg_dump says it finished; a failed dump must never be mistaken for a backup.
# Off-box copy: when /opt/filetransfer/ops.env is filled in, the finished dump is also encrypted, split into
# chunks Bale can serve back (<20 MB) and uploaded to the ops Bale chat, with a manifest pg-<ts>.bale recording
# the file_ids, the sha256 of the encrypted file and the dump's row counts (restore-test checks against them).
# FT_OFFBOX=0 (used by ft-deploy) keeps it local. The local dump stays primary: an off-box failure is reported and exits 1, but never removes it.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
D="${FT_BACKUP_DIR:-/opt/filetransfer/backups}"; T=$(date +%Y%m%d-%H%M%S)
OPS_ENV="${FT_OPS_ENV:-/opt/filetransfer/ops.env}"
NAME="pg-$T"
PART="$D/$NAME.sql.gz.part"; TMP="$D/.tmp-$T"; MAN="$D/$NAME.bale"
trap 'rm -rf "$PART" "$TMP" "$MAN.part"' EXIT
docker exec ft-postgres pg_dump -U filetransfer --clean --if-exists filetransfer | gzip -9 > "$PART"
gunzip -c "$PART" | tail -n 5 | grep -q "PostgreSQL database dump complete" || { echo "backup FAILED: dump is incomplete" >&2; exit 1; }
mv "$PART" "$D/$NAME.sql.gz"
chmod 600 "$D"/pg-*.sql.gz
find "$D" -type f \( -name "pg-*.sql.gz" -o -name "pg-*.bale" \) -mtime +14 -delete
echo "backup ok $T: $(find "$D" -name 'pg-*.sql.gz' | wc -l | tr -d ' ') dumps, $(du -sh "$D" | cut -f1)"

if [ "${FT_OFFBOX:-1}" = 0 ]; then echo "off-box copy skipped: FT_OFFBOX=0"; exit 0; fi
[ -f "$HERE/bale.sh" ] || { echo "off-box copy skipped: $HERE/bale.sh is not installed"; exit 0; }
# shellcheck source=bale.sh
. "$HERE/bale.sh"
if ! load_ops_env "$OPS_ENV" 2>/dev/null; then
  echo "off-box copy skipped: $OPS_ENV missing or not filled in"
  exit 0
fi

offbox_fail() { echo "backup upload FAILED $NAME: $1" >&2; bale_msg "backup upload FAILED $NAME: $1" || true; exit 1; }
[ -n "${BACKUP_PASSPHRASE:-}" ] || offbox_fail "BACKUP_PASSPHRASE is not set in $OPS_ENV"

mkdir -m 700 "$TMP"
openssl enc -aes-256-cbc -pbkdf2 -iter 200000 -salt -pass env:BACKUP_PASSPHRASE \
  -in "$D/$NAME.sql.gz" -out "$TMP/$NAME.enc" || offbox_fail "encryption failed"
SUM=$(openssl dgst -sha256 -r "$TMP/$NAME.enc" | cut -d' ' -f1)
(cd "$TMP" && split -b "${FT_CHUNK_SIZE:-19m}" -a 3 "$NAME.enc" "$NAME.enc.") || offbox_fail "split failed"
rm -f "$TMP/$NAME.enc"
CHUNKS=("$TMP/$NAME.enc."*)
N=${#CHUNKS[@]}

{
  echo "sha256=$SUM"
  echo "parts=$N"
  # Row counts per table, read from the dump's own COPY blocks: the same snapshot the dump holds.
  gunzip -c "$D/$NAME.sql.gz" | awk '
    /^COPY public\.[A-Za-z0-9_]+ / { t = substr($2, 8); n = 0; next }
    t != "" && $0 == "\\." { print "count_" t "=" n; t = ""; next }
    t != "" { n++ }'
} > "$MAN.part"
chmod 600 "$MAN.part"

i=0
for c in "${CHUNKS[@]}"; do
  i=$((i + 1))
  id=$(bale_doc "$c" "$NAME part $i/$N sha256=$SUM") || offbox_fail "part $i/$N did not upload"
  echo "part$i=$id" >> "$MAN.part"
done
echo "status=complete" >> "$MAN.part"
mv "$MAN.part" "$MAN"
echo "off-box copy ok $NAME: $N parts"
bale_msg "backup ok $NAME: $(du -h "$D/$NAME.sql.gz" | cut -f1), $N parts" || true
