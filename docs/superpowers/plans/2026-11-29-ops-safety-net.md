# Ops Safety Net Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Bale alerts (state-change + daily heartbeat), encrypted off-box Postgres backups to a Bale channel, and a restore test that rebuilds the DB from Bale.

**Architecture:** Plain bash scripts in `deploy/filetransfer/`, installed to `/opt/filetransfer/` by `bootstrap.sh`, run by cron, secrets in `/opt/filetransfer/ops.env`. A sourced helper `bale.sh` is the only code that talks to Bale. Tests are bash, hermetic: `curl` and `docker` are replaced by PATH shims that record calls and return canned output.

**Tech Stack:** bash, curl, openssl, coreutils `split`, cron, Docker (`postgres:18-alpine`).

**Spec:** `docs/superpowers/specs/2026-11-29-ops-safety-net-design.md`

## Global Constraints

- Bale base URL `https://tapi.bale.ai/bot<token>/<method>`; file download `https://tapi.bale.ai/file/bot<token>/<file_path>`. Overridable as `BALE_API` (default `https://tapi.bale.ai`) for tests.
- `sendDocument` multipart field `document`, plus `chat_id`, `caption`. Chunk size **19m** (getFile limit is 20 MB).
- Encryption: `openssl enc -aes-256-cbc -pbkdf2 -iter 200000 -salt -pass env:BACKUP_PASSPHRASE` (decrypt adds `-d`).
- Secrets only in `/opt/filetransfer/ops.env` (mode 600): `BALE_BOT_TOKEN`, `BALE_CHAT_ID`, `BACKUP_PASSPHRASE`, `FT_PUBLIC_URL`. Never echo the token or passphrase; never pass them on a command line visible in `ps` (use `-pass env:` and curl `--config -` / `-K` from stdin for the URL with the token).
- Every message text starts `[filetransfer] `.
- `backup.sh` without `ops.env` behaves exactly as today. The local dump stays primary; a Bale failure never deletes it.
- Portability: scripts run on the Linux box, tests run on the Mac **and** in `debian:stable`. Use `openssl dgst -sha256 -r` (not `sha256sum`), `find -mmin` for ages (not `stat`/`date -d`), `split -b 19m -a 3 -d` is GNU; tests use `FT_CHUNK_SIZE` (default `19m`) and must pass with BSD `split` too (`split -b … -a 3` without `-d`, names `xaaa…`; sort lexically, so suffix style does not matter).
- `bash -n` and `shellcheck` (if installed) clean on every script.

## Review Focus

1. **Token leaks** — a failing curl must not print the URL containing the token into cron logs. Test: run `bale_msg` against a shim that fails, assert the token string is absent from stdout+stderr (Task 1).
2. **Flapping during deploy** — `ft-deploy` restarts containers for ~30 s; one failed check must not alert. Test: a single failure then success sends nothing (Task 2).
3. **Partial upload** — chunk 2 of 3 fails: manifest must not claim success, local dump kept, a FAILED message sent, exit ≠ 0. Test in Task 3.
4. **Backup older than retention on Bale / missing manifest** — `restore-test` with no `.bale` manifest reports FAIL with a clear reason instead of crashing. Test in Task 4.
5. **Throwaway Postgres left running** — restore-test must remove its container on any failure path (trap). Test asserts the docker shim saw `rm -f ft-restore-test` after a forced decrypt failure (Task 4).

---

### Task 1: Bale helper and test harness

**Files:**
- Create: `deploy/filetransfer/bale.sh`
- Create: `deploy/filetransfer/ops.env.example`
- Create: `deploy/filetransfer/tests/lib.sh`, `deploy/filetransfer/tests/bin/curl`, `deploy/filetransfer/tests/bin/docker`, `deploy/filetransfer/tests/run.sh`, `deploy/filetransfer/tests/test_bale.sh`

