# Vault Auto-Unseal Design (local-dev only)

Vault normally requires a human to run `vault operator unseal` after every
restart, using one or more of the Shamir key shares generated at
initialization. That's the right model when Vault is guarding secrets against
other humans in a shared production environment. It's the wrong model here:
this platform's explicit goal is that **Cloudflare setup is the only manual
step in the whole system** — everything else, including Vault, has to come
back up on its own after a restart.

## What this repo does instead

`services/vault/scripts/entrypoint-wrapper.sh` wraps `vault server`:

1. Starts `vault server` in the background with the `file` storage backend
   (`services/vault/vault-config.hcl`).
2. Waits for the API to respond.
3. **First boot only** (detected by the absence of
   `/vault/keys/unseal-key.txt`): runs
   `vault operator init -key-shares=1 -key-threshold=1` — a single key, not
   the default 5-shares/3-threshold Shamir split — and writes that one key
   plus the root token to `/vault/keys/`, which is bind-mounted from
   `secrets/vault/` (gitignored, never committed).
4. **Every boot**: reads that same key file and runs
   `vault operator unseal` with it automatically.

Threshold is 1 because Shamir splitting exists to require multiple
*independent humans* to cooperate to unseal Vault. On a single local dev
machine there's only one human, so a 5-of-3 split just adds friction with no
real security benefit — the "attacker" this setup defends against is nobody
in particular.

## Why this is NOT how you'd run Vault in production

This pattern (a plaintext key stored on the same disk as the encrypted data
it unseals) provides essentially no confidentiality against anyone with
filesystem access to the host — if you can read the Vault data volume, you
can also read the unseal key sitting right next to it. That's the accepted
trade-off for a local-dev environment, but it defeats the entire point of
sealing in a real deployment.

Real production Vault auto-unseal uses a **separate trust root** the key
can't be read from the same place as the data — e.g.:

- Cloud KMS auto-unseal (AWS KMS, GCP Cloud KMS, Azure Key Vault) — the unseal
  key material never touches Vault's own disk at all.
- Transit auto-unseal — a *second*, already-unsealed Vault cluster holds the
  key and unseals the first one over the network.

Neither of those make sense for a single local Vault instance with no cloud
account and no second Vault to bootstrap it, hence the local-key-file
approach here. If this platform's Vault ever needs to hold anything
sensitive against other people on the same machine or network, revisit this.

## The one secret that can't live in Vault

Vault's own unseal key and root token are, definitionally, the one secret in
this stack that cannot itself be stored in Vault — something has to exist
outside Vault to unseal it. `secrets/vault/` is that exception, and it's
gitignored accordingly.

## Verifying it works

```bash
docker compose -f services/vault/docker-compose.yml restart vault
docker compose -f services/vault/docker-compose.yml exec vault vault status
# Sealed should read false, with no manual unseal command run in between.
```
