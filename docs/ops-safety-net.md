# Ops safety net: owner runbook

What runs on the box once this is set up, and what you do by hand. Design:
`docs/superpowers/specs/2026-11-29-ops-safety-net-design.md`.

## What you get in Bale

| Message | When | What to do |
|---|---|---|
| `OK heartbeat — v0.1.x, disk N%, last backup Nh …, failing: none` | every day ~09:00 Tehran | Nothing. **If it does not arrive, the box or its network is down**: check the site, then the Arvan panel. |
| `DOWN: web / api / containers / disk / backup — detail` | a check failed twice in a row (5 min apart) | Look now. One message per outage, not one every 5 minutes. |
| `RECOVERED: …` | that check is healthy again | Nothing. |
| `backup ok pg-…: size, N parts` + the encrypted parts | every night after 03:45 | Nothing. The parts are encrypted, so they are safe in the channel. |
| `backup upload FAILED pg-…` | the Bale upload failed | The local dump on the box is still fine. If it repeats, check Bale and `ops.env`. |
| `restore-test PASS / FAIL pg-…` | the 1st of each month ~04:00 Tehran | FAIL means the off-box backup could not rebuild the database: treat it as urgent. |

## One-time setup (about 10 minutes)

The scripts are installed by `ship.sh` on the next deploy. They stay silent until step 4 is done.

1. **Create the bot.** In Bale, open `@botfather`, create a bot, and copy its token. Treat it like a password.
2. **Create a private channel** (for example "filetransfer ops") and add the bot as an **admin** that can post.
   A private chat with the bot works too: open the bot and press Start.
3. **Find the chat id.** Post any message in the channel (or send the bot a message), then run this on your Mac:
   `curl -s "https://tapi.bale.ai/bot<TOKEN>/getUpdates"` and take the `chat` → `id` number
   (channels start with `-`).
4. **Write `ops.env` on the box.** Never paste the token or passphrase into chat.
   ```
   ssh -i ~/.ssh/id_ed25519_arvan_webcad root@85.198.52.103
   cd /opt/filetransfer && install -m 600 ops.env.example ops.env && nano ops.env
   ```
   Fill in `BALE_BOT_TOKEN`, `BALE_CHAT_ID`, and `BACKUP_PASSPHRASE` (make one with `openssl rand -base64 32`).
   **Save the passphrase in your password manager before closing the file.** Without it, nobody can
   decrypt the off-box backups, including you.
5. **First runs, by hand, on the box:**
   ```
   /opt/filetransfer/ft-watch heartbeat     # an OK heartbeat arrives in Bale
   /opt/filetransfer/backup.sh              # backup ok + the encrypted parts arrive
   /opt/filetransfer/restore-test           # restore-test PASS arrives (about a minute)
   ```
   If all three arrive, you're done. Do step 5 right after step 4: until a first off-box copy exists,
   ft-watch reports `DOWN: backup — no complete off-box copy`.

## Restoring the database for real

Only if the box's Postgres data is lost. On the (new) box, with the app stopped:

1. If a local dump survives in `/opt/filetransfer/backups/pg-*.sql.gz`, use the newest one and skip to step 4.
2. Otherwise, copy the newest `pg-*.bale` manifest from the old box if you can. If not, download every part
   of the newest backup from the Bale channel by hand (captions read `pg-<ts> part i/n`), in part order.
3. Join and decrypt the parts:
   `cat part1 part2 … > dump.enc && openssl dgst -sha256 -r dump.enc` (this must match the `sha256=` in the
   caption), then
   `openssl enc -d -aes-256-cbc -pbkdf2 -iter 200000 -in dump.enc -out dump.sql.gz` (it asks for the passphrase).
4. Load the dump: `gunzip -c dump.sql.gz | docker exec -i ft-postgres psql -U filetransfer -d filetransfer -v ON_ERROR_STOP=1`.
   The dump uses `--clean --if-exists`, so it replaces what is there.
5. Start the app and check the site.

## Notes

- **Deploys never depend on Bale.** The pre-deploy dump stays local (`FT_OFFBOX=0`). Only the nightly run
  goes off-box.
- **Uploaded files are not in these backups.** They live in Arvan Object Storage, not on the box.
- **Bale limits:** bots can upload 50 MB but download only 20 MB, so backups go up in 19 MB parts. Bale does
  not document how long it keeps files, so the box also keeps 14 days of dumps.
- **Arvan wallet balance:** no public ArvanCloud API for the account balance was found (2026-11-29), so
  there is no low-balance alert. Keep the Arvan panel's own low-credit notifications switched on.
- After a restore test, `docker volume ls` should show no leftover anonymous volume.
- Logs on the box: `/var/log/ft-watch.log`, `/var/log/ft-restore-test.log`, `/var/log/ft-backup.log`.
- Check state lives in `/var/lib/ft-watch/` (one file per check). Deleting it resets the alerts.
