#!/bin/sh
# Wraps `vault server` so the container auto-initializes (first boot only)
# and auto-unseals (every boot) with no manual `vault operator unseal` step.
# See docs/02-vault-autounseal-design.md for why this is local-dev-only.
set -eu

KEY_FILE=/vault/keys/unseal-key.txt
ROOT_TOKEN_FILE=/vault/keys/root-token.txt
export VAULT_ADDR=http://127.0.0.1:8200

vault server -config=/vault/config/vault-config.hcl &
VAULT_PID=$!

i=0
while [ "$i" -lt 30 ]; do
  if vault status >/tmp/vault-status.out 2>&1; then
    break
  fi
  if grep -q "Initialized" /tmp/vault-status.out 2>/dev/null; then
    break
  fi
  i=$((i + 1))
  sleep 1
done

mkdir -p "$(dirname "$KEY_FILE")"

# Ask Vault itself whether its storage is initialized rather than trusting
# local key-file presence — the two can get out of sync (e.g. the data
# volume was wiped or swapped but /vault/keys wasn't, or vice versa), and
# trusting a stale key file against fresh storage fails with a confusing
# "Vault is not initialized" error from `vault operator unseal`.
if grep -q "Initialized.*false" /tmp/vault-status.out 2>/dev/null; then
  echo "Vault storage is not initialized — initializing with a single unseal key (local-dev only)."
  INIT_OUTPUT=$(vault operator init -key-shares=1 -key-threshold=1)
  echo "$INIT_OUTPUT" | awk '/Unseal Key 1:/ {print $NF}' > "$KEY_FILE"
  echo "$INIT_OUTPUT" | awk '/Initial Root Token:/ {print $NF}' > "$ROOT_TOKEN_FILE"
  chmod 600 "$KEY_FILE" "$ROOT_TOKEN_FILE"
  echo "Vault initialized. Unseal key + root token written under /vault/keys."
elif [ ! -f "$KEY_FILE" ]; then
  echo "Vault reports already initialized, but no unseal key was found at $KEY_FILE." >&2
  echo "The key file and the data volume are out of sync (wrong volume mounted, or key file lost)." >&2
  echo "Restore the correct key file, or wipe the vault-data volume to start over." >&2
  wait "$VAULT_PID"
  exit 1
fi

echo "Unsealing Vault..."
vault operator unseal "$(cat "$KEY_FILE")"

wait "$VAULT_PID"
