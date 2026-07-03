#!/usr/bin/env bash
# Backs up every piece of persistent state in the platform:
#   1. every Docker volume whose name starts with "homelab-" (auto-discovered,
#      so forked services are picked up without editing this script)
#   2. the secrets/ directory (Vault unseal key + root token, sync tokens,
#      the vault-seed file) — without this a volume restore of Vault is
#      useless, since the unseal key lives outside the volume
#
# Containers are STOPPED for the copy and restarted afterwards: Vault's file
# backend and every SQLite database in this stack can tear if copied while
# being written. A few seconds of downtime is the honest price of a backup
# that actually restores. See docs/07-backup-and-recovery.md.
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
STAMP="$(date +%Y%m%d-%H%M%S)"
BACKUP_DIR="${1:-$REPO_ROOT/backups}/$STAMP"
mkdir -p "$BACKUP_DIR"

VOLUMES=$(docker volume ls --format '{{.Name}}' | grep '^homelab-' || true)
if [ -z "$VOLUMES" ]; then
  echo "No homelab-* volumes found — is the stack created on this machine?" >&2
  exit 1
fi

RUNNING=$(docker ps --format '{{.Names}}' | grep -vE '^GITEA-ACTIONS' || true)

echo "Stopping containers for a consistent copy: $(echo $RUNNING | tr '\n' ' ')"
[ -n "$RUNNING" ] && docker stop $RUNNING >/dev/null

restart() {
  if [ -n "$RUNNING" ]; then
    echo "Restarting containers..."
    docker start $RUNNING >/dev/null
  fi
}
trap restart EXIT

for vol in $VOLUMES; do
  echo "  backing up volume: $vol"
  docker run --rm \
    -v "$vol":/src:ro \
    -v "$BACKUP_DIR":/dest \
    alpine tar czf "/dest/$vol.tar.gz" -C /src .
done

echo "  backing up secrets/ (contains Vault unseal key + tokens)"
tar czf "$BACKUP_DIR/secrets.tar.gz" -C "$REPO_ROOT" secrets

chmod -R go-rwx "$BACKUP_DIR"

echo ""
echo "Backup complete: $BACKUP_DIR"
echo "It contains live credentials — treat it like the secrets/ directory"
echo "itself: keep it out of git (backups/ is gitignored), and if you copy"
echo "it off this machine, encrypt it first."
