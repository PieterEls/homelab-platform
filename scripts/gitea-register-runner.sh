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

TOKEN=$(docker exec -u git gitea gitea actions generate-runner-token)
echo "$TOKEN" > "$REPO_ROOT/secrets/act-runner-token.txt"
chmod 600 "$REPO_ROOT/secrets/act-runner-token.txt"

echo "Runner registration token written to secrets/act-runner-token.txt"
echo "Start (or restart) act_runner to register it: docker compose -f services/act-runner/docker-compose.yml up -d"
