# Vault as the Source of Truth for Platform Secrets

Vault comes up first, holds every platform service's secrets and config,
and every service's `services/<name>/.env` gets generated from Vault instead
of being hand-edited. `secrets/vault-seed.env` is the one file you actually
edit; everything downstream of it is generated.

```
secrets/vault-seed.env  --(vault-seed-secrets.sh)-->  Vault (secret/<service>)
                                                          |
                                                (vault-sync-env.sh)
                                                          v
                                          services/<name>/.env  (generated)
```

## Setup

```bash
./scripts/bootstrap-networks.sh
# Required before ANY service starts: every compose file in this repo sets
# `logging: driver: loki`, and a missing driver fails container create with
# "error looking up logging plugin loki" — including Vault's, below.
./scripts/install-loki-docker-driver.sh

cp services/vault/vault.env.example services/vault/.env   # Vault's own env
docker compose -f services/vault/docker-compose.yml up -d # Vault first

cp vault-seed.env.example secrets/vault-seed.env
# edit secrets/vault-seed.env with real values

./scripts/vault-seed-secrets.sh   # writes secret/gitea, secret/act-runner,
                                   # secret/portainer, secret/observability;
                                   # issues a read-only "platform-sync" token
./scripts/vault-sync-env.sh       # renders services/<name>/.env from Vault

docker compose -f services/observability/docker-compose.yml up -d
docker compose -f services/gitea/docker-compose.yml up -d
./scripts/gitea-register-runner.sh
docker compose -f services/act-runner/docker-compose.yml up -d
docker compose -f services/portainer/docker-compose.yml up -d
```

## Changing a value later

Edit `secrets/vault-seed.env`, then:

```bash
./scripts/vault-seed-secrets.sh
./scripts/vault-sync-env.sh
docker compose -f services/<name>/docker-compose.yml up -d   # to pick it up
```

Don't hand-edit `services/<name>/.env` directly — the next sync overwrites
it from Vault.

## Why sync-to-.env instead of live fetch inside every container

The Rust service template ([services/_template-rust-service](../services/_template-rust-service))
fetches its config live from Vault's HTTP API at container start
(`vault-bootstrap.sh`, run as its entrypoint) — that works because we own
that image and control its entrypoint.

The four platform services are official third-party images, and one of
them — Portainer — ships **no shell, no wget, no curl**: there's nothing to
run a fetch-and-export script with, so a live in-container fetch isn't
possible there at all (confirmed while building this: `docker exec portainer sh`
fails with "executable file not found"). Rather than have Gitea and Grafana
live-fetch (feasible, since both have a shell) while Portainer can't, every
platform service uses the same mechanism: a sync script, run once by you (or
by Claude) outside the containers, materializes each `.env` from Vault. This
keeps one pattern instead of two, at the cost of secrets being "pulled" on a
schedule you control rather than fetched fresh on every container boot.

## Access control

- **Writing** (`vault-seed-secrets.sh`) uses Vault's root token
  (`secrets/vault/root-token.txt`, generated on first boot — see
  [02-vault-autounseal-design.md](02-vault-autounseal-design.md)). Writing
  secrets is an admin operation.
- **Reading** (`vault-sync-env.sh`) uses a separate `platform-sync` token,
  scoped by a policy to read-only access on exactly
  `secret/data/{gitea,act-runner,portainer,observability}` — nothing else in
  Vault, and no write capability. That token lives at
  `secrets/vault-sync-token.txt` (gitignored, like everything under
  `secrets/`).

## Cloudflare tunnel tokens

Tunnel tokens from [03-cloudflare-tunnel-guide.md](03-cloudflare-tunnel-guide.md)
go into `secrets/vault-seed.env` alongside everything else (e.g.
`GITEA_TUNNEL_TOKEN=`), not directly into `services/gitea/.env` — re-run
`vault-seed-secrets.sh` + `vault-sync-env.sh` after adding one.

**Vault's own tunnel token is the one exception.** It stays in
`services/vault/.env` as `VAULT_TUNNEL_TOKEN`, because Vault can't read its
own tunnel token out of itself before it's up. It is deliberately absent
from `vault-seed.env.example`, and neither Vault script touches it.
