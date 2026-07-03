#!/usr/bin/env bash
# Idempotently creates every external Docker network this stack depends on.
# Run once before starting any service. Safe to re-run.
set -euo pipefail

NETWORKS=(
  net_gitea
  net_gitea_ci
  net_portainer
  net_docker_proxy
  net_act_runner_proxy
  net_observability
  net_metrics
  net_vault
  net_vault_clients
  net_svc_template
  net_svc_rust-demo-service
)

for net in "${NETWORKS[@]}"; do
  if docker network inspect "$net" >/dev/null 2>&1; then
    echo "  exists: $net"
  else
    docker network create "$net" >/dev/null
    echo "  created: $net"
  fi
done

echo "All networks ready."
