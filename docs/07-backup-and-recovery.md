# Backup & Disaster Recovery

Everything stateful in this platform lives in two places:

1. **Docker volumes** prefixed `homelab-` — Gitea's repos and database,
   Vault's encrypted secret store, Grafana dashboards, Loki's log history,
   Portainer's settings, the Act Runner registration, and every forked
   service's SQLite data.
2. **`secrets/`** — Vault's unseal key and root token, the sync tokens, and
   `vault-seed.env`. This directory is *outside* the volumes on purpose
   (Vault can't unseal itself with a key stored inside itself), which means
   a volume-only backup of Vault is unrestorable. Back up both, always.

## Taking a backup

```bash
./scripts/backup-all.sh                # writes backups/<timestamp>/
./scripts/backup-all.sh /some/dir      # or somewhere else
```

The script stops the platform containers, tars every `homelab-*` volume
(auto-discovered, so forked services are included automatically) plus
`secrets/`, then restarts everything. Downtime is a few seconds; copying
live SQLite files and Vault's file backend without stopping writers risks a
backup that doesn't restore, so the stop is deliberate.

The output directory contains **live credentials**. `backups/` is
gitignored; if you copy a backup off this machine, encrypt it first
(`age`, `gpg`, or an encrypted disk).

There is no scheduler in this repo — add a cron/launchd entry on the host
if you want automatic backups. Before trusting any schedule, do one manual
**restore drill**: back up, `docker volume rm` something expendable,
restore, verify. A backup that has never been restored is a hope, not a
backup.

## Restoring

```bash
./scripts/restore-backup.sh backups/<timestamp>
./scripts/healthcheck-all.sh
```

Restores every volume tarball in the backup dir (wiping current volume
contents first) and `secrets/`, then restarts the containers.

## Recovery runbook — failures this stack has actually had

These are not hypothetical; each one happened while building this platform.
Symptoms first, since that's what you'll see.

### Vault crash-loops with "Vault is not initialized" / "Sealed: true"

**Cause:** the Vault data volume and `secrets/vault/` drifted apart — e.g.
the volume was recreated (a `down -v`, or a Compose *project-name* change
silently pointing at a fresh volume) while the old key file survived, or
vice versa.

- Fresh/empty volume + stale key file: the entrypoint now detects
  `Initialized: false` and re-initializes automatically, overwriting the
  stale key. Vault comes up empty — restore the volume from backup, or
  re-seed: `./scripts/vault-seed-secrets.sh && ./scripts/vault-sync-env.sh`,
  then re-issue per-service tokens (docs/04 step 4) and update each repo's
  Gitea Actions `VAULT_TOKEN` secret.
- Initialized volume + missing key file: the entrypoint exits with an
  explicit error. Restore `secrets/vault/` from backup; without it that
  volume's contents are cryptographically gone — wipe the volume and
  re-seed as above.

**Prevention:** every compose file pins `name:` so project-name drift can't
fork volumes anymore; don't mix root-compose and per-service invocation for
the same service (see README).

### Act Runner loops with "runner registration token not found"

**Cause:** Gitea's database was recreated (or the runner's data volume
wiped), so the registration in `secrets/act-runner-token.txt` no longer
matches anything Gitea knows about.

**Fix:** mint a fresh token and force-recreate the runner:

```bash
./scripts/gitea-register-runner.sh
docker compose -f services/act-runner/docker-compose.yml up -d --force-recreate act_runner
docker logs act_runner --tail 5   # expect "Runner registered successfully"
```

### A service deployed by CI comes up with no Vault config (no error anywhere)

**Cause:** the repo's Gitea Actions `VAULT_TOKEN` secret is missing/expired
— the container starts fine and `vault-bootstrap.sh` just skips the fetch.

**Fix:** check `docker logs <service>` for "VAULT_TOKEN not set — skipping";
re-set the repo secret (docs/04 step 4) and re-run the deploy.

### Gitea is fine but a forked service's local checkout is gone

Nothing to recover from this repo — the service's canonical home is its
own Gitea repo (forked copies are deliberately gitignored here). Clone it
back from Gitea. If *Gitea* is gone too, that's what the volume backup is
for.