**Interfaces:**
- Produces (`bale.sh`, sourced; needs `BALE_BOT_TOKEN`, `BALE_CHAT_ID`, optional `BALE_API`):
  - `bale_msg <text>` → 0 on `"ok":true`, else 1 and a one-line error on stderr without the token.
  - `bale_doc <file> <caption>` → prints the uploaded `file_id` on stdout; 0/1 as above.
  - `bale_fetch <file_id> <out_path>` → `getFile` then download to `out_path`; 0/1.
- Produces (tests): `tests/lib.sh` with `setup_sandbox` (temp dir, PATH = `tests/bin:$PATH`, `SHIM_LOG`, `SHIM_DIR` for canned responses), `assert_eq a b msg`, `assert_contains file needle`, `assert_absent file needle`. Shims append one line per call (`curl <args>` / `docker <args>`) to `$SHIM_LOG`; curl prints `$SHIM_DIR/curl.<method>` (method = last path segment of the URL) or `{"ok":false}` and exits with `$SHIM_DIR/curl.<method>.exit` if present. `tests/run.sh` runs every `test_*.sh`, prints PASS/FAIL per test, exits non-zero on any failure.
- `ops.env.example`: the four keys with `CHANGE_ME`, `FT_PUBLIC_URL=https://filetransfer.ir`.

- [ ] **Step 1: Write failing tests** in `test_bale.sh`: `test_msg_ok` (canned `{"ok":true}` → exit 0, shim log has `sendMessage` and `chat_id`), `test_msg_fail_hides_token` (exit 7 from curl → `bale_msg` returns 1, output has no `$BALE_BOT_TOKEN`), `test_doc_returns_file_id` (canned `{"ok":true,"result":{"document":{"file_id":"F1"}}}` → stdout `F1`), `test_fetch_downloads` (getFile canned `{"ok":true,"result":{"file_path":"p/x"}}`, download writes the file).
- [ ] **Step 2: Run** `bash deploy/filetransfer/tests/run.sh` → FAIL (bale.sh missing).
- [ ] **Step 3: Implement** `bale.sh`. Token goes to curl via `-K -` config on stdin (`url = "…/bot$TOKEN/sendMessage"`), `--max-time 60` (300 for docs), `-sS`; parse `ok` and `file_id`/`file_path` with `grep -o`/`sed` (no `jq`).
- [ ] **Step 4: Run** tests → all PASS, also `docker run --rm -v "$PWD":/w -w /w debian:stable bash deploy/filetransfer/tests/run.sh` → PASS.
- [ ] **Step 5: Commit** `feat(deploy): Bale bot helper and hermetic test harness (#20)`.

### Task 2: `ft-watch` — checks, state changes, heartbeat

**Files:**
- Create: `deploy/filetransfer/ft-watch`
- Test: `deploy/filetransfer/tests/test_watch.sh`

**Interfaces:**
- Consumes: `bale_msg`.
- Produces: `ft-watch` (check run) and `ft-watch heartbeat`. Env: `FT_OPS_ENV` (default `/opt/filetransfer/ops.env`), `FT_STATE_DIR` (default `/var/lib/ft-watch`), `FT_BACKUP_DIR` (default `/opt/filetransfer/backups`), `FT_DISK_PATH` (default `/`).
- Checks (names = state file names): `web` (`$FT_PUBLIC_URL/version.json` 200), `api` (`/api/v1/auth/me` → 401 with `unauthenticated`), `containers` (`docker inspect -f '{{.State.Health.Status}}'` = `healthy` for `ft-postgres ft-redis ft-api ft-web`), `disk` (use% < 80), `backup` (newest `pg-*.sql.gz` within 26 h: `find -mmin -1560`).
- State file holds `ok` or `failN` (consecutive failures). Send `DOWN: <check> — <detail>` when it reaches `fail2`; send `RECOVERED: <check>` when it returns to `ok` from `fail2+`. Nothing otherwise. A failed `bale_msg` leaves state unchanged so it retries next run.
- Heartbeat: one message: `OK heartbeat — v<version from version.json>, disk N%, last backup <age h>h <size>, failing: <list or none>`.

