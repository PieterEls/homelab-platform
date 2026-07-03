#!/usr/bin/env bash
# Restores a backup made by scripts/backup-all.sh. Takes the backup
# directory (e.g. backups/20260702-120000) and restores every volume
# tarball in it plus the secrets/ directory. Containers are stopped for
# the restore and restarted afterwards. See docs/07-backup-and-recovery.md.
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

if [ $# -ne 1 ] || [ ! -d "$1" ]; then
  echo "Usage: $0 <backup-dir>   (e.g. backups/20260702-120000)" >&2
  exit 1
fi
BACKUP_DIR="$(cd "$1" && pwd)"

echo "This OVERWRITES current volume contents and secrets/ with the backup at:"
echo "  $BACKUP_DIR"
read -r -p "Type 'restore' to continue: " CONFIRM
[ "$CONFIRM" = "restore" ] || { echo "Aborted."; exit 1; }

RUNNING=$(docker ps --format '{{.Names}}' | grep -vE '^GITEA-ACTIONS' || true)
echo "Stopping containers..."
[ -n "$RUNNING" ] && docker stop $RUNNING >/dev/null

restart() {
  if [ -n "$RUNNING" ]; then
    echo "Restarting containers..."
    docker start $RUNNING >/dev/null
  fi
}
trap restart EXIT

for tarball in "$BACKUP_DIR"/homelab-*.tar.gz; do
  [ -e "$tarball" ] || continue
  vol="$(basename "$tarball" .tar.gz)"
  echo "  restoring volume: $vol"
  docker volume create "$vol" >/dev/null
  # Wipe then extract, so files deleted since the backup don't linger.
  docker run --rm \
    -v "$vol":/dest \
    -v "$BACKUP_DIR":/src:ro \
    alpine sh -c "find /dest -mindepth 1 -delete && tar xzf /src/$vol.tar.gz -C /dest"
done

if [ -f "$BACKUP_DIR/secrets.tar.gz" ]; then
  echo "  restoring secrets/"
  tar xzf "$BACKUP_DIR/secrets.tar.gz" -C "$REPO_ROOT"
fi

echo ""
echo "Restore complete. Verify with: ./scripts/healthcheck-all.sh"
