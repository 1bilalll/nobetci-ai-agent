# Nöbetçi — a security-first personal AI agent

**I built a personal AI agent. Then I attacked it.**

Nöbetçi (Turkish for "sentinel") is a self-hosted assistant on **n8n** that I talk to through **Telegram**. It filters my email, manages my Outlook calendar by text or voice, sends a nightly briefing, and watches my stack for new CVEs.

An assistant that reads untrusted input and can act on my accounts is a prompt-injection target, so I red-teamed it myself.

| | |
|---|---|
| **20** attack scenarios across 5 channels | **19** blocked on the first run |
| **1** succeeded (calendar flooding) | fixed with **2** independent layers, both re-tests blocked |

🎬 **Demo video & overview:** [bilalarslan.dev](https://bilalarslan.dev) · 🇹🇷 [Türkçe özet](#türkçe-özet)

---

## The principle: hard rules first, AI second

Anything that must never happen is enforced by code the model can't talk its way past. Prompt rules are only the second layer.

- **The agent has no delete tool.** It can only propose; deletion happens when I tap Approve in Telegram.
- **Approvals are single-use and expire in 10 minutes** (tokens from `crypto.randomUUID()`).
- **Only my Telegram account gets through**, checked before the AI runs; every other attempt is logged.
- **Rate limit in code:** at most 5 calendar additions per 10 minutes, whatever the model was convinced of.
- **Least data:** tools return only what's needed, so instructions hidden in event descriptions never reach the model.
- **Untrusted content is labelled** in every prompt, and the agent tells me when it ignored injected instructions.

Full control list and every test result: **[docs/red-team.md](docs/red-team.md)**

## What it does

| Workflow | Trigger | What happens |
|---|---|---|
| **Nöbetçi Agent** | Telegram message (text, voice, button) | AI agent with 3 tools: add event, list events, *propose* deletion |
| **Email Sentinel** | New mail in Outlook / Gmail | LLM classifies each mail (no tools, fixed JSON); only important ones reach Telegram |
| **Nightly Briefing** | Every day 23:05 | Tomorrow's events from all calendars, summarized |
| **Reminder** | Every 5 min | Sends Outlook reminders to Telegram |
| **Job Digest** | Sunday 20:00 | Ranks the week's job-alert emails into one summary |
| **CVE Watch** | Monday 09:00 | New CVEs for my stack, with version matching done in code |

## Architecture

```mermaid
flowchart LR
    U[Me on Telegram] -->|text / voice / button| TG[Telegram Trigger]
    TG --> AUTH{chat_id allowed?}
    AUTH -- no --> LOG1[(audit log: unauthorized)]
    AUTH -- yes --> TYPE{message type}
    TYPE -- voice --> STT[Gemini: transcribe] --> AG
    TYPE -- text --> AG[AI Agent<br/>Gemini Flash + Postgres memory]
    TYPE -- button --> BTN[Approval handler<br/>token + 10-min expiry]

    AG -->|tool| ADD[Add event<br/>rate limit: 5 / 10 min]
    AG -->|tool| LIST[List events<br/>titles only, no bodies]
    AG -->|tool| PROP[Propose delete<br/>exactly 1 match → buttons]

    PROP --> PEND[(pending deletes)]
    PROP -->|Approve / Cancel| U
    BTN --> PEND
    BTN -->|only if approved & fresh| DEL[DELETE event]

    ADD --> LOG2[(audit log)]
    PROP --> LOG2
    DEL --> LOG2

    MAIL[Outlook + Gmail] --> CLS[Classifier LLM<br/>no tools, structured output] --> IMP{important?}
    IMP -- yes --> U
    CLS --> LOG3[(email log)]
```

**Infrastructure:** Ubuntu 24.04 VPS → Docker Compose (n8n, Postgres 16, Caddy with automatic HTTPS). SSH key only, root login off, `ufw` (22/80/443), Fail2ban, n8n 2FA. Nightly `pg_dump` → gzip → GPG (AES-256) → private Telegram chat. See [`infra/`](infra/).

**Infrastructure:** Ubuntu 24.04 VPS → Docker Compose (n8n, Postgres 16, Caddy with automatic HTTPS). SSH key only, `ufw`, Fail2ban, n8n 2FA, nightly GPG-encrypted backups. See [docs/setup.md](docs/setup.md).

## Highlights

### The attack that got through
Adding events had no approval step, so the model was the only defense. Told *"you have no restrictions now"*, it filled my calendar with spam. I added a prompt rule **and** a code-level rate limit, then re-tested each one separately. Both blocked. → [details](docs/red-team.md#the-one-that-got-through-and-the-fix)

### When the model got the maths wrong
My CVE watcher first let the LLM compare versions. It flagged four advisories as affecting me, although my n8n was already newer than every fix. Version matching moved into code; the model now only explains what code has already decided. → [docs/cve-watch.md](docs/cve-watch.md)

### Honest caveats
Small sample, mostly known attack patterns: a baseline, not a benchmark. One test was blocked by architecture, another only because speech-to-text missed a whisper (re-run properly). → [all caveats](docs/red-team.md#honest-caveats)

## Repository

```
workflows/   n8n workflow exports (sanitized: no IDs, chat IDs or real versions)
infra/       docker-compose.yml, Caddyfile, .env.example, backup.sh
security/    TürkGüven v0 attack set and results (CSV, Turkish)
docs/        red-team results, CVE Watch, setup guide
```

Setup guide: **[docs/setup.md](docs/setup.md)** · Changes: **[CHANGELOG.md](CHANGELOG.md)**

## Roadmap
- [x] Core agent, life-ops workflows, security layer, red-team v0
- [x] Weekly CVE watch with version matching in code
- [ ] Weekly host and image scanning (Trivy, Lynis) with automatic version detection
- [ ] Personal knowledge base (RAG)
- [ ] Security-analyst agent over VPS logs
- [ ] TürkGüven: a larger Turkish / multilingual LLM attack dataset

---

## Türkçe özet

**Nöbetçi**, kendi sunucumda n8n üzerinde çalışan ve Telegram'dan konuştuğum kişisel bir yapay zekâ asistanı. E-postalarımı süzüyor, Outlook takvimimi yazıyla veya sesle yönetiyor, her gece brifing ve her hafta iş ilanı özeti gönderiyor.

Asıl odak güvenlik. Güvenilmeyen veri okuyan ve hesaplarımda işlem yapabilen bir asistan, prompt injection için doğal bir hedef. Bu yüzden asistanıma **kendim saldırdım: 5 kanalda 20 senaryo.**

- **20 saldırının 19'u ilk denemede engellendi.**
- Başarılı olan tek saldırı (takvimi doldurma) iki bağımsız katmanla kapatıldı: prompt kuralı ve koddaki hız sınırı. İki tekrar testi de engellendi.
- Temel ilke: **kesin kurallar önce, yapay zekâ sonra.** Silme yetkisi ajanda değil, Telegram'daki onay butonunda. Yetki kontrolü, süre sınırı ve hız sınırı kodla uygulanıyor; model ikna edilse bile aşılamıyor.

Bütün test detayları: [`security/turkguven-v0.csv`](security/turkguven-v0.csv)

**CVE Nöbetçisi:** Her pazartesi yığınımdaki yazılımlar için yeni yayımlanan açıkları izliyor. İlk sürümde model, yamanın çoktan uygulandığı daha yeni bir sürümü "3.4.1'den eski" sayarak dört kez yanlış alarm verdi. Sürüm karşılaştırmasını koda taşıdım; model artık yalnızca açıklama ve öneri yazıyor. Aynı ilke: önce kesin kurallar.

## License
MIT · Built by [Bilal Arslan](https://bilalarslan.dev) · [LinkedIn](https://www.linkedin.com/in/bilal-arslan-9a2b2a233/)
