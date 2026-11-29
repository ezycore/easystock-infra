# Put `*.ezycore.com` behind Cloudflare, then lock the firewall

Status: **approved 2026-11-29 (fail2ban option (a), SSH jail off, tunnel token rotated). P0 + P1 done 2026-11-29; next is P2 (staging).**

Progress: ✅ P0 · ✅ P1 · ⬜ P2 · ⬜ P3 · ⬜ P4 · ⬜ P5 · ⬜ P6 · ⬜ P7

## Why

- The 3 stores are fully on Cloudflare for SaaS. On 22 Nov no real shopper reached the server
  directly; only scanners did.
- Everything else still points straight at the server IP `139.99.90.41` through the grey
  `*.ezycore.com` A record: `app`, `api`, `mc`, `mc-api`, the `rc*` staging hosts, every shop
  subdomain (`rr-b1.ezycore.com` …) and `connect.ezycore.com`.
- Because of that, the server IP is public, and attacks skip Cloudflare entirely.
- **Goal:** every web request reaches the server only through Cloudflare, and ports 80/443 are
  closed to everyone else. SSH is not affected.

## What was checked (2026-11-23)

| Fact | Effect on the plan |
|---|---|
| `app`, `api`, `mc`, `mc-api` and `rc*` have **no records of their own**. They work only through the wildcard. | First give each one its own grey record (no change for users), so they can be switched one at a time (P1). |
| Caddy runs in Docker, with ports `80:80` and `443:443` published. **Docker-published ports bypass ufw.** | `ufw allow from <CF>` would not lock anything. The lock must go in the `DOCKER-USER` iptables chain (P6). |
| The backend uses `trust proxy 1`. Behind Cloudflare, Caddy keeps Cloudflare's `X-Forwarded-For` and **adds the Cloudflare IP** at the end. | The backend would see Cloudflare's IP, so the per-IP rate limits would put many shoppers in one bucket. Caddy must send `X-Forwarded-For: {client_ip}` (P0). |
| Since 16 Nov, no request to app/api/mc/mc-api took longer than 60 s. | Cloudflare's 100 s limit (error 524) is not a problem today. Long exports have to stay under it. |
| The largest upload is 15 MB and the JSON limit is 10 MB. | Cloudflare Free allows 100 MB. No problem. |
| No WebSockets. The bell uses polling. | Nothing special is needed. |
| The storefront SSR calls `https://api.ezycore.com` (the public URL). | After P3, the server's own SSR calls go through Cloudflare too. Cloudflare reports the server's IP as the visitor, which is the same bucket as today. It adds a small round-trip. Optional later: an internal URL (separate decision). |
| fail2ban bans IPs in iptables. | Behind Cloudflare, attackers connect from Cloudflare IPs, so a ban on their real IP no longer blocks anything. It needs a replacement (P0, owner decision). |
| The wildcard cert uses DNS-01 through the Cloudflare API, and the other certs use HTTP-01. | Both keep working behind the proxy, as long as **Always Use HTTPS stays OFF**. Proven with the stores. |
| Universal SSL covers `ezycore.com` and `*.ezycore.com`, one level deep. | Every host here is one level deep (`rc-api`, not `api.rc`). Covered. |

## Rollback, for every step

Turning a record grey again is instant and puts that host back exactly as it is today. The
firewall step has its own automatic undo timer (P6).

## Phases

### ✅ P0: preparation (no visible change)

Code: branch `feat/cloudflare-proxy-p0`. Each item ✅ once it's live on the server.

1. ✅ **Real visitor IP to the apps (Claude, infra PR).** `app_proxy` snippet, live 2026-11-29 (PR #13, loaded with a live reload). Behind Cloudflare it gets its first real test in P2. In each proxied app block (app, api, mc,
   mc-api, the wildcard and the rc* hosts), add:
   `reverse_proxy … { header_up X-Forwarded-For {client_ip} }`
   - Caddy has already resolved `{client_ip}` from `CF-Connecting-IP`, and only for Cloudflare
     ranges, so nobody can spoof it.
   - With a single value, `trust proxy 1` gives the real IP.
   - It changes nothing today for traffic that doesn't come through Cloudflare.
