#!/usr/bin/env bash
# Weekly security scan for the Nöbetçi server.
#   Trivy  -> known vulnerabilities (HIGH/CRITICAL) in every container image
#   Lynis  -> host hardening audit
#   + fail2ban stats, pending updates, running versions
# The result is saved locally (for week-over-week diffs) and POSTed to an
# n8n webhook protected by a secret header. n8n never gets shell access.
#
# Runs as root from cron:   0 4 * * 0 /home/nobetci/nobetci/scan.sh
# Needs: trivy, lynis, jq, curl
# Secrets (root only, chmod 600): /root/.scan.env with
#   SCAN_URL=https://n8n.example.com/webhook/guvenlik-tarama
#   SCAN_TOKEN=...
set -euo pipefail
export PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin

COMPOSE_DIR="${COMPOSE_DIR:-/home/nobetci/nobetci}"
OUT="${OUT:-/var/lib/nobetci-scan}"
ENV_FILE="${ENV_FILE:-/root/.scan.env}"

# shellcheck disable=SC1090
source "$ENV_FILE"
umask 077
mkdir -p "$OUT"
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
cd "$COMPOSE_DIR"
TODAY=$(date +%F)

# ---------- 1) Versions actually running ----------
v_n8n=$(docker compose exec -T n8n n8n --version 2>/dev/null | tail -1 | tr -d '\r' || true)
v_pg=$(docker compose exec -T postgres postgres --version 2>/dev/null | grep -oE '[0-9]+\.[0-9]+' | head -1 || true)
v_caddy=$(docker compose exec -T caddy caddy version 2>/dev/null | grep -oE '[0-9]+\.[0-9]+\.[0-9]+' | head -1 || true)
v_docker=$(docker version --format '{{.Server.Version}}' 2>/dev/null || true)
v_ssh=$(ssh -V 2>&1 | grep -oE 'OpenSSH_[0-9.]+p?[0-9]*' | sed 's/OpenSSH_//' || true)
v_ssh_pkg=$(dpkg-query -W -f='${Version}' openssh-server 2>/dev/null || true)
v_os=$(lsb_release -ds 2>/dev/null || true)

