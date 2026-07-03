# Service Template — Rust + SQLite

A minimal `axum` + SQLite web app: one form, one table, one insert. Meant to
be copied and renamed for every new service on this platform — don't build
directly on top of this folder, fork it via
[scripts/new-service-from-template.sh](../../scripts/new-service-from-template.sh).

## What's wired in

- **CI/CD**: `.gitea/workflows/ci.yml` — Gitea Actions (GitHub-Actions
  syntax), runs on the platform's Act Runner. Tests, builds the Docker image,
  deploys via `docker compose up -d --build`.
- **Logging**: stdout structured JSON logs (via `tracing-subscriber`) shipped
  to Loki through the standard `logging:` block in `docker-compose.yml` — see
  [services/observability/README.md](../observability/README.md).
- **Config/secrets**: `vault-bootstrap.sh` is the container's entrypoint. It
  fetches everything under `secret/data/service-template` from Vault's HTTP
  API, exports each key as an env var, then execs the compiled binary. Local
  `docker compose up` without `VAULT_TOKEN` set still works — it just skips
  the fetch and uses whatever's already in the environment.
- **Public access**: its own Cloudflare Tunnel container (`tunnel` in
  `docker-compose.yml`), same pattern as every other service — see
  [docs/03-cloudflare-tunnel-guide.md](../../docs/03-cloudflare-tunnel-guide.md).
- **Network isolation**: its own `net_svc_<name>` network plus
  `net_vault_clients` for the Vault read-path — nothing else.

## What to rename when forking this

See [docs/04-new-service-guide.md](../../docs/04-new-service-guide.md)
for the full walkthrough — in short: the Cargo package name, the container
names, the `net_svc_template` network name, the Vault secret path, and the
env var prefix (`SERVICE_TEMPLATE_*`). `scripts/new-service-from-template.sh`
does all of this for you.

## Running it locally without the rest of the stack

```bash
cargo run
# then visit http://localhost:8080
```

SQLite file defaults to `/data/app.db`, which only exists inside the
container. For a local `cargo run`, set `DATABASE_PATH=./app.db` (or any
writable path) first.
