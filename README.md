# Homelab Platform

A local, Docker-based "everything-as-code" development platform. Push a change,
get it deployed — with Claude Code as a first-class operator of the stack, not
just a bystander.

![One change travelling the full loop: Claude Code opens a PR against Gitea, Act
Runner runs the test/audit/build/scan gates, the service deploys by commit SHA,
Loki and Prometheus collect its logs and metrics, and Portainer shows the host —
with Vault at the centre holding every service's
config.](docs/images/platform-loop.png)

## What's in here

| Service | Purpose | Docs |
|---|---|---|
| Gitea | Self-hosted git server for project repos (not this repo) | [services/gitea](services/gitea) |
| Act Runner | Gitea Actions CI/CD runner | [services/act-runner](services/act-runner) |
| Portainer | Container management UI | [services/portainer](services/portainer) |
| Grafana + Loki + Prometheus | Logs, metrics, dashboards, and alerting for every service | [services/observability](services/observability) |
| Vault | Secrets/config store for every service | [services/vault](services/vault) |
| `_template-rust-service` | Rust+SQLite service template: CI/CD (test, audit, scan, SHA-tagged deploys), logging, metrics, Vault, Cloudflare Tunnel wired in | [services/_template-rust-service](services/_template-rust-service) |

Every public-facing service gets its own Cloudflare Tunnel, locked to one local
port. Only Cloudflare setup is manual — see
[docs/03-cloudflare-tunnel-guide.md](docs/03-cloudflare-tunnel-guide.md).

## Build order

The stack was built in phases, each one verified before the next — see git
history for how each service was added:

1. [Docker install & hardening](docs/00-docker-install-and-hardening.md)
2. Gitea
3. Act Runner
4. Portainer
5. Grafana + Loki
6. Vault
7. Rust/SQLite service template

That's the order services were *built* in, not the order you *start* them —
at runtime Vault comes up first, since it now holds every other service's
secrets/config. See the Quick Start below.

## Quick start — local only, no Cloudflare

Every `cloudflared` tunnel container is behind an opt-in `tunnel` Compose
profile, so the whole stack runs fully locally with no public access and no
Cloudflare account needed to test it. Vault comes up first and holds every
other service's secrets/config — see
[docs/06-vault-secrets-workflow.md](docs/06-vault-secrets-workflow.md) for the
design, and [docs/05-local-only-testing.md](docs/05-local-only-testing.md) for
the full walkthrough:

```bash
./scripts/bootstrap-networks.sh
./scripts/install-loki-docker-driver.sh

cp services/vault/vault.env.example services/vault/.env
docker compose -f services/vault/docker-compose.yml up -d   # Vault first

cp vault-seed.env.example secrets/vault-seed.env
# edit secrets/vault-seed.env with real values, then:
./scripts/vault-seed-secrets.sh   # writes secrets into Vault
./scripts/vault-sync-env.sh       # renders every other service's .env from Vault

docker compose -f services/observability/docker-compose.yml up -d
docker compose -f services/gitea/docker-compose.yml up -d
./scripts/gitea-register-runner.sh
docker compose -f services/act-runner/docker-compose.yml up -d
docker compose -f services/portainer/docker-compose.yml up -d
./scripts/healthcheck-all.sh
```

Add `--profile tunnel` to each command above (and fill in the
`*_TUNNEL_TOKEN` values in `secrets/vault-seed.env`, re-running the two
Vault scripts first — see
[docs/03-cloudflare-tunnel-guide.md](docs/03-cloudflare-tunnel-guide.md))
once you're ready for public access. Vault's own `VAULT_TUNNEL_TOKEN` is the
exception: it lives in `services/vault/.env`, since Vault can't source its
own tunnel token from itself. Starting a `*-tunnel` service with an empty
token just crash-loops cloudflared, so fill the token in first.

> **Stick to one invocation style per service.** The command above and this
> repo's root `docker-compose.yml` resolve to *different* Compose projects
> (`homelab-<service>` vs. `homelab-platform`), so switching between
> `docker compose -f services/<name>/docker-compose.yml up -d` and the root
> `docker compose up -d` for the *same* service creates two separate
> volumes for it. Pick one and stick with it — the per-service form above is
> what's actually been tested throughout this repo's docs.

## Network isolation

See [docs/01-network-topology.md](docs/01-network-topology.md) for the full
table of networks and why each service sits where it does. Short version:
services that don't need to talk to each other are on separate Docker
networks. Nothing touches the Docker socket except two single-purpose proxy
containers (one for Portainer, one — with exec rights CI requires — for the
runner) — see
[docs/00-docker-install-and-hardening.md](docs/00-docker-install-and-hardening.md).

