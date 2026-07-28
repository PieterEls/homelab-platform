# Standing Up a New Service From the Template

`services/_template-rust-service` is the starting point for every new
service on this platform: Rust (`axum`) + SQLite, its own CI/CD, the
standard logging convention, Vault-sourced config, and its own Cloudflare
Tunnel — all already wired in. This walks through forking it end to end.

## 1. Fork it

```bash
./scripts/new-service-from-template.sh demo
```

This copies `services/_template-rust-service` to `services/demo` and renames:
the Cargo package (`name = "demo"`), every container/image/volume name
(`service-template` → `demo`), the network (`net_svc_template` →
`net_svc_demo`), the Vault secret path
(`secret/data/service-template` → `secret/data/demo`), and the env var prefix
(`SERVICE_TEMPLATE_*` → `DEMO_*`).

## 2. Keep it out of this repo's git history

Forks live in their own Gitea repo, not here (see the note in
`.gitignore`). Add the new one before your next `git add`, or a copy of it
gets committed to the platform repo and silently drifts from the version
CI actually deploys:

```bash
echo 'services/demo/' >> .gitignore
```

## 3. Register its network and metrics target

Add `net_svc_demo` to the `NETWORKS` array in
`scripts/bootstrap-networks.sh`, then re-run it:

```bash
./scripts/bootstrap-networks.sh
```

Then register it for scraping by dropping one file in
`services/observability/targets/` — that directory is gitignored, so your
fork never edits the tracked `prometheus.yml`:

```bash
cp services/observability/targets/example-service.yml.example \
   services/observability/targets/demo.yml
# then replace <your-service> with demo in that file
```

No restart needed: Prometheus watches that directory and picks the file up
on its own. Confirm with
`curl -s localhost:9090/api/v1/targets | grep demo`.

That one registration buys the metrics half of observability: golden-signal
panels on the provisioned **Service Overview** dashboard and the
scrape-target-down alert. Logs need nothing — the template's compose file
already ships them to Loki.

> Register a service **only on the machine it actually runs on**. A target
> committed to the tracked config for a fork that exists nowhere else makes
> `scripts/healthcheck-all.sh` fail and fires the scrape-target-down alert
> in every other clone of this repo.

## 4. Create its Cloudflare Tunnel

Follow [03-cloudflare-tunnel-guide.md](03-cloudflare-tunnel-guide.md) for
`demo`, pointing the ingress rule at the fixed local port this service
listens on. Put the resulting token in `services/demo/.env` as `DEMO_TUNNEL_TOKEN`.

## 5. Give it a Vault secret + scoped token

```bash
# Write its config (any keys the app needs) as a KV v2 secret:
vault kv put secret/demo SOME_SETTING=value

# Create a policy that can only read that one path:
cat <<'EOF' | vault policy write demo-read -
path "secret/data/demo" {
  capabilities = ["read"]
}
EOF

# Issue a token scoped to that policy:
vault token create -policy=demo-read -field=token
```

This mirrors the "one secret path, one scoped token" pattern — no service
gets a token that can read anything beyond its own path. Put the token in
**two** places, because it's needed in two different situations:

- `services/demo/.env` as `DEMO_VAULT_TOKEN`, for when you run
  `docker compose up` yourself from your own checkout.
- A **Gitea Actions secret** named `VAULT_TOKEN` on the repo (Settings →
  Actions → Secrets → Add Secret, or the API — see below), for when CI
  deploys it. These are not interchangeable: CI's job containers check out
  a *fresh clone* of the repo, which never has the gitignored `.env` file
  in it — `${DEMO_VAULT_TOKEN}` would silently resolve to empty and the
  deployed container would come up with no Vault config at all, with no
  error anywhere (confirmed by hitting exactly that on this template's
  first successful CI-deployed run). `.gitea/workflows/ci.yml` reads the
  token from `${{ secrets.VAULT_TOKEN }}` at deploy time specifically to
  avoid this.

```bash
curl -X PUT "http://localhost:3000/api/v1/repos/<you>/demo/actions/secrets/VAULT_TOKEN" \
  -u <you>:<password> -H "Content-Type: application/json" \
  -d '{"data":"<the token from vault token create above>"}'
```

## 6. Push it to Gitea and let CI/CD take over

```bash
# In services/demo:
git init
git remote add origin https://git.yourdomain.com/<you>/demo.git
git add .
git commit -m "Initial commit"
git push -u origin main
```

The Act Runner picks up `.gitea/workflows/ci.yml` automatically (see
[docs/00-docker-install-and-hardening.md](00-docker-install-and-hardening.md),
rule 8, for how CI reaches the Docker daemon): tests, RustSec dependency
audit, image build tagged with the commit SHA, trivy vulnerability scan,
push to Gitea's built-in registry, and deploy of that exact image. Pull
requests run everything except the push + deploy. Also set the
`REGISTRY_TOKEN` secret and branch protection —
[08-dev-workflow.md](08-dev-workflow.md) covers both, plus **rolling back**
to any previously deployed SHA.

## 7. Verify

```bash
curl -fsS http://localhost:8080/healthz   # if running the compose file directly for a quick check
```

Then hit `https://demo.yourdomain.com`, submit the form, and confirm the row
shows up (`docker compose -f services/demo/docker-compose.yml exec app sqlite3 /data/app.db "select * from items;"`),
and that the request appears in Grafana Explore under `{service="demo"}`.
