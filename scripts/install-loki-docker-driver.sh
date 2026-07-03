#!/usr/bin/env bash
# One-time host-level install of the Loki Docker logging driver plugin.
# Every service in this repo uses `driver: loki` in its `logging:` block
# instead of running a Promtail sidecar per container — this installs the
# plugin that makes that driver available to the Docker daemon. Idempotent.
set -euo pipefail

if docker plugin ls --format '{{.Name}}' | grep -q '^loki:'; then
  echo "Loki Docker driver already installed."
else
  docker plugin install grafana/loki-docker-driver:2.9.9 --alias loki --grant-all-permissions
  echo "Loki Docker driver installed."
fi
