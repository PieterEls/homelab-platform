#!/bin/sh
# Standard pattern for this template: fetch config/secrets from Vault's HTTP
# API directly at container start (no Vault Agent sidecar — simpler for a
# template meant to be copy-pasted for new services), export them as env
# vars, then exec the real binary. Every key under the KV v2 secret becomes
# an env var the Rust app reads with std::env::var, same as any other config.
set -eu

VAULT_ADDR="${VAULT_ADDR:-http://vault:8200}"
VAULT_SECRET_PATH="${VAULT_SECRET_PATH:-secret/data/service-template}"

if [ -n "${VAULT_TOKEN:-}" ]; then
  echo "Fetching config from Vault: $VAULT_ADDR/v1/$VAULT_SECRET_PATH"
  RESPONSE=$(curl -fsS -H "X-Vault-Token: $VAULT_TOKEN" "$VAULT_ADDR/v1/$VAULT_SECRET_PATH")

  for key in $(echo "$RESPONSE" | jq -r '.data.data | keys[]'); do
    value=$(echo "$RESPONSE" | jq -r --arg k "$key" '.data.data[$k]')
    export "$key=$value"
  done
else
  echo "VAULT_TOKEN not set — skipping Vault fetch, using environment as-is."
fi

exec /app/service-template
