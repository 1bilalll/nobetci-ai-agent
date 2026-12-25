# CI security pipeline

← [Back to README](../README.md)

Every push, pull request and Monday morning, [`security.yml`](../.github/workflows/security.yml) runs three scanners on this repository. Results go to the repository's **Security → Code scanning** tab.

| Job | Tool | What it checks | On a finding |
|---|---|---|---|
| Secrets | gitleaks | The **whole git history** for leaked tokens, keys and passwords | **Fails the build** |
| SAST | Semgrep (`p/default`) | Scripts, workflows and config for insecure patterns | Code scanning alert |
| Images | Trivy | The exact images in `docker-compose.yml`: n8n 3.6.6, pgvector pg16, Caddy 2 | CRITICAL → alert, full HIGH+CRITICAL list → run summary |

[Dependabot](../.github/dependabot.yml) checks weekly for new versions of the actions themselves.

## What the first runs found

The pipeline's first finding was about **itself**.

**1. Mutable action tags (Semgrep, 6 alerts).** The workflow called actions by tag (`@v6`, `@v0.36.0`). A tag can be moved to different code at any time. This is not theoretical: in March 2026 an attacker force-pushed 76 of 77 tags of `aquasecurity/trivy-action`, the action this pipeline uses, to credential-stealing malware (GHSA-69fq-xp46-6x23). A full commit SHA cannot be moved.
→ **Fix:** every action is pinned to a full 40-character SHA, taken from the official repositories' release pages, with the version as a comment. The Trivy action is pinned to v0.36.0, a release published after the incident.

**2. No Dependabot cooldown (Semgrep, 1 alert).** Pinning needs updates, so I added Dependabot, and Semgrep flagged that it would propose a new release the moment it was published. Malicious releases are usually caught and pulled within days.
→ **Fix:** `cooldown: default-days: 7`.

**3. 285 alerts from base images (Trivy).** Almost all came from libraries bundled inside the n8n, Postgres and Caddy images (node-tar, mongodb, vue-i18n, Go standard library in `gosu`, busybox, openssl). I cannot patch these; the fix is upgrading the image when upstream ships one, which the weekly server scan already tracks. Left in the alert list, they buried anything actionable and read as "291 vulnerabilities in this project".
→ **Triage:** only CRITICAL image findings become alerts; the full HIGH+CRITICAL table is kept in each run's summary. GitHub closed the rest automatically on the next run.

**Result: 291 open alerts → 3**, all CRITICAL, all upstream:

| Alert | Where | Exposure here | Action |
|---|---|---|---|
| MongoDB Node.js driver SRV validation (×2) | bundled in the n8n image | No MongoDB nodes or credentials are used | Upgrade n8n when a fixed release ships |
| Go `crypto/tls` session resumption | `gosu` in the Postgres image | `gosu` only drops privileges at container start; it does not make TLS connections | Upgrade the pgvector image when rebuilt |

## Two practical lessons

- **Rate limits are part of CI.** The first Trivy run failed because `docker.n8n.io` refused anonymous pulls from shared GitHub runners. Pulling the same image from Docker Hub, with retries, fixed it.
- **A tool's defaults can hide your intent.** Trivy ignores the `severity` filter for SARIF output unless `limit-severities-for-sarif: true` is set.

## Honest caveats
- Semgrep's default rules find little in a repository that is mostly n8n JSON and shell scripts. The scan is a guard rail, not proof that the workflows are secure; the red-team tests cover the agent itself.
- Image scanning shows known CVEs, not exploitability. The exposure notes above are my own reading, not a formal analysis.
- The Semgrep container image is referenced by tag, not digest.
