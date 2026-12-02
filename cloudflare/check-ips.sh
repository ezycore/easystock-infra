#!/usr/bin/env bash
# Weekly check that every Cloudflare IP range is still in the two lists that depend on it:
#   - Caddy `trusted_proxies` (infra/Caddyfile): a missing range makes client_ip a Cloudflare
#     address again, so logs, fail2ban and the apps' rate limits see Cloudflare, not visitors.
#   - fail2ban `ignoreip` (/etc/fail2ban/jail.d/ezycore.local): a missing range means a
#     scanner behind Cloudflare could get a whole Cloudflare edge banned.
# The firewall lock (firewall-lock.sh, live since 2026-12-02) reads its allow-list from the same
# Caddy `trusted_proxies`, so a missing range there also means visitors on that range CAN'T CONNECT.
# After fixing the Caddyfile run `sudo ezycore-firewall-lock on` to reload the firewall.
#
# It changes nothing. It posts to Telegram when a range is missing or the list can't be fetched,
# and stays silent when all is well. Fix by hand: update all lists in one commit.
# Install: sudo install -m 644 /opt/easystock/cloudflare/check-ips.cron /etc/cron.d/ezycore-cloudflare-ips
set -uo pipefail

CADDYFILE=/opt/easystock/infra/Caddyfile
JAIL=/etc/fail2ban/jail.d/ezycore.local
ENV_BACKEND=/opt/easystock/production/.env.backend   # TELEGRAM_BOT_TOKEN / TELEGRAM_CHAT_ID

env_get() { grep -E "^$1=" "$2" 2>/dev/null | tail -1 | cut -d= -f2- | sed -e 's/^"//' -e 's/"$//' -e "s/^'//" -e "s/'$//"; }

telegram() {
  local token chat
  token="$(env_get TELEGRAM_BOT_TOKEN "$ENV_BACKEND")"; chat="$(env_get TELEGRAM_CHAT_ID "$ENV_BACKEND")"
  if [ -z "$token" ] || [ -z "$chat" ]; then echo "$1" >&2; return 0; fi
  curl -fsS -m 20 "https://api.telegram.org/bot${token}/sendMessage" \
    --data-urlencode "chat_id=${chat}" --data-urlencode "text=$1" >/dev/null || echo "telegram send failed: $1" >&2
}

official="$( { curl -fsS -m 20 https://www.cloudflare.com/ips-v4 && echo && curl -fsS -m 20 https://www.cloudflare.com/ips-v6; } 2>/dev/null | tr -d '\r' | grep -E '^[0-9a-f:.]+/[0-9]+$' | sort -u)"
if [ "$(printf '%s\n' "$official" | grep -c .)" -lt 10 ]; then
  telegram "⚠️ Cloudflare IP check: could not fetch cloudflare.com/ips-v4 and ips-v6 from the server. Nothing changed; check by hand."
  exit 1
fi

caddy_list="$(grep -E '^\s*trusted_proxies static' "$CADDYFILE" | tr ' ' '\n' | grep -E '/[0-9]+$' | sort -u)"
jail_list="$(awk '/^ignoreip/{on=1; sub(/^ignoreip *=/,""); print; next} on && /^[ \t]/{print; next} {on=0}' "$JAIL" | tr ' \t' '\n\n' | grep -E '/[0-9]+$' | sort -u)"

problems=""
for name in caddy jail; do
  list_var="${name}_list"; list="${!list_var}"
  missing="$(comm -23 <(printf '%s\n' "$official") <(printf '%s\n' "$list") | tr '\n' ' ')"
  label=$([ "$name" = caddy ] && echo "Caddy trusted_proxies" || echo "fail2ban ignoreip")
  [ -n "${missing// }" ] && problems+="${label} is missing: ${missing}
"
done

if [ -n "$problems" ]; then
  telegram "⚠️ Cloudflare changed its IP ranges. Visitors on a missing range are blocked by the firewall. Update infra/Caddyfile (trusted_proxies) and fail2ban/jail.d/ezycore.local (ignoreip) together, reload Caddy, then run: sudo ezycore-firewall-lock on
${problems}List: https://www.cloudflare.com/ips/"
  exit 2
fi
exit 0
