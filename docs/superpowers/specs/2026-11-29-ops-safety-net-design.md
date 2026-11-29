# Ops safety net: Bale alerts and off-box backups

Date: 2026-11-29 · Status: approved in conversation · Related: #20

## Why

filetransfer.ir v0.1.5 now takes real money (prepaid plans, card-to-card). Today:

- nothing tells the owner when the site is down, the disk is filling, or the nightly backup failed;
- the nightly Postgres dumps (`backup.sh`, 03:45, 14 days) live on the same box, so losing the VM
  or its disk loses the backups too;
- no restore has ever been tested.

Goal: the owner hears about trouble before customers do, and the database survives the loss of the box.

## Goals

1. Alerts to the owner's phone through **Bale** (free, reachable from inside Iran, Telegram-like bot API).
2. Every nightly dump is also stored **off the box**, in a private Bale channel, encrypted.
3. A **restore test** proves the off-box copy can rebuild the database.
4. A **daily heartbeat** message: its absence is the signal that the box itself is dead (dead man's switch).

## Non-goals

- No external uptime service and no second watcher machine (owner decided: heartbeat is enough).
- No backup of uploaded files themselves: they live in Arvan Object Storage, not on the box.
- Abuse-disable command: separate PR.
- Arvan wallet-balance alert: only if Arvan exposes a balance API reachable with a key; otherwise
  out of this round (builder checks, reports, does not block on it).

## Anti-goals

- Plaintext customer data (phone numbers) leaving the box. The dump is encrypted before upload.
- Alert spam: a long outage must produce one "down" and one "recovered" message, not one every 5 minutes.
- A Bale outage breaking the local backup. The on-box dump stays primary; the Bale upload is best-effort
  and its failure is itself reported (or seen as a stale-backup alert).
- Secrets in the repo, in logs, or in chat.

## Constraints (from docs.bale.ai, read 2026-11-29)

- Base: `https://tapi.bale.ai/bot<token>/<method>`; `sendMessage` (`chat_id`, `text` ≤ 4096),
  `sendDocument` (multipart, field `document`, `caption`) up to **50 MB**.
- `getFile` downloads only up to **20 MB** (`https://tapi.bale.ai/file/bot<token>/<file_path>`, link valid 1 h).
  So uploads are split into **19 MB** chunks so every chunk can be fetched back.
- `file_id` is per-bot; file retention on Bale is undocumented, so we also keep the on-box 14 days.
- Rate limits are undocumented numerically; a few messages a day is far below any plausible limit.
- The box runs Debian-family Linux with bash, curl, openssl, cron; `jq` may be absent (don't depend on it,
  or install it in bootstrap).

## Approaches considered

| Approach | Trade-off | Verdict |
|---|---|---|
| Kavenegar SMS alerts + Arvan bucket for backups | Works in Iran; SMS costs per message, backup in the same provider as the box | Rejected: costs money, same-provider risk |
| External uptime checker (outside Iran) emailing the owner | Sees a dead box; may be geo-blocked, email unreliable for the owner | Rejected by owner |
| **Bale bot for alerts, heartbeat and backup chunks** | Free, reachable; the box can't report its own death → heartbeat covers it | **Chosen** |

## Design

All new scripts live in `deploy/filetransfer/`, are installed to `/opt/filetransfer/` by `bootstrap.sh`
(idempotent, like `backup.sh` today), and read secrets from a new **`/opt/filetransfer/ops.env`** (mode 600,
separate from `app.env` so the app containers never see them):

```
BALE_BOT_TOKEN=...
BALE_CHAT_ID=...          # private channel (bot is admin) or the owner's private chat
BACKUP_PASSPHRASE=...     # also stored in the owner's password manager; restore needs it
FT_PUBLIC_URL=https://filetransfer.ir
```

1. **`bale.sh`** — tiny shared helper (sourced): `bale_msg "<text>"` and `bale_doc <file> "<caption>"`,
   `curl --max-time`, checks `"ok":true`, never echoes the token. Message text prefixed `[filetransfer]`.
2. **`ft-watch`** — cron every 5 min. Checks:
   - `$FT_PUBLIC_URL/version.json` answers 200 through public DNS/TLS;
   - `$FT_PUBLIC_URL/api/v1/auth/me` returns the API's 401;
   - containers `ft-postgres ft-redis ft-api ft-web` are `healthy`;
   - root disk < 80 %;
   - newest `pg-*.sql.gz` younger than 26 h.
   Each check's state (ok/fail) is kept in `/var/lib/ft-watch/<check>`; a message is sent only on a
   state change (`DOWN: …` / `RECOVERED: …`). Requires two consecutive failures before DOWN to avoid
   flapping on a deploy restart.
   `ft-watch heartbeat` — cron daily 09:00 Tehran: one message with version, disk %, last backup age and
   size, open failures. Missing heartbeat = box (or its network) is dead.
3. **`backup.sh`** (extended) — after the existing verified dump: if `ops.env` exists, encrypt
   (`openssl enc -aes-256-cbc -pbkdf2 -iter 200000 -salt -pass env:BACKUP_PASSPHRASE`), `split -b 19m`,
   upload chunks with caption `pg-<ts> part i/n sha256=<sum of the whole .enc>`. Any upload failure →
   `bale_msg "backup upload FAILED"` and non-zero exit, but the local dump is kept. Without `ops.env` it
   behaves exactly as today (so deploys never depend on Bale).
4. **`restore-test`** — monthly cron (and runnable by hand). Re-downloads the latest backup's chunks
   **from Bale** (`getFile` by the `file_id`s recorded at upload time in `/opt/filetransfer/backups/pg-<ts>.bale`),
   reassembles, checks sha256, decrypts, loads into a throwaway `postgres:18-alpine` container on an
   isolated network, compares row counts of `users`, `files`, `shares` and the plans tables against the counts
   `backup.sh` recorded in the same `.bale` manifest at dump time (the live DB has moved on since), removes the container, reports PASS/FAIL to Bale.
5. **Owner setup** (manual, documented in the PR): create the bot with Bale's BotFather, create a private
   channel, add the bot as admin, get the chat id, generate a passphrase, write `ops.env` on the box via a
   hidden-input pipe (never in chat), save the passphrase in the password manager.

## Testing

- Scripts are bash; tests are bash scripts under `deploy/filetransfer/tests/` runnable on the Mac with a
  fake Bale (a `BALE_API` override pointing at a local stub that records requests): state-change logic of
  `ft-watch`, chunking + sha + encrypt/decrypt round-trip, `backup.sh` unchanged without `ops.env`.
- Live verification after deploy: trigger `ft-watch` with a forced failure, run `backup.sh` and
  `restore-test` once by hand, see all three in the Bale channel.

## Left to the builder

- Exact cron times beyond those above, log file names, message wording (Persian or English: English for
  now, short).
- Whether `jq` is installed by bootstrap or responses are parsed with `grep`.
- Arvan balance API investigation (report findings; implement only if trivial).