## Vault auto-unseal

Vault auto-unseals on every boot using a locally stored key — this is a
local-dev convenience, not production security. See
[docs/02-vault-autounseal-design.md](docs/02-vault-autounseal-design.md) for
why and how.

## Adding a new service

Copy `services/_template-rust-service`, run
`scripts/new-service-from-template.sh <name>`, and follow
[docs/04-new-service-guide.md](docs/04-new-service-guide.md). The dev loop
after that — PRs, CI gates, SHA-tagged deploys, rollback — is
[docs/08-dev-workflow.md](docs/08-dev-workflow.md).

## Backups

`./scripts/backup-all.sh` snapshots every volume plus `secrets/`;
`./scripts/restore-backup.sh` puts one back. Read
[docs/07-backup-and-recovery.md](docs/07-backup-and-recovery.md) — it also
contains the recovery runbook for every failure this stack has actually had.

## Keeping it running with Claude Code

Everything above is scriptable because it's meant to be operated by an
agent, not just a human at a terminal. A few concrete ways to point Claude
Code at this repo once it's up:

| Want | Ask Claude to... |
|---|---|
| Nightly backups | Use the `/schedule` skill to create a routine at 2am that runs `./scripts/backup-all.sh`, then prune anything in `backups/` older than N days |
| Fix bugs found in production logs | On a daily `/schedule` routine (or `/loop`), query Loki for `{service=~".+"} \|= "error"` over the last 24h, investigate any hits against the relevant service's source, write a fix, and open a Gitea PR — it goes through the same branch-protected CI gates (docs/08) as a human PR, so nothing merges without tests/audit/scan passing |
| Respond to alerts | When Grafana's scrape-target-down alert fires, have Claude follow the matching entry in [docs/07](docs/07-backup-and-recovery.md)'s runbook — check the container, tail its logs, apply the known fix (or a new one if it's not a known failure), and confirm with `./scripts/healthcheck-all.sh` |
| Stay current on dependencies | A weekly routine that runs `cargo audit` / checks for new upstream image tags per service, and opens one PR per bump with the audit/scan output attached, rather than a monolithic update |
| Rotate secrets | Periodically check Vault token TTLs and the Gitea Actions secrets that mirror them, reissue and update both before anything expires (docs/06) |
| Stand up a new service | "Fork the template as `<name>`, wire up its network/Vault secret/metrics target, and push it" — the whole loop in [docs/04](docs/04-new-service-guide.md), done end-to-end in one prompt |
| Sanity-check the stack | "Run the healthcheck script and tell me what's wrong" — cheap enough to ask before trusting any of the above |

None of this requires new tooling — it's the same scripts and docs a human
would run by hand, just driven by a scheduled or on-demand agent instead.
Claude Code's `/schedule` (cron-based routines) and `/loop` (recurring
interval prompts) skills are the mechanism; this repo's automation-first
design (idempotent scripts, everything scoped to one repo-relative path, no
interactive prompts) is what makes handing them to an agent safe.

## Known gaps — deliberate trade-offs, not oversights

This repo teaches the shape of a production setup, but it is one person's
machine, and some corners are cut *on purpose*. Know them:

- **Secret rotation is manual.** Vault tokens (the sync token, per-service
  tokens, the Gitea Actions secrets) are issued long-lived and rotated by
  re-running the issuing steps yourself. Production would use short TTLs
  with renewal, AppRole/OIDC auth instead of static tokens, and revoke
  Vault's root token after setup.
- **One environment.** There is no staging — a merge to main deploys to the
  only environment there is. The PR gates (tests, audit, scan) are the
  entire safety net.
- **Plaintext HTTP inside Docker networks.** TLS terminates at Cloudflare;
  internal hops (app↔Vault, Grafana↔Loki) are unencrypted, acceptable only
  because each hop lives on an isolated network on one machine.
- **Vault's unseal key sits next to its data.** See
  [docs/02](docs/02-vault-autounseal-design.md) — local-dev pattern,
  explicitly not production security.
- **Alert delivery isn't wired.** The provisioned "service down" alert
  fires inside Grafana; getting it to your phone needs a contact point
  (see [services/observability/README.md](services/observability/README.md)).
- **Platform images aren't auto-updated or auto-scanned.** Version bumps
  (and scanning them first) are on you; something like Renovate against
  Gitea would automate the PRs for it.