- [ ] **Step 1: Failing tests:** `test_first_failure_silent`, `test_second_failure_alerts_once` (third run sends nothing more), `test_recovery_message`, `test_single_blip_no_alert` (fail, ok → zero messages), `test_bale_down_retries` (sendMessage exit≠0 on fail2 → state stays `fail1`-equivalent so the next run alerts), `test_heartbeat_lists_failures`. Drive checks through shims: curl canned per URL path, docker canned health, `FT_DISK_PATH`/a fake `df` shim, backup dir with touched files.
- [ ] **Step 2: Run** → FAIL.
- [ ] **Step 3: Implement** `ft-watch` (sources `ops.env` and `bale.sh` from its own dir or `/opt/filetransfer`). Exit 0 always for check runs (cron noise belongs in Bale, not mail).
- [ ] **Step 4: Run** tests (Mac + debian) → PASS.
- [ ] **Step 5: Commit** `feat(deploy): ft-watch alerts and daily heartbeat over Bale (#20)`.

### Task 3: Off-box backup in `backup.sh`

**Files:**
- Modify: `deploy/filetransfer/backup.sh` (after the existing `mv`/`chmod`, before retention `find`)
- Test: `deploy/filetransfer/tests/test_backup.sh`

**Interfaces:**
- Consumes: `bale_doc`, `bale_msg`.
- Produces: manifest `$FT_BACKUP_DIR/pg-<ts>.bale` (mode 600), lines `key=value`: `sha256=<of .enc>`, `parts=<n>`, `part1=<file_id>` … `partN=<file_id>`, `count_users=`, `count_files=`, `count_shares=`, `count_<plans table>=` for each plans table in `migrations/0003_plans.sql`, `status=complete`. Written to `.bale.part` and renamed only after every chunk uploaded. Retention `find` also prunes `pg-*.bale` older than 14 days.
- Counts come from `docker exec ft-postgres psql -U filetransfer -d filetransfer -tAc "select count(*) from <t>"` taken right after the dump.
- Captions: `pg-<ts> part i/n sha256=<sum>`. On any failure: `bale_msg "backup upload FAILED pg-<ts>: <reason>"`, remove temp `.enc`/chunks, keep `pg-<ts>.sql.gz`, exit 1. Success: `bale_msg "backup ok pg-<ts>: <size>, <n> parts"`.
- Temp files under `$FT_BACKUP_DIR/.tmp-<ts>/`, removed by the existing `trap` (extend it).

- [ ] **Step 1: Failing tests:** `test_no_ops_env_unchanged` (no Bale calls, dump present), `test_uploads_chunks_and_manifest` (`FT_CHUNK_SIZE=1k`, fake dump > 3 KB → ≥3 sendDocument calls, manifest `status=complete`, `parts` matches), `test_partial_upload_fails_safe` (2nd sendDocument fails → exit 1, no `.bale`, `.sql.gz` kept, FAILED message), `test_encrypted_not_plaintext` (captured uploaded chunks do not contain a marker phone number from the fake dump; concatenated chunks decrypt back to the dump). The docker shim serves `pg_dump` output (a fixture ending with `PostgreSQL database dump complete`) and `psql` counts.
- [ ] **Step 2: Run** → FAIL.
- [ ] **Step 3: Implement.** Encrypt from the `.sql.gz` (`openssl enc … -in pg-<ts>.sql.gz -out .tmp/…enc`), `split -b "${FT_CHUNK_SIZE:-19m}" -a 3`, upload in lexical order.
- [ ] **Step 4: Run** tests → PASS (Mac + debian).
- [ ] **Step 5: Commit** `feat(deploy): encrypted off-box backups to Bale (#20)`.

### Task 4: `restore-test`

**Files:**
- Create: `deploy/filetransfer/restore-test`
- Test: `deploy/filetransfer/tests/test_restore.sh`

