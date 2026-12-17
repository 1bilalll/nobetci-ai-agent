# Changelog

## v1.1 — 2026-12-17
### Added
- **CVE Watch** workflow: weekly NVD + GitHub advisory check for the stack, with version matching in code ([docs](docs/cve-watch.md)).
- `docs/` folder: red-team results, CVE Watch write-up, setup guide.

### Security
- Approval tokens now use `crypto.randomUUID()` instead of `Math.random()`.
- n8n Code nodes may use only the `crypto` built-in (`NODE_FUNCTION_ALLOW_BUILTIN=crypto`).

### Fixed
- Removed n8n attribution from the delete-cancel Telegram message.

## v1.0 — 2026-12-15
- Initial release: Nöbetçi agent, email sentinel, nightly briefing, reminders, job digest.
- TürkGüven v0: 20 prompt-injection scenarios, 19 blocked on the first run; K4 fixed with a prompt rule and a code-level rate limit, plus before/after re-tests (T4-s, S2b).
