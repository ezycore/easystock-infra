#!/usr/bin/env bash
# Cloudflare-only firewall for the web ports (docs/plan/cloudflare-proxy-and-firewall-lock.md, P6).
#
# Every public hostname is proxied by Cloudflare, so the only legitimate TCP 80/443 traffic comes
# from Cloudflare's ranges. This drops everything else on those ports. SSH (22) is never touched.
#
#   firewall-lock.sh on      apply (idempotent; re-run after editing the ranges)
#   firewall-lock.sh off     remove every rule this script added
#   firewall-lock.sh status  show the rules
#
# Where the rules go, and why there:
#   - IPv4: chain DOCKER-USER. Docker-published ports are DNAT-ed in the nat table and forwarded,
#     so they never reach INPUT and ufw does not see them. DOCKER-USER is the chain Docker leaves
#     for its owner and never flushes.
#   - IPv6: chain INPUT. Docker's IPv6 is off here (no daemon.json ip6tables), so `[::]:443` is
#     docker-proxy listening on the host, which INPUT does see.
#
# The allow-list is read from Caddy's `trusted_proxies` in infra/Caddyfile, the same list Caddy
# trusts for CF-Connecting-IP. One list, already compared with cloudflare.com/ips every Monday by
# check-ips.sh. If fewer than 10 ranges are found the script refuses to lock, so a broken read
# never turns into a closed site.
#
# Installed as /usr/local/sbin/ezycore-firewall-lock. Boot: ezycore-cf-lock.service runs `on` after
# docker.service (iptables is empty after a reboot). Changed the Cloudflare ranges in the Caddyfile?
# Run `sudo ezycore-firewall-lock on` to reload them.
set -euo pipefail

CADDYFILE="${CADDYFILE:-/opt/easystock/infra/Caddyfile}"
IFACE="${IFACE:-$(ip -o route get 1.1.1.1 | sed -n 's/.* dev \([^ ]*\).*/\1/p')}"
CHAIN=ezy-cf-lock

ranges() { grep -E '^\s*trusted_proxies static' "$CADDYFILE" | tr ' ' '\n' | grep -E '/[0-9]+$' | sort -u; }

off() {
  while iptables -C DOCKER-USER -i "$IFACE" -p tcp -m multiport --dports 80,443 -j "$CHAIN" 2>/dev/null; do
    iptables -D DOCKER-USER -i "$IFACE" -p tcp -m multiport --dports 80,443 -j "$CHAIN"; done
  while ip6tables -C INPUT -i "$IFACE" -p tcp -m multiport --dports 80,443 -j "$CHAIN" 2>/dev/null; do
    ip6tables -D INPUT -i "$IFACE" -p tcp -m multiport --dports 80,443 -j "$CHAIN"; done
  iptables -F "$CHAIN" 2>/dev/null && iptables -X "$CHAIN" || true
  ip6tables -F "$CHAIN" 2>/dev/null && ip6tables -X "$CHAIN" || true
}

on() {
  [ -n "$IFACE" ] || { echo "no public interface found" >&2; exit 1; }
  local all v4 v6
  all="$(ranges)"
  v4="$(printf '%s\n' "$all" | grep -v ':' || true)"
  v6="$(printf '%s\n' "$all" | grep ':' || true)"
  if [ "$(printf '%s\n' "$v4" | grep -c .)" -lt 10 ] || [ "$(printf '%s\n' "$v6" | grep -c .)" -lt 5 ]; then
    echo "refusing to lock: too few Cloudflare ranges read from $CADDYFILE" >&2; exit 1
  fi
  off
  iptables -N "$CHAIN"; ip6tables -N "$CHAIN"
  for r in $v4; do iptables -A "$CHAIN" -s "$r" -j RETURN; done
  for r in $v6; do ip6tables -A "$CHAIN" -s "$r" -j RETURN; done
  iptables -A "$CHAIN" -j DROP; ip6tables -A "$CHAIN" -j DROP
  iptables -N DOCKER-USER 2>/dev/null || true
  iptables -A DOCKER-USER -i "$IFACE" -p tcp -m multiport --dports 80,443 -j "$CHAIN"
  ip6tables -I INPUT 1 -i "$IFACE" -p tcp -m multiport --dports 80,443 -j "$CHAIN"
  echo "locked: $(printf '%s\n' "$v4" | grep -c .) IPv4 + $(printf '%s\n' "$v6" | grep -c .) IPv6 Cloudflare ranges on $IFACE"
}

status() {
  echo "== IPv4 DOCKER-USER"; iptables -S DOCKER-USER
  echo "== IPv6 INPUT (top)"; ip6tables -S INPUT | head -4
  echo "== $CHAIN (v4 / v6 rules)"; iptables -S "$CHAIN" 2>/dev/null | grep -c -- -A || true
  ip6tables -S "$CHAIN" 2>/dev/null | grep -c -- -A || true
}

case "${1:-}" in
  on) on ;; off) off; echo "unlocked" ;; status) status ;;
  *) echo "usage: $0 on|off|status" >&2; exit 64 ;;
esac