2. ✅ **Cloudflare settings check (owner, with Claude on a screenshot).** Checked 2026-11-29: SSL Full, Always Use HTTPS off, Bot Fight Mode off, Rocket Loader off. A Cache Rule "No cache for APIs" (Bypass cache) and a Configuration Rule "Webhooks: no browser check" (Browser Integrity Check off) both use `http.host in {"api.ezycore.com" "mc-api.ezycore.com" "rc-api.ezycore.com" "rc-mc-api.ezycore.com"}`. The first version used `URI Full wildcard <host>` joined by AND, which matches nothing. To confirm in P2: `cf-cache-status: DYNAMIC` on rc-api.
   - SSL **Full**.
   - **Always Use HTTPS OFF**.
   - Bot Fight Mode OFF.
   - Rocket Loader OFF.
   - WebSockets ON.
   - A Cache Rule "bypass cache" for `api`, `mc-api`, `app` and `mc`, so no API or admin answer is
     ever cached.
   - A Configuration Rule turning **Browser Integrity Check off for `api` and `mc-api`**, so a
     courier, payment or Meta webhook with an unusual User-Agent is never challenged.
3. ✅ **The fail2ban replacement. Owner chose (a) on 2026-11-29.** Live: bans go to Cloudflare as IP Access Rules (18/18 in sync). It needed `action.d/cloudflare-token.local`: IPv4 only, plus an unban that doesn't delete the wrong rule (stock bug).
   - **(a), chosen:** keep fail2ban, and add its built-in `cloudflare-token` action so it also bans
     at Cloudflare. That needs one more token: Zone → Firewall Services → Edit, on ezycore.com only.
   - **(b)** Rely on Cloudflare's free managed rules plus one free rate-limit rule.
   Either way, the iptables ban keeps working for direct hits until P6.
4. ✅ **Cloudflare IP list check (Claude).** Cron installed 2026-11-29. Built as `cloudflare/check-ips.sh`: weekly, alert-only, and it edits nothing (safer than rewriting configs from cron). Dry-run on the server passed, including a simulated missing range. Originally planned as:
   - a script that fetches `cloudflare.com/ips-v4` and `/ips-v6`;
   - it updates the Caddy `trusted_proxies`, fail2ban `ignoreip` and the P6 firewall rules;
   - it runs once a month from cron;
   - it alerts on Telegram when the list changes.

5. ✅ **Also in P0 (owner decisions 2026-11-29), all live:** the fail2ban SSH jail is off (key-only login
   confirmed with `sshd -T`). The tunnel connector moved into `cloudflare/docker-compose.yml`
   with the token in an env file, and the token gets rotated, because it leaked into a terminal
   through `docker inspect`.

### ✅ P1: individual records (owner, done 2026-11-29, no visible change)

One grey **A `origin` → `139.99.90.41`**, plus grey **CNAMEs → `origin.ezycore.com`** for `app`,
`api`, `mc`, `mc-api`, `rc`, `rc-api`, `rc-mc` and `rc-mc-api`. Checked via 1.1.1.1 and 8.8.8.8,
and all 8 hosts answer 200. The wildcard has no AAAA, so nothing is lost for IPv6.

**Why CNAMEs to `origin` and not 8 A records:** the server IP is written in one record only, so a
server move is one DNS edit. **Not `saas-origin`:** it is orange, and a grey CNAME to an orange
record quietly resolves to Cloudflare, which would skip the staging test.

### ⬜ P2: staging first (owner switches orange, Claude tests)

Switch `rc`, `rc-api`, `rc-mc` and `rc-mc-api` to orange. Then:
- Test on rc: login, the dashboard, an image upload, a product import and export, a storefront
  order, the bell, the MC admin, and one sandbox payment so the callback goes through Cloudflare.
- Confirm in the access log that `client_ip` is the real IP, and in the backend log that the
  request IP is the real IP, not 172.64.x / 104.x.
- Soak for 1 day.

### ⬜ P3: production admin (`mc`, `mc-api`, then `app`)

