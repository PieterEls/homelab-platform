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

# Everything below this comment and above the confirmation prompt is
# deliberately NON-destructive: no container is stopped and no volume is
# touched until we know the backup is actually restorable. Two failure modes
# this closes, both of which used to end with "Restore complete.":
#   1. A wrong/empty backup directory restored nothing at all, having first
#      stopped every container on the host.
#   2. A truncated or corrupt tarball was discovered only mid-restore, after
#      that volume had already been wiped — leaving it empty with no original.
ARCHIVE_COUNT=0
for tarball in "$BACKUP_DIR"/homelab-*.tar.gz; do
  [ -e "$tarball" ] || continue
  ARCHIVE_COUNT=$((ARCHIVE_COUNT + 1))
done

if [ "$ARCHIVE_COUNT" -eq 0 ]; then
  echo "No homelab-*.tar.gz volume archives found in:" >&2
  echo "  $BACKUP_DIR" >&2
  echo "Nothing to restore — is that the right backup directory? Expected one" >&2
  echo "made by scripts/backup-all.sh, e.g. backups/20260702-120000/." >&2
  exit 1
fi

# `tar tzf` walks the entire archive, so it catches gzip corruption and
# truncation (the realistic ways a backup goes bad), not just a missing file.
echo "Verifying $ARCHIVE_COUNT volume archive(s) before changing anything..."
for tarball in "$BACKUP_DIR"/homelab-*.tar.gz; do
  [ -e "$tarball" ] || continue
  if tar tzf "$tarball" >/dev/null 2>&1; then
    echo "  ok:      $(basename "$tarball")"
  else
    echo "  CORRUPT: $tarball" >&2
    echo "" >&2
    echo "Aborting. No container was stopped and no volume was modified." >&2
    exit 1
  fi
done

if [ -f "$BACKUP_DIR/secrets.tar.gz" ]; then
  if tar tzf "$BACKUP_DIR/secrets.tar.gz" >/dev/null 2>&1; then
    echo "  ok:      secrets.tar.gz"
  else
    echo "  CORRUPT: $BACKUP_DIR/secrets.tar.gz" >&2
    echo "" >&2
    echo "Aborting. No container was stopped and no volume was modified." >&2
    echo "Without a good secrets.tar.gz a Vault volume restore is useless" >&2
    echo "anyway — the unseal key lives outside the volume (docs/02)." >&2
    exit 1
  fi
fi

echo ""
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
  # Extract into a staging dir in the container's own filesystem FIRST, and
  # only wipe the volume once that has fully succeeded. The wipe is still
  # needed so files deleted since the backup don't linger, but doing it second
  # means a failure part-way through extraction (out of disk, for instance)
  # leaves the current contents intact instead of half-deleted. The archive
  # itself was already verified with `tar tzf` above.
  # The volume name goes through the environment rather than being interpolated
  # into the shell string, so it can't be word-split or reinterpreted.
  docker run --rm \
    -e VOL="$vol" \
    -v "$vol":/dest \
    -v "$BACKUP_DIR":/src:ro \
    alpine sh -c '
      set -e
      mkdir -p /stage
      tar xzf "/src/$VOL.tar.gz" -C /stage
      find /dest -mindepth 1 -delete
      cp -a /stage/. /dest/
    '
done

if [ -f "$BACKUP_DIR/secrets.tar.gz" ]; then
  # Merged over the existing secrets/, not wiped-then-replaced like the volumes
  # above: a stale token left behind is recoverable, whereas deleting a Vault
  # unseal key that the backup turns out not to contain is not (docs/02).
  echo "  restoring secrets/ (merged over existing files)"
  tar xzf "$BACKUP_DIR/secrets.tar.gz" -C "$REPO_ROOT"
else
  echo "  note: no secrets.tar.gz in this backup — if it includes Vault's"
  echo "        volume, Vault will not unseal without the matching key file."
fi

echo ""
echo "Restored $ARCHIVE_COUNT volume(s). Verify with: ./scripts/healthcheck-all.sh"
