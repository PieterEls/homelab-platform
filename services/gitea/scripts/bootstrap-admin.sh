#!/usr/bin/env bash
# Runs in the gitea-init sidecar (same image, same data volume as the gitea
# server). Creates the admin user exactly once, retrying until the server has
# finished its first-boot migration. Idempotent via a marker file so restarts
# never try to recreate the user.
set -uo pipefail

MARKER=/data/gitea/.admin-bootstrapped
if [ -f "$MARKER" ]; then
  echo "Admin already bootstrapped, skipping."
  exit 0
fi

for i in $(seq 1 30); do
  # Gitea refuses to run its CLI as root, and this sidecar's entrypoint never
  # drops privileges (unlike the main gitea container's s6 services) — so
  # su-exec to the `git` user ourselves for this one command.
  output=$(su-exec git gitea admin user create \
    --username "${GITEA_ADMIN_USERNAME}" \
    --password "${GITEA_ADMIN_PASSWORD}" \
    --email "${GITEA_ADMIN_EMAIL}" \
    --admin \
    --must-change-password=false \
    --config /data/gitea/conf/app.ini 2>&1)
  status=$?

  if [ $status -eq 0 ]; then
    echo "$output"
    touch "$MARKER"
    echo "Admin user created."
    exit 0
  fi

  if echo "$output" | grep -qi "already exists"; then
    echo "Admin user already exists."
    touch "$MARKER"
    exit 0
  fi

  echo "Gitea not ready yet (attempt $i/30): $output"
  sleep 2
done

echo "Failed to bootstrap admin user after retries." >&2
exit 1
