# Connecting a merchant's custom domain (runbook)

The full process for putting a store on its own domain (`acme.com`), from the merchant's WhatsApp
message to a live store. Since 2026-11-20 the EzyCore team does this for every merchant
(admin-assisted); the app shows no DNS instructions. Since 2026-12-02 the server only accepts web
traffic from Cloudflare, so **a domain only works once it runs through Cloudflare for SaaS.**

Proven on uriibaba.com, mihirima.com and lunorababy.com (2026-11-19/20).

## How a request reaches the store

```
shopper → acme.com (merchant's DNS: CNAME → shops.ezycore.com, DNS only / grey)
        → Cloudflare edge (Custom Hostname acme.com, edge certificate)
        → fallback origin saas-origin.ezycore.com → server :443   ← firewall: Cloudflare only
        → Caddy catch-all `https:// {}` (on-demand Let's Encrypt cert for acme.com)
        → frontend-prod (serves the store for that host)
```

Two certificates are involved, and both must exist:

| Certificate | Issued by | When |
|---|---|---|
| Cloudflare edge cert | Cloudflare (Custom Hostnames) | after its validation (TXT or HTTP) passes |
| Origin cert on our server | Caddy, Let's Encrypt HTTP-01 through Cloudflare | on the first HTTPS request, **only if the backend's `ask` says yes** |

The backend's `ask` (`/api/internal/domain-check`) says yes only when:
- the domain row is `verified` (it then flips it to `active`), or already `active`;
- for `www.<domain>` and `admin.<domain>`: only when the main domain is `active`.

So the order matters: **TXT check first, then the main domain, then `www` and `admin`.**

## The addresses

| Merchant's domain | Addresses to connect |
|---|---|
| A root domain, `acme.com` | `acme.com`, `www.acme.com`, `admin.acme.com` (the merchant admin app) |
| A subdomain, `shop.acme.com` | `shop.acme.com`, `admin.shop.acme.com` (no `www`) |

## Before you start

- The merchant has added the domain in **Settings → Custom Domains** (status `Pending`) and
  messaged on WhatsApp.
- On their domain card, open **"Setup details for the EzyCore team"**. Note the TXT name and value.
- Ask for access to their DNS, either a screen-share or a login to the panel.
- **Check whether the DNS provider allows a CNAME on the root (`@`).** Cloudflare, Spaceship and
  name.com do. Exonhost and many local Bangladeshi hosts don't. Root domains only; a subdomain
  domain never needs this.

## Step 1: Move the DNS to Cloudflare (only if the root can't take a CNAME)

1. Create a **free Cloudflare account in the merchant's name** (or use theirs) and add the domain.
2. Copy **every** existing record exactly, all **DNS only (grey)**. Keep MX, SPF and any
   verification TXT (Google, Facebook), or their email and integrations break.
3. Only then change the nameservers at the registrar to the Cloudflare pair, and remove the old
   nameservers completely.
4. Wait until `dig NS acme.com` shows the Cloudflare pair. From now on, add records **only** in
   Cloudflare. A record typed at the old host does nothing.

## Step 2: Ownership TXT → `verified`

1. In the merchant's DNS add a TXT record:
   - root domain: name `_ezycore-verify`;
   - subdomain domain `shop.acme.com`: name `_ezycore-verify.shop`;
   - value: the token from "Setup details for the EzyCore team".
   Type the name **short**: the panel appends the domain. `_ezycore-verify.acme.com` typed into
   the name field becomes `_ezycore-verify.acme.com.acme.com`.
2. Check it is public: `dig +short TXT _ezycore-verify.acme.com @1.1.1.1`.
3. On the merchant's domain card press **Re-check**. The domain becomes `verified`. It isn't
   `active` yet; that happens in Step 5.

## Step 3: Register the addresses in Cloudflare for SaaS

Cloudflare dashboard → **ezycore.com** zone → **SSL/TLS → Custom Hostnames → Add Custom Hostname**,
once per address (`acme.com`, `www.acme.com`, `admin.acme.com`).

- **A new store (nothing live on the domain yet):** keep the default **HTTP** validation. The
  edge certificate is issued after Step 4.
- **A domain that serves something today** (an old website, WooCommerce): choose **TXT**
  validation. Add **every** TXT record Cloudflare shows (usually two `_acme-challenge.<name>` values,
  plus `_cf-custom-hostname.<name>` when listed) to the merchant's DNS **before** Step 4. The
  certificate is then ready at the switch, with no broken minutes.

Leave the origin server on the default (it uses the fallback origin `saas-origin.ezycore.com`).

## Step 4: Point the addresses at `shops.ezycore.com`

In the merchant's DNS, every address becomes a **CNAME → `shops.ezycore.com`, DNS only (grey)**.

| Name | Type | Target | Proxy |
|---|---|---|---|
| `@` (root) | CNAME | `shops.ezycore.com` | DNS only |
| `www` | CNAME | `shops.ezycore.com` | DNS only |
| `admin` | CNAME | `shops.ezycore.com` | DNS only |

- An existing root **A record can't be changed to a CNAME**. Delete it, then add the CNAME right
  away. Cloudflare flattens a root CNAME automatically.
- **Orange (proxied) in the merchant's own Cloudflare zone is wrong.** It runs the traffic through
  their settings first. Set every one of these to grey.
- **Never point anything at the server IP or `connect.ezycore.com`.** The firewall drops direct
  connections, and `connect` is the retired self-serve target.
- **Do the root first.** `www` and `admin` only get an origin certificate once the root is `active`.

## Step 5: Test and activate

1. **The root:** open `https://acme.com/`. The first request makes Caddy ask the backend, which
   flips the domain to `active`, and Caddy gets its certificate (a few seconds). The store should
   load.
   - Before the DNS change has spread, test the new path with
     `curl -sI --resolve acme.com:443:104.21.95.225 https://acme.com/` (`104.21.95.225` is one of
     `shops.ezycore.com`'s addresses).
   - **Don't test with the server IP** (`--resolve acme.com:443:139.99.90.41`). The firewall drops
     it and you'll get a timeout, not an answer.
2. **`www` and `admin`:** open both. `admin.acme.com` shows the merchant login.
3. Press **Re-check** on the domain card if it doesn't show **Active** yet.
4. Check public DNS: `https://dns.google/resolve?name=acme.com&type=A` returns Cloudflare
   addresses (104.x / 172.x).
5. Check the Custom Hostnames page shows **Active** for all of them. It often lags the real
   certificate by several minutes; trust the browser and curl first.
6. Tell the merchant it's live. Their old `<slug>.ezycore.com` address keeps working.

## Removing a domain

1. The merchant (or the team) presses **Remove** on the domain card.
2. Delete its rows on the Custom Hostnames page (each counts toward the 100 free hostnames; $0.10 a
   month each after that).
3. Ask the merchant to delete the CNAMEs and the `_ezycore-verify` TXT.

## Troubleshooting

| Symptom | Cause and fix |
|---|---|
| Browser: SSL handshake error, curl `alert handshake failure` | The address isn't a Custom Hostname, or its edge cert isn't issued yet. Check the Custom Hostnames row (Step 3). |
| Cloudflare **525 / 526** | Cloudflare reached us but Caddy had no certificate: the domain isn't `verified`/`active` (Step 2), or it's `www`/`admin` and the root isn't `active` yet (Step 5). |
| Cloudflare **1014 / 1000** | The merchant's record is orange in their own zone, or points somewhere other than `shops.ezycore.com`. Set it grey (Step 4). |
| Custom Hostnames row: **"MPIC failure"** | The CA checked while DNS was still switching. Edit → Save on the row; it re-validates in minutes. |
| Connection **timeout** | Something points at the server IP directly (an old A record, or a test with `--resolve` to the server IP). Point at `shops.ezycore.com`. |
| TXT check fails | The name was typed long (`_ezycore-verify.acme.com.acme.com`), or added at the old DNS host after a nameserver move. Look with `dig`. |
| Some shoppers still see the old site for hours | Stale resolvers, common on Bangladeshi mobile networks. It clears by itself. |
| Log shows 404s on `/.well-known/cf-custom-hostname-challenge/…` with no visitor IP | Cloudflare's own verifier. Expected, nothing to do. |

## Related

- Firewall lock and Cloudflare-only web ports: `CLAUDE.md` → "Firewall".
- Caddy catch-all and the `ask` gate: `infra/Caddyfile` → "CUSTOM DOMAINS".
- The domain lifecycle in code (`pending → verified → active`): `inventory-backend/docs/features/custom-domains.md`.
- Automating Steps 3–5 (planned, deferred): `inventory-backend/docs/plan/cloudflare-for-saas.md`.
