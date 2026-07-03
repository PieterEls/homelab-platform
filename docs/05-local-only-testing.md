# Running Fully Locally (No Cloudflare, No Public Access)

Every `*-tunnel` container in this repo is behind a Compose **profile**
called `tunnel`, so a plain `docker compose up` never starts them and never
needs a `TUNNEL_TOKEN`. This is the fastest way to bring up and verify the
whole stack before doing any Cloudflare setup.

## 1. One-time host setup

```bash
./scripts/bootstrap-networks.sh
./scripts/install-loki-docker-driver.sh
```

## 2. Vault first, then everything else's secrets come from it

Bring Vault up before anything else, then seed and sync every other
service's config from it — see
[06-vault-secrets-workflow.md](06-vault-secrets-workflow.md) for the full
design. `services/vault/.env` is the one env file you still create by hand
(Vault can't source its own tunnel token from itself):

```bash
cp services/vault/vault.env.example services/vault/.env
docker compose -f services/vault/docker-compose.yml up -d

cp vault-seed.env.example secrets/vault-seed.env
# edit secrets/vault-seed.env — set real passwords, and
# GITEA_ROOT_URL=http://localhost:3000/ (no real domain yet).
# Leave every *_TUNNEL_TOKEN blank — unused without the `tunnel` profile.

./scripts/vault-seed-secrets.sh   # writes secrets into Vault
./scripts/vault-sync-env.sh       # renders services/<name>/.env from Vault
```

`services/<name>/.env` is now a **generated** file — don't hand-edit it,
edit `secrets/vault-seed.env` and re-run the two scripts above instead.
Both `secrets/` and every `services/<name>/.env` are gitignored.

## 3. Bring the rest of the services up, in phase order, without the `tunnel` profile

```bash
docker compose -f services/observability/docker-compose.yml up -d
docker compose -f services/gitea/docker-compose.yml up -d
./scripts/gitea-register-runner.sh
docker compose -f services/act-runner/docker-compose.yml up -d
docker compose -f services/portainer/docker-compose.yml up -d
```

(Omitting `--profile tunnel` means the `*-tunnel` services are defined but
never started — `docker compose ps` won't list them.)

## 4. Verify

```bash
./scripts/healthcheck-all.sh
```

Then hit each service directly on its local-only port:

- Gitea: http://localhost:3000
- Portainer: http://localhost:9000
- Grafana: http://localhost:3001 (dashboards + alerting)
- Prometheus: http://localhost:9090 (raw metrics/queries, debugging)
- Vault: http://localhost:8200 (UI at `/ui`)

## 5. When you're ready to add Cloudflare

Follow [03-cloudflare-tunnel-guide.md](03-cloudflare-tunnel-guide.md), fill
in the `*_TUNNEL_TOKEN` values in `secrets/vault-seed.env` (except Vault's
own, which stays in `services/vault/.env`), then:

```bash
./scripts/vault-seed-secrets.sh
./scripts/vault-sync-env.sh
docker compose -f services/gitea/docker-compose.yml --profile tunnel up -d
```

Repeat per service. Nothing else changes — the core services don't know or
care whether their tunnel is running.
