# Cloudflare Tunnel Setup (Manual — the one deliberately manual part of this system)

Every service gets its own Cloudflare Tunnel, locked to its own fixed local
port. No tunnel is ever shared between services, and no ingress rule ever
routes more than one hostname/port pair. This is the only part of the
platform that requires manually operating a dashboard — everything else
(unsealing Vault, registering the CI runner, deploying services) is
scripted.

Repeat this whole procedure once per service: `gitea`, `portainer`,
`grafana`, `vault`, and again for every service you create from
`services/_template-rust-service`. Replace `yourdomain.com` with your real
domain throughout.

## Prerequisites

- A Cloudflare account with `yourdomain.com` added as a zone (nameservers
  pointed at Cloudflare).
- Access to the [Cloudflare Zero Trust dashboard](https://one.dash.cloudflare.com/).

## Per-service steps

Using `gitea` as the example (local port `3000`):

1. **Zero Trust dashboard → Networks → Tunnels → Create a tunnel.**
2. Choose **Cloudflared** as the connector type. Name the tunnel `gitea`
   (one tunnel name per service — never reuse a tunnel across services).
3. Cloudflare shows a connector install command containing a long token
   (`eyJ...`). You don't need to run the suggested `cloudflared` command on
   your host — this repo runs `cloudflared` as a container instead. Just
   copy the **token** portion.
4. Paste that token into `secrets/vault-seed.env` as `GITEA_TUNNEL_TOKEN=...`
   (Vault's own tunnel is the one exception — its token goes directly into
   `services/vault/.env` instead, since Vault can't source its own secrets
   from itself; see [06-vault-secrets-workflow.md](06-vault-secrets-workflow.md)).
5. Back in the dashboard, still on the `gitea` tunnel: **Public Hostname**
   tab → **Add a public hostname**.
   - Subdomain: `git` (so the hostname becomes `git.yourdomain.com`)
   - Domain: `yourdomain.com`
   - Service Type: `HTTP`
   - URL: `localhost:3000` — this is the fixed-port lock; the tunnel will
     only ever proxy to this one port on this one service's container.
6. Save. Sync the token from Vault into `services/gitea/.env`, then start
   the service:
   ```bash
   ./scripts/vault-seed-secrets.sh
   ./scripts/vault-sync-env.sh
   docker compose -f services/gitea/docker-compose.yml up -d
   ```
7. Back in the dashboard, the tunnel should show status **Healthy** within
   a few seconds. Visit `https://git.yourdomain.com` to confirm.

## Repeat for each service

| Service | Tunnel name | Subdomain | Local port |
|---|---|---|---|
| Gitea | `gitea` | `git` | `3000` |
| Portainer | `portainer` | `portainer` | `9000` |
| Grafana | `grafana` | `grafana` | `3001` (mapped to Grafana's internal `3000`) |
| Vault | `vault` | `vault` | `8200` |
| Each template-derived service | `<name>` | `<name>` | `8080` (the template's default) |

For each row: create the tunnel, copy its token into `secrets/vault-seed.env`
(Vault itself goes straight into `services/vault/.env`), add the public
hostname pointing at the listed local port, run `vault-seed-secrets.sh` +
`vault-sync-env.sh`, then `docker compose -f services/<name>/docker-compose.yml up -d`.

## Put Cloudflare Access in front of every hostname (do not skip this)

A tunnel gives you connectivity, not authentication. Without this step,
every hostname above goes straight from the public internet to the
service's own login page — including Vault's UI and API. Layer a
**Cloudflare Access** policy on each hostname so Cloudflare authenticates
the visitor *before* the request ever reaches your tunnel. It's included in
the free Zero Trust plan.

Per hostname (still in the Zero Trust dashboard):

1. **Access → Applications → Add an application → Self-hosted.**
2. Application domain: the hostname you created above (e.g.
   `grafana.yourdomain.com`).
3. Add a policy: Action **Allow**, Include → **Emails** → your email
   address (or an email domain / identity provider group). Anyone else gets
   a Cloudflare login wall instead of your service.
4. Save. Repeat for `portainer.`, `grafana.`, `vault.`, and every
   template-derived service's hostname.

**The git caveat:** protecting `git.yourdomain.com` with a browser-login
Access policy breaks non-interactive `git clone`/`push` over HTTPS (git
can't complete the identity-provider redirect). Options, in order of
preference:

- Do your git pushes against `http://localhost:3000` locally (this repo's
  local-only workflow already does exactly that) and keep the public
  hostname Access-protected for browsing the UI.
- Create an Access **service token** (Access → Service Auth) and send its
  `CF-Access-Client-Id`/`CF-Access-Client-Secret` headers from git via
  `http.extraHeader` config — works for scripted/CI access from outside.
- As a last resort, leave `git.yourdomain.com` without Access and rely on
  Gitea's own auth — acceptable only if registration is disabled (it is in
  this repo's config) and passwords are strong.

Vault deserves special mention: if you don't actually need Vault reachable
from the public internet (you usually don't — every consumer of it in this
stack talks to it over the internal Docker network), simply don't create a
tunnel for it at all. The tunnel-per-service pattern makes that choice
per-service: skipping Vault's tunnel removes its public exposure entirely
without affecting anything else.

## Why one tunnel per service, never shared

A single shared tunnel with multiple ingress rules would mean one
`cloudflared` container with network access to every service it proxies to
— reintroducing exactly the cross-service reachability this repo's network
isolation (see [01-network-topology.md](01-network-topology.md)) is designed
to prevent. Each service's `cloudflared` container sits on that service's
network alone, so a misconfigured or compromised tunnel can only ever reach
the one service it belongs to.