1. Switch `mc` and `mc-api` to orange.
   - `mc-api` receives the payment callbacks (SSLCommerz, PayStation, Stripe). Watch the next real
     payment, or run a ৳10 test with the owner's OK.
2. Switch `app` to orange. Check login, the POS, printing, and the 3 stores' admin.

### ⬜ P4: `api`

- Switch it to orange in a quiet hour (Bangladesh night).
- Watch for 30 minutes, in the log, that every webhook still returns 2xx:
  - Meta inbox webhooks;
  - courier webhooks (Pathao, Steadfast, eCourier), at `/api/courier-webhooks/…`;
  - storefront API calls from the 3 shops;
  - the frontend SSR.
- Rollback: grey.

### ⬜ P5: the wildcard `*.ezycore.com`

- Switch it to orange. That covers every shop subdomain, `connect.ezycore.com` and any future
  host.
- Test 2 shop subdomains, and check that Caddy's wildcard certificate is still served behind
  Cloudflare.
- The wildcard renewal is due before 28 Dec. Check that it happened.

### ⬜ P6: firewall lock (after at least 3 days with no shopper traffic arriving direct)

1. Claude re-runs the direct-traffic count per host. Only scanners may be left.
2. Rules in the `DOCKER-USER` chain (IPv4 and IPv6):
   - allow TCP 80/443 and UDP 443 from the Cloudflare ranges only;
   - drop everything else on those ports.
   - **Port 22 is untouched.**
3. **Safety timer:** before applying, schedule an automatic flush of these rules in 10 minutes.
   Cancel it only after the checks below pass from outside, so a mistake undoes itself.
4. **Checks:**
   - `curl --resolve app.ezycore.com:443:139.99.90.41` from a laptop **fails**;
   - the normal URL **works**;
   - the 3 stores work;
   - a test certificate request through Cloudflare works (HTTP-01 for the custom domains);
   - SSH still works.
5. Make the rules survive a reboot, add them to `bootstrap.sh`, and document them in CLAUDE.md.

### ⬜ P7: cleanup and docs

- Point the wildcard `*` and `saas-origin` at `origin.ezycore.com` too (CNAMEs), so the IP lives
  only in `origin`. Then turn `origin` orange as well: with everything proxied and the firewall
  locked, the IP no longer needs to be in public DNS. **Server-move checklist after that:**
  - the `origin` record;
  - the fail2ban token's IP filter;
  - the GitHub Actions SSH host;
  - `bootstrap.sh` + the server-only files.
  Customer domains don't change, because they point at `shops.ezycore.com`.

- Remove the Caddy `saas-test.ezycore.app` / `ezycore.app` test block, and the `saas-test`
  custom hostname (the owner deletes the ezycore.app hostname and its record).
- Update the Caddyfile comments ("DNS records required"), CLAUDE.md, the CHANGELOG,
  `mission-control/docs/EZYCORE_MASTER_REFERENCE.md`, the `vps-edge-hardening` notes and the
  custom-domains doc (`connect.ezycore.com` is now behind Cloudflare).
- Optional, later: switch SSL to **Full (strict)**. Every origin cert is a real Let's Encrypt
  cert, so it should work, but test it on staging first.

## Risks

- **Cloudflare outage = EzyCore down.** This is already true for the 3 stores. Accepted.
- **The server IP stays known.** It's in old DNS history. After P6 it doesn't matter, because
  the server refuses direct connections. Changing the IP is optional and not planned.
- **A webhook sender that Cloudflare challenges.** It's covered by the Browser Integrity Check
  rule, and checked live in P4.
- **Exports over 100 s would fail with 524.** None today. If one appears, make that export a
  background job.
- **Cloudflare adds a new IP range** that isn't in the list. The P0 script catches it within a
  month. Cloudflare announces changes in advance.

## Not in this plan

- Automating custom-domain registration: `inventory-backend/docs/plan/cloudflare-for-saas.md`
  (deferred).
- Old WooCommerce URL redirects for uriibaba, and the failing `/meta.json` feed: separate tasks.