# ---------- 2) Trivy: every image used by the stack ----------
# Map compose services to images, so reports can name the service (n8n, caddy, postgres)
docker compose config --format json | jq -r '.services | to_entries[] | "\(.key) \(.value.image)"' | sort -u > "$TMP/services"
: > "$TMP/images.jsonl"
while read -r svc img <&3; do
  [ -z "$img" ] && continue
  f="$TMP/trivy.json"
  # Is a newer image published for this tag? Compare local digest with the registry.
  yerel=$(docker image inspect --format '{{range .RepoDigests}}{{println .}}{{end}}' "$img" 2>/dev/null | head -1 | sed 's/.*@//' || true)
  uzak=$(docker buildx imagetools inspect "$img" --format '{{json .Manifest}}' 2>/dev/null | jq -r '.digest // empty' || true)
  if [ -n "$yerel" ] && [ -n "$uzak" ]; then
    [ "$yerel" != "$uzak" ] && yeni_imaj=true || yeni_imaj=false
  else
    yeni_imaj=null
  fi
  if ! trivy image --quiet --scanners vuln --severity HIGH,CRITICAL --format json "$img" > "$f" 2>"$TMP/trivy.err"; then
    jq -nc --arg imaj "$img" --arg servis "$svc" --argjson yeni_imaj "$yeni_imaj" --arg hata "$(head -c 300 "$TMP/trivy.err")" '{imaj:$imaj, servis:$servis, yeni_imaj:$yeni_imaj, hata:$hata, idler:[]}' >> "$TMP/images.jsonl"
    continue
  fi
  jq -c --arg imaj "$img" --arg servis "$svc" --argjson yeni_imaj "$yeni_imaj" '
    [.Results[]?.Vulnerabilities[]?] as $v |
    {
      imaj: $imaj,
      servis: $servis,
      yeni_imaj: $yeni_imaj,
      toplam: ($v | length),
      kritik: ($v | map(select(.Severity == "CRITICAL")) | length),
      yuksek: ($v | map(select(.Severity == "HIGH")) | length),
      duzeltilebilir: ($v | map(select((.FixedVersion // "") != "")) | length),
      idler: ($v | map(.VulnerabilityID) | unique),
      paketler: ($v | group_by(.PkgName) | map({
          paket: .[0].PkgName,
          surum: .[0].InstalledVersion,
          adet: length,
          kritik: (map(select(.Severity == "CRITICAL")) | length),
          duzeltme: ([.[].FixedVersion // empty | select(. != "")] | unique | join(", ")),
          ornek: (map(.VulnerabilityID) | unique | .[0:3])
        }) | sort_by(-.kritik, -.adet) | .[0:5])
    }' "$f" >> "$TMP/images.jsonl"
done 3< "$TMP/services"

# Latest stable n8n release (n8n is pinned to a version, so its tag never gets a new image)
n8n_son=$(curl -fsS --max-time 15 https://api.github.com/repos/n8n-io/n8n/releases/latest 2>/dev/null | jq -r '.tag_name // empty' | sed 's/^n8n@//' || true)

# ---------- 3) Lynis: host hardening ----------
lynis audit system --quick --quiet --no-colors > /dev/null 2>&1 || true
R=/var/log/lynis-report.dat
hardening=$(grep -oP '^hardening_index=\K[0-9]+' "$R" 2>/dev/null || echo 0)
warnings=$( { grep '^warning\[\]=' "$R" 2>/dev/null || true; } | sed 's/^warning\[\]=//' | cut -d'|' -f1,2 | jq -R . | jq -sc . )
suggestions=$(grep -c '^suggestion\[\]=' "$R" 2>/dev/null || true)

# ---------- 4) fail2ban, updates, reboot ----------
f2b=$(fail2ban-client status sshd 2>/dev/null || true)
f2b_failed=$(grep -oP 'Total failed:\s*\K[0-9]+' <<< "$f2b" || echo 0)
f2b_banned=$(grep -oP 'Total banned:\s*\K[0-9]+' <<< "$f2b" || echo 0)
upgradable=$(apt list --upgradable 2>/dev/null | grep -c '/' || true)
security_upd=$(apt list --upgradable 2>/dev/null | grep -c -- '-security' || true)
reboot=false; [ -f /var/run/reboot-required ] && reboot=true

# ---------- 5) Build report ----------
jq -n \
  --arg tarih "$TODAY" \
  --arg n8n "$v_n8n" --arg postgres "$v_pg" --arg caddy "$v_caddy" \
  --arg n8n_son "$n8n_son" \
  --arg docker "$v_docker" --arg openssh "$v_ssh" --arg openssh_paket "$v_ssh_pkg" --arg os "$v_os" \
  --slurpfile imajlar "$TMP/images.jsonl" \
  --argjson hardening "${hardening:-0}" --argjson uyarilar "$warnings" --argjson oneri "${suggestions:-0}" \
  --argjson f2b_failed "${f2b_failed:-0}" --argjson f2b_banned "${f2b_banned:-0}" \
  --argjson guncelleme "${upgradable:-0}" --argjson guvenlik_guncelleme "${security_upd:-0}" \
  --argjson yeniden_baslatma "$reboot" '
  {
    tarih: $tarih,
    n8n_son_surum: $n8n_son,
    surumler: {n8n:$n8n, postgres:$postgres, caddy:$caddy, docker:$docker, openssh:$openssh, openssh_paket:$openssh_paket, os:$os},
    imajlar: $imajlar,
    lynis: {hardening_index:$hardening, uyarilar:$uyarilar, oneri_sayisi:$oneri},
    fail2ban: {toplam_basarisiz:$f2b_failed, toplam_engellenen:$f2b_banned},
    guncellemeler: {bekleyen:$guncelleme, guvenlik:$guvenlik_guncelleme, yeniden_baslatma_gerekli:$yeniden_baslatma}
  }' > "$TMP/current.json"

# Week-over-week diff against the previous scan
if [ -f "$OUT/latest.json" ]; then
  jq --slurpfile p "$OUT/latest.json" '
    .onceki = {tarih: $p[0].tarih, hardening_index: $p[0].lynis.hardening_index}
    | .imajlar |= map(. as $i
        | ([$p[0].imajlar[]? | select((.servis // .imaj) == ($i.servis // $i.imaj)) | .idler][0]) as $old
        | if $old == null or .hata != null then . + {yeni: null, cozulen: null}
          else . + {yeni: (($i.idler - $old) | length), cozulen: (($old - $i.idler) | length)} end)
  ' "$TMP/current.json" > "$TMP/with_diff.json"
else
  jq '.onceki = null | .imajlar |= map(. + {yeni: null, cozulen: null})' "$TMP/current.json" > "$TMP/with_diff.json"
fi

cp "$TMP/with_diff.json" "$OUT/scan-$TODAY.json"
cp "$TMP/with_diff.json" "$OUT/latest.json"
find "$OUT" -name 'scan-*.json' -mtime +90 -delete

# ---------- 6) Send to n8n (token via header file, not visible in `ps`) ----------
jq 'del(.imajlar[].idler)' "$TMP/with_diff.json" > "$TMP/send.json"
printf 'X-Scan-Token: %s\n' "$SCAN_TOKEN" > "$TMP/headers"
curl -fsS --max-time 30 -o /dev/null \
  -H @"$TMP/headers" -H 'Content-Type: application/json' \
  --data @"$TMP/send.json" "$SCAN_URL"

echo "scan ok: $TODAY"
