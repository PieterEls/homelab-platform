# The Development Workflow: PRs, Gates, and Rollback

How a change travels from an editor to a running container on this
platform, and what stands between the two. The template's pipeline
(`.gitea/workflows/ci.yml`) enforces this; this doc explains it.

## The flow

```
branch → push → PR  ──►  CI: test → cargo audit → build image → trivy scan
                                   (stops here for PRs)
merge to main       ──►  same checks, then: push image (tagged by SHA)
                                            deploy that exact image
```

- **Pull requests** run the full verification chain — unit tests, RustSec
  dependency audit, image build, HIGH/CRITICAL vulnerability scan — but
  never deploy. A red PR can't reach the running container.
- **Pushes to main** (i.e. merges) rerun the same chain, then push the
  image to Gitea's built-in container registry tagged with the **commit
  SHA**, and deploy exactly that image with `--no-build`. What was scanned
  is what runs; nothing is ever deployed as a mutable `:latest`.

## One-time setup per repo

### Registry token

The push step authenticates to Gitea's registry with a personal access
token stored as an Actions secret:

1. Gitea → your avatar → Settings → Applications → **Generate new token**,
   scope `write:package` (name it e.g. `ci-registry`).
2. Add it to the repo: Settings → Actions → Secrets → `REGISTRY_TOKEN`
   (or via API, same shape as the `VAULT_TOKEN` example in
   [04-new-service-guide.md](04-new-service-guide.md)).

### Branch protection

Make "CI must pass before merge" a rule instead of a habit — in the repo:
Settings → Branches → **Add new rule** for `main`:

- **Enable status check**: required check `ci-cd / build-test-deploy`
  (appears in the dropdown after the workflow has run at least once).
- Leave "Whitelist restricted push" enabled for your own user if you want
  to keep solo push-to-main convenience while still requiring green CI for
  everyone (and everything) else — or disable direct pushes entirely for
  the strict PR-only flow.

Or via the API:

```bash
curl -X POST "http://localhost:3000/api/v1/repos/<you>/<repo>/branch_protections" \
  -u <you>:<password> -H "Content-Type: application/json" \
  -d '{
    "branch_name": "main",
    "enable_status_check": true,
    "status_check_contexts": ["ci-cd / build-test-deploy"],
    "enable_push": true,
    "enable_push_whitelist": true,
    "push_whitelist_usernames": ["<you>"]
  }'
```

## Rolling back

Every deploy is an immutable image addressed by commit SHA in Gitea's
registry, so rollback is redeploying an older one — no rebuild, no revert
commit needed to stop the bleeding:

```bash
# Find the SHA you want (the registry keeps every pushed version):
git -C services/<name> log --oneline

# Redeploy it (run from the service's directory):
<NAME>_IMAGE=localhost:3000/<you>/<name>:<old-sha> \
  docker compose up -d --no-build
```

Then fix forward in git — the rollback buys time, the next merge to main
takes over again. (A `git revert` + push achieves the same through the
pipeline, just slower.)

## Why the registry is addressed as `localhost:3000`

Image pushes are executed by the *host* Docker daemon (CI jobs reach it
through `act-runner-docker-proxy` — docs/00 rule 8), and the daemon
reaches Gitea via its published `127.0.0.1:3000` port. Docker permits
plain-HTTP for localhost registries out of the box, so this needs no
insecure-registry configuration — a deliberate simplification that works
because the registry and the daemon live on the same machine.
