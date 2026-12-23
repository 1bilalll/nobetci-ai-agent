# Setup

← [Back to README](../README.md)

## Running it yourself

1. **Server:** `cp infra/.env.example infra/.env`, fill it in, `chmod 600 infra/.env`, point a DNS A record to the server, then `docker compose up -d` from `infra/`.
2. **Credentials in n8n:** Telegram bot, Microsoft Outlook OAuth2 (Azure app), Gmail OAuth2, Google Gemini API, and Postgres (a separate database for chat memory and the knowledge base).
3. **Data tables:** create `islem_kayitlari` (tarih, islem, baslik, detay, sonuc), `bekleyen_silmeler` (token, event_id, baslik, zaman, takvim, olusturma), and `eposta_kayitlari` (tarih, gonderen, konu, kategori, onemli, supheli, ozet, hesap).
4. **Knowledge base:** run [`infra/kb-schema.sql`](../infra/kb-schema.sql) once (the compose file uses the `pgvector/pgvector:pg16` image).
5. **Import** the workflows. Import the three `tool-*` workflows and `kb-search` / `kb-ingest` first and **publish** them, then the agent.
6. **Replace placeholders:** `YOUR_TELEGRAM_CHAT_ID`, `WORKFLOW_ID_*`, `DATATABLE_ID_*`, and re-select credentials (`CRED_*`) in each node.
7. Calendar names used by the agent: *Üniversite, İş, Ders Çalışma, Önemli*. Rename them to match your own.

Prompts and messages are in Turkish, because that's the language I use.

## Infrastructure notes

- Server hardening: SSH key only (ed25519 with passphrase), root and password login disabled, `ufw` allowing 22/80/443, Fail2ban.
- Only Caddy is exposed; n8n and Postgres are reachable only inside the Docker network.
- n8n Code nodes may use only the `crypto` built-in (`NODE_FUNCTION_ALLOW_BUILTIN=crypto`).
- Nightly encrypted backup: [`infra/backup.sh`](../infra/backup.sh).
- n8n is pinned via `N8N_VERSION` in `.env`; upgrade deliberately (backup → release notes → change tag).
- Weekly self-scan (Trivy + Lynis) and CVE Watch: see [security-scan.md](security-scan.md).