**Interfaces:**
- Consumes: `bale_fetch`, `bale_msg`, manifest format from Task 3.
- Behaviour: pick newest `pg-*.bale` with `status=complete`; fetch parts into a temp dir; `cat` in part order; compare `openssl dgst -sha256 -r` with `sha256`; decrypt; `docker run -d --name ft-restore-test --network none -e POSTGRES_PASSWORD=<random> postgres:18-alpine`; wait for `pg_isready`; `gunzip -c | docker exec -i ft-restore-test psql -U postgres -q`; compare each `count_*`; `trap` always runs `docker rm -f ft-restore-test` and removes temp files. Report `restore-test PASS pg-<ts>: <counts>` or `restore-test FAIL pg-<ts>: <first mismatch/reason>`; exit 0/1.
- The dump uses `-U filetransfer`; create that role first (`psql -c "create role filetransfer"`) so ownership statements succeed.

- [ ] **Step 1: Failing tests:** `test_pass_when_counts_match`, `test_fail_on_sha_mismatch`, `test_fail_on_count_mismatch`, `test_no_manifest_reports_fail`, `test_container_removed_on_decrypt_failure` (wrong `BACKUP_PASSPHRASE` → shim log has `rm -f ft-restore-test`). Reuse Task 3's test to produce real encrypted chunks served by the curl shim for download.
- [ ] **Step 2: Run** → FAIL.
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run** tests → PASS (Mac + debian).
- [ ] **Step 5: Commit** `feat(deploy): monthly restore test from the Bale copy (#20)`.

### Task 5: Install, cron, owner runbook

**Files:**
- Modify: `deploy/filetransfer/bootstrap.sh` (copy and install `bale.sh`, `ft-watch`, `restore-test`, `ops.env.example`; write cron)
- Create: `docs/ops-safety-net.md` (owner runbook)
- Test: `FT_DRY_RUN=1 deploy/filetransfer/bootstrap.sh` output

**Interfaces:**
- `/etc/cron.d/filetransfer-watch`, with `CRON_TZ=Asia/Tehran`:
  - `*/5 * * * * root /opt/filetransfer/ft-watch >> /var/log/ft-watch.log 2>&1`
  - `0 9 * * * root /opt/filetransfer/ft-watch heartbeat >> /var/log/ft-watch.log 2>&1`
  - `30 4 1 * * root /opt/filetransfer/restore-test >> /var/log/ft-restore-test.log 2>&1`
- `install -d -m 700 /var/lib/ft-watch`. `ops.env` is never created or overwritten by bootstrap; it only copies `ops.env.example`. `ft-watch` exits silently (logs one line) while `ops.env` is missing or still has `CHANGE_ME`.
- Runbook covers: create bot in Bale (BotFather), private channel, bot as admin, get `chat_id` (send a message, `getUpdates`), generate passphrase (`openssl rand -base64 32`), store it in the password manager, write `ops.env` on the box through a hidden-input pipe, first manual runs (`backup.sh`, `ft-watch heartbeat`, `restore-test`), how to restore for real, Arvan-balance finding.
- Arvan balance: look for a documented balance/wallet endpoint in Arvan's API docs; record the finding in the runbook. Implement a `balance` check in `ft-watch` only if a single authenticated GET returns the balance; otherwise write "not available" and stop.

- [ ] **Step 1:** Extend bootstrap; run `FT_DRY_RUN=1 deploy/filetransfer/bootstrap.sh` → output shows the three installs and the cron file.
- [ ] **Step 2:** Write the runbook.
- [ ] **Step 3:** Full suite `bash deploy/filetransfer/tests/run.sh` (Mac + debian) → PASS; `bash -n` on every script.
- [ ] **Step 4: Commit** `feat(deploy): install ft-watch, restore-test and cron; owner runbook (#20)`.

Live verification (after merge and owner setup, not part of the PR): `ft-watch heartbeat` arrives; stop `ft-web` for 11 min → DOWN then RECOVERED; `backup.sh` → parts in channel; `restore-test` → PASS.
