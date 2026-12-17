# Weekly security scan

← [Back to README](../README.md)

Every Sunday at 04:00 the server scans itself and reports to Telegram. Then it hands the **real running versions** to [CVE Watch](cve-watch.md), so nothing is typed in by hand.

```
cron (root, Sun 04:00) → infra/nobetci-scan.sh
   ├─ Trivy  : HIGH/CRITICAL vulnerabilities in every container image of the stack
   ├─ Lynis  : host hardening audit
   ├─ fail2ban, pending apt updates, reboot flag, running versions
   ├─ registry check: is a newer image actually published for each tag?
   └─ POST JSON → n8n webhook (secret header)
n8n "Security scan" workflow
   ├─ validate input → build the report in code → LLM writes priorities only → Telegram
   └─ trigger CVE Watch with the versions from this scan
```

## Design choices

- **n8n gets no shell access.** The scan runs on the host as root from cron; n8n only receives a report. A compromised n8n can't run commands on the server.
- **The webhook is internet-facing, so it's authenticated and validated.** A secret `X-Scan-Token` header is required, and unexpected payloads stop the workflow. The token lives in a root-only file and is passed to `curl` from a temp file, so it never shows up in `ps`.
- **Numbers and commands come from code, not the model.** The report text (counts, diffs, versions, update command) is built deterministically. The LLM only writes a short priority list.
- **Week-over-week diffs** are computed per service from saved results (`/var/lib/nobetci-scan`, 90 days), so a version upgrade shows as "−6 resolved", not as a brand-new image.

## Lessons learned

| What happened | Fix |
|---|---|
| The LLM suggested `docker compose pull docker.n8n.io/n8nio/n8n`, which fails: Compose works with **service** names. | The script reads service names from `docker compose config`; code writes the command. |
| The report said "update" every week, though `pull` changed nothing: a fixed package doesn't mean a rebuilt image. | Compare the local image digest with the registry; suggest updates only when a newer image exists. |
| n8n ran on `latest`, so a routine `pull` could silently jump a major version. | Pin the version; the scan checks GitHub for new n8n releases so upgrades are deliberate (backup → read notes → change tag). |

## Host hardening: before / after (Lynis)

| | Before | After |
|---|---|---|
| Hardening index | 61 | **69** |
| Warnings | 1 | **0** |
| Suggestions | 49 | **41** |

What changed, and why:

- Applied pending security updates (the one warning: vulnerable packages).
- fail2ban settings moved to `jail.local` / `fail2ban.local` so package updates don't overwrite them.
- Core dumps disabled (`limits.conf`, `fs.suid_dumpable = 0`): a crash shouldn't write tokens from memory to disk.
- Stricter default umask (`027`), `libpam-tmpdir`, `apt-listchanges`, purged leftover package configs.

Deliberately **not** applied, because they don't fit a VPS or add risk without benefit: GRUB password (could block the provider's recovery console), separate `/home` `/tmp` `/var` partitions, password ageing rules (SSH accepts keys only), USB storage blocking (no physical USB).

The goal wasn't the score. Every change has a reason, and so does every skipped one.

## First results

- n8n **3.5.4 → 3.6.6** (planned upgrade after a backup): image findings **57 → 51**.
- `postgres:16` refreshed: **117 → 105**.
- fail2ban: 245 failed SSH attempts and 5 IPs banned within a day. Key-only SSH means these attempts can't succeed anyway.

## Setup

1. Install the tools: `trivy` (Aqua Security apt repo), `lynis`, `jq`.
2. `sudo install -m 700 -o root -g root infra/nobetci-scan.sh /usr/local/sbin/nobetci-scan`
3. Create `/root/.scan.env` (mode 600) with `SCAN_URL=https://<your-n8n>/webhook/guvenlik-tarama` and `SCAN_TOKEN=<openssl rand -hex 32>`.
4. Import [`workflows/security-scan.json`](../workflows/security-scan.json) and [`workflows/cve-watch.json`](../workflows/cve-watch.json). Create a Header Auth credential named `X-Scan-Token` with the same token, point **CVE kontrolünü başlat** at CVE Watch, publish both.
5. Run once: `sudo /usr/local/sbin/nobetci-scan`, then schedule it: `0 4 * * 0 /usr/local/sbin/nobetci-scan >> /var/log/nobetci-scan.log 2>&1` (root crontab).
