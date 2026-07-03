#!/usr/bin/env bash
# Forks services/_template-rust-service into services/<name>, renaming
# everything that needs to be unique per service: the Cargo package name,
# container/image/volume names, the net_svc_<name> network, the Vault
# secret path, and the env var prefix. See docs/04-new-service-guide.md
# for the rest of the walkthrough (Cloudflare tunnel + Vault policy +
# registering the network in scripts/bootstrap-networks.sh).
set -euo pipefail

if [ $# -ne 1 ]; then
  echo "Usage: $0 <service-name>" >&2
  echo "  <service-name> should be lowercase, hyphen-separated, e.g. 'demo' or 'todo-app'." >&2
  exit 1
fi

NAME="$1"
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SRC_DIR="$REPO_ROOT/services/_template-rust-service"
DEST_DIR="$REPO_ROOT/services/$NAME"

if [ -d "$DEST_DIR" ]; then
  echo "services/$NAME already exists — aborting." >&2
  exit 1
fi

cp -R "$SRC_DIR" "$DEST_DIR"
rm -rf "$DEST_DIR/target"

UPPER_NAME=$(echo "$NAME" | tr '[:lower:]-' '[:upper:]_')

# Every file gets the same three substitutions: the base name, the network
# name, and the env var prefix — including extensionless files like
# Dockerfile, which also references the compiled binary name.
find "$DEST_DIR" -type f -print0 | while IFS= read -r -d '' f; do
  sed -i.bak \
    -e "s/net_svc_template/net_svc_$NAME/g" \
    -e "s/service-template/$NAME/g" \
    -e "s/SERVICE_TEMPLATE_/${UPPER_NAME}_/g" \
    "$f"
  rm -f "$f.bak"
done

mv "$DEST_DIR/service-template.env.example" "$DEST_DIR/$NAME.env.example" 2>/dev/null || true

echo "Created services/$NAME."
echo ""
echo "Remaining manual steps (see docs/04-new-service-guide.md):"
echo "  1. Add net_svc_$NAME to scripts/bootstrap-networks.sh and re-run it."
echo "  2. Create a Cloudflare Tunnel for '$NAME' (docs/03-cloudflare-tunnel-guide.md)."
echo "  3. Write secret/data/$NAME into Vault and issue it a scoped read token."
echo "  4. Push services/$NAME to a new Gitea repo to trigger CI/CD."
