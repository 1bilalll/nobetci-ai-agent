#!/usr/bin/env bash
# Nightly encrypted Postgres backup, delivered to a private Telegram chat.
# cron: 30 3 * * * /home/nobetci/nobetci/backup.sh
#
# Required files (chmod 600, never committed):
#   ~/.backup-pass   GPG symmetric passphrase
#   ~/.backup.env    BOT_TOKEN=...  CHAT_ID=...
set -euo pipefail

cd "$(dirname "$0")"
source ~/.backup.env
source ./.env

BACKUP_DIR=~/backups
mkdir -p "$BACKUP_DIR"
FILE="$BACKUP_DIR/n8n-$(date +%F).sql.gz.gpg"

docker compose exec -T postgres pg_dump -U "$POSTGRES_USER" "$POSTGRES_DB" \
  | gzip \
  | gpg --batch --yes --symmetric --cipher-algo AES256 \
        --passphrase-file ~/.backup-pass -o "$FILE"

curl -sS -o /dev/null \
  -F chat_id="$CHAT_ID" \
  -F document=@"$FILE" \
  "https://api.telegram.org/bot${BOT_TOKEN}/sendDocument"

# Keep 7 days locally
find "$BACKUP_DIR" -name '*.gpg' -mtime +7 -delete

# Restore:
#   gpg --decrypt --passphrase-file ~/.backup-pass FILE.gpg | gunzip \
#     | docker compose exec -T postgres psql -U "$POSTGRES_USER" -d "$POSTGRES_DB"
