#!/usr/bin/env bash
# Fetches each platform service's secrets from Vault (written there by
# scripts/vault-seed-secrets.sh) and renders services/<name>/.env from them.
# Vault is the source of truth; these .env files are a generated artifact —
# re-run this after seeding new values instead of hand-editing the .env
# files. See docs/06-vault-secrets-workflow.md.
#
# Runs `vault` inside the running vault container via `docker exec` — there
# is no requirement to have the Vault CLI installed on the host.
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TOKEN_FILE="$REPO_ROOT/secrets/vault-sync-token.txt"

if [ ! -f "$TOKEN_FILE" ]; then
  echo "Missing $TOKEN_FILE — run scripts/vault-seed-secrets.sh first." >&2
  exit 1
fi

VAULT_TOKEN="$(cat "$TOKEN_FILE")"

vault_exec() {
  docker exec -e VAULT_ADDR=http://127.0.0.1:8200 -e VAULT_TOKEN="$VAULT_TOKEN" vault vault "$@"
}

render() {
  local service="$1"
  shift
  local out="$REPO_ROOT/services/$service/.env"
  : > "$out"
  for key in "$@"; do
    value=$(vault_exec kv get -field="$key" "secret/$service")
    echo "${key}=${value}" >> "$out"
  done
  chmod 600 "$out"
  echo "Wrote services/$service/.env"
}

render gitea GITEA_ADMIN_USERNAME GITEA_ADMIN_PASSWORD GITEA_ADMIN_EMAIL GITEA_ROOT_URL GITEA_TUNNEL_TOKEN
render act-runner ACT_RUNNER_NAME
render portainer PORTAINER_TUNNEL_TOKEN
render observability GRAFANA_ADMIN_PASSWORD GRAFANA_TUNNEL_TOKEN

echo "Done. Restart any already-running service for a changed value to take effect:"
echo "  docker compose -f services/<name>/docker-compose.yml up -d"
