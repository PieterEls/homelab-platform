#!/usr/bin/env bash
# One-time host-level install of the Loki Docker logging driver plugin.
# Every service in this repo uses `driver: loki` in its `logging:` block
# instead of running a Promtail sidecar per container — this installs the
# plugin that makes that driver available to the Docker daemon. Idempotent.
set -euo pipefail

# Grafana publishes this plugin as ONE SINGLE-ARCH image per tag, not a
# multi-arch manifest list: the old bare `2.9.9` tag is an amd64-only build,
# and `docker plugin install` doesn't refuse it on arm64 (the plugin config
# carries no Architecture field), it just installs something that can't run.
# On Docker Desktop for Mac that still works, because it emulates x86 — but
# on native arm64 Linux every `docker compose up` in this repo then fails at
# container create with "error looking up logging plugin loki", since every
# service sets `logging: driver: loki`. From 3.3.2 onward Grafana ships
# arch-suffixed tags instead, so pick the one matching this host.
LOKI_DRIVER_VERSION=3.5.12

case "$(uname -m)" in
  x86_64 | amd64) PLUGIN_ARCH=amd64 ;;
  aarch64 | arm64) PLUGIN_ARCH=arm64 ;;
  *)
    echo "Unsupported architecture: $(uname -m)" >&2
    echo "Grafana publishes the Loki driver for amd64 and arm64 only." >&2
    exit 1
    ;;
esac

# Match on enabled state too, not just presence: a plugin can be installed
# but disabled, and a disabled driver fails container create exactly like a
# missing one.
if [ "$(docker plugin ls --format '{{.Name}} {{.Enabled}}' | awk '/^loki:/ {print $2}')" = "true" ]; then
  echo "Loki Docker driver already installed and enabled."
else
  docker plugin install "grafana/loki-docker-driver:${LOKI_DRIVER_VERSION}-${PLUGIN_ARCH}" \
    --alias loki --grant-all-permissions
  echo "Loki Docker driver installed (${LOKI_DRIVER_VERSION}-${PLUGIN_ARCH})."
fi
