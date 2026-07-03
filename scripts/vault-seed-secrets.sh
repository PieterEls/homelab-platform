#!/usr/bin/env bash
# Writes every platform service's secrets/config into Vault, reading raw
# values from secrets/vault-seed.env (copy vault-seed.env.example there
# first). Run this once after Vault is up, and again any time you change a
# value in that file. See docs/06-vault-secrets-workflow.md.
#
# Requires Vault's root token (written by services/vault/scripts/
# entrypoint-wrapper.sh to secrets/vault/root-token.txt on first boot) —
# writing secrets is an admin operation, unlike reading them back out, which
# scripts/vault-sync-env.sh does with a narrowly scoped token instead.
#
# Runs `vault` inside the running vault container via `docker exec` — there
# is no requirement to have the Vault CLI installed on the host.
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SEED_FILE="$REPO_ROOT/secrets/vault-seed.env"
ROOT_TOKEN_FILE="$REPO_ROOT/secrets/vault/root-token.txt"

if [ ! -f "$SEED_FILE" ]; then
  echo "Missing $SEED_FILE — copy vault-seed.env.example there and fill in real values first." >&2
  exit 1
fi
if [ ! -f "$ROOT_TOKEN_FILE" ]; then
  echo "Missing $ROOT_TOKEN_FILE — Vault hasn't completed its first boot yet. Start services/vault first." >&2
  exit 1
fi

VAULT_TOKEN="$(cat "$ROOT_TOKEN_FILE")"

vault_exec() {
  docker exec -e VAULT_ADDR=http://127.0.0.1:8200 -e VAULT_TOKEN="$VAULT_TOKEN" vault vault "$@"
}

set -a
# shellcheck disable=SC1090
source "$SEED_FILE"
set +a

if ! vault_exec secrets list -format=json | grep -q '"secret/"'; then
  echo "Enabling kv-v2 secrets engine at secret/ ..."
  vault_exec secrets enable -path=secret kv-v2
fi

echo "Writing secret/gitea ..."
vault_exec kv put secret/gitea \
  GITEA_ADMIN_USERNAME="$GITEA_ADMIN_USERNAME" \
  GITEA_ADMIN_PASSWORD="$GITEA_ADMIN_PASSWORD" \
  GITEA_ADMIN_EMAIL="$GITEA_ADMIN_EMAIL" \
  GITEA_ROOT_URL="$GITEA_ROOT_URL" \
  GITEA_TUNNEL_TOKEN="$GITEA_TUNNEL_TOKEN" >/dev/null

echo "Writing secret/act-runner ..."
vault_exec kv put secret/act-runner \
  ACT_RUNNER_NAME="$ACT_RUNNER_NAME" >/dev/null

echo "Writing secret/portainer ..."
vault_exec kv put secret/portainer \
  PORTAINER_TUNNEL_TOKEN="$PORTAINER_TUNNEL_TOKEN" >/dev/null

echo "Writing secret/observability ..."
vault_exec kv put secret/observability \
  GRAFANA_ADMIN_PASSWORD="$GRAFANA_ADMIN_PASSWORD" \
  GRAFANA_TUNNEL_TOKEN="$GRAFANA_TUNNEL_TOKEN" >/dev/null

POLICY_NAME="platform-sync"
docker exec -i -e VAULT_ADDR=http://127.0.0.1:8200 -e VAULT_TOKEN="$VAULT_TOKEN" vault vault policy write "$POLICY_NAME" - >/dev/null <<'EOF'
path "secret/data/gitea" {
  capabilities = ["read"]
}
path "secret/data/act-runner" {
  capabilities = ["read"]
}
path "secret/data/portainer" {
  capabilities = ["read"]
}
path "secret/data/observability" {
  capabilities = ["read"]
}
EOF

echo "Issuing a $POLICY_NAME token (read-only, these 4 paths) for scripts/vault-sync-env.sh ..."
vault_exec token create -policy="$POLICY_NAME" -field=token -ttl=8760h > "$REPO_ROOT/secrets/vault-sync-token.txt"
chmod 600 "$REPO_ROOT/secrets/vault-sync-token.txt"

echo "Done. Run scripts/vault-sync-env.sh to render each service's .env from Vault."
