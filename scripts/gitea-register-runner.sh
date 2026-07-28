#!/usr/bin/env bash
# Mints a Gitea Actions runner registration token via the Gitea CLI (no
# manual UI clicking, no admin password stored in this repo) and writes it to
# secrets/act-runner-token.txt, which act_runner's docker-compose.yml mounts
# read-only and reads via GITEA_RUNNER_REGISTRATION_TOKEN_FILE. Re-run any
# time you need a fresh runner registration (e.g. after wiping act-runner
# data) — Gitea invalidates old tokens once a runner has registered with one.
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
mkdir -p "$REPO_ROOT/secrets"

# `docker compose up -d` returns as soon as the container is created, but
# Gitea's first boot still has to run DB migrations before its CLI works —
# and this script is documented to run immediately after that `up -d`. Without
# a wait, `docker exec` fails, `set -e` aborts before the token file is
# written, and the NEXT documented command bind-mounts the missing token path,
# at which point Docker silently creates a *directory* there and act_runner
# can never read its registration token. Retry the way
# services/gitea/scripts/bootstrap-admin.sh already does for the same reason.
TOKEN=""
for i in $(seq 1 30); do
  if TOKEN=$(docker exec -u git gitea gitea actions generate-runner-token 2>/dev/null) && [ -n "$TOKEN" ]; then
    break
  fi
  echo "Gitea not ready yet (attempt $i/30) — waiting for its CLI to come up..."
  sleep 2
done

if [ -z "$TOKEN" ]; then
  echo "Failed to mint a runner registration token after 30 attempts." >&2
  echo "Check that the gitea container is running and healthy: docker ps --filter name=gitea" >&2
  exit 1
fi

echo "$TOKEN" > "$REPO_ROOT/secrets/act-runner-token.txt"
chmod 600 "$REPO_ROOT/secrets/act-runner-token.txt"

echo "Runner registration token written to secrets/act-runner-token.txt"
echo "Start (or restart) act_runner to register it: docker compose -f services/act-runner/docker-compose.yml up -d"
