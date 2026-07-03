# Docker Install & Hardening

## Install

### macOS
1. Install [Docker Desktop for Mac](https://docs.docker.com/desktop/install/mac-install/) (Apple Silicon or Intel build, matching your machine).
2. Docker Desktop → Settings → General: enable "Use Virtualization framework" and "VirtioFS" for faster bind mounts.
3. Docker Desktop → Settings → Resources: cap CPU/memory to leave headroom for the host (e.g. 4 CPUs / 6 GB for this stack).
4. Verify: `docker info` and `docker compose version` both succeed.

### Windows
1. Install [WSL2](https://learn.microsoft.com/en-us/windows/wsl/install) first: `wsl --install`.
2. Install [Docker Desktop for Windows](https://docs.docker.com/desktop/install/windows-install/) with the **WSL2 backend** (not Hyper-V) — required for good filesystem performance with bind-mounted volumes.
3. Docker Desktop → Settings → Resources → WSL Integration: enable integration with your default WSL distro.
4. Clone and run this repo from inside the WSL2 filesystem (e.g. `~/Development/homelab-platform`), not from `/mnt/c/...` — cross-filesystem bind mounts are slow and occasionally break inotify-based file watching.
5. Verify: from a WSL2 shell, `docker info` and `docker compose version` both succeed.

### Linux
1. Install Docker Engine via your distro's official Docker repo (not the distro's bundled `docker.io` package, which lags behind): follow the [official Docker Engine install docs](https://docs.docker.com/engine/install/) for your distro.
2. Add your user to the `docker` group so you don't need `sudo` for every command: `sudo usermod -aG docker $USER` (log out/in to pick it up).
3. Enable and start the daemon: `sudo systemctl enable --now docker`.
4. Verify: `docker info` and `docker compose version` both succeed.

## Hardening baseline

These rules apply to every service added to this repo, including the service
template — not just the ones built in phases 2–6.

1. **No exposed daemon TCP socket.** Docker Desktop (Mac/Windows) doesn't
   expose one by default — leave it that way. On Linux, never set
   `-H tcp://0.0.0.0:2375` in the daemon config; if remote Docker API access
   is ever needed, use Portainer's socket-proxy pattern (below) or an
   SSH-tunneled context, not a plaintext TCP socket.
2. **`no-new-privileges` by default.** Every service's `docker-compose.yml`
   sets:
   ```yaml
   security_opt:
     - no-new-privileges:true
   ```
3. **Resource limits.** Every service sets a `deploy.resources.limits` block
   (CPU/memory) so a runaway container (e.g. a bad CI job) can't starve the
   host or its neighbors.
4. **Non-root users in every Dockerfile.** No image in this repo runs as
   `root` at runtime — see the `_template-rust-service/Dockerfile` for the
   pattern (`USER app` after the build stage).
5. **Pinned image versions.** Base images and third-party images (Gitea, Vault,
   Grafana, Loki, Prometheus, Portainer, cloudflared, docker-socket-proxy) are
   pinned to a specific version tag, not `:latest`, in each service's compose
   file. Bump deliberately, not accidentally. Be honest about the limit of
   this: tags are *mutable* — a registry can re-publish `1.22.3` with
   different content. The stricter form is pinning by digest
   (`gitea/gitea@sha256:...`), which is immutable but makes version bumps
   noisier; this repo accepts tag-pinning as the pragmatic middle ground for
   a homelab. If you want digest pinning, `docker buildx imagetools inspect
   <image:tag>` prints the digest to pin.
6. **Read-only root filesystem where practical.** Stateless containers
   (cloudflared, docker-socket-proxy, the template app) set
   `read_only: true` with an explicit `tmpfs` mount for anything that needs
   scratch space. Stateful containers (Gitea, Vault, Grafana, Loki) keep
   their data directories as named volumes instead.
7. **Image scanning.** Service images built by CI are scanned automatically:
   the template's pipeline runs `trivy` against every built image and fails
   on HIGH/CRITICAL findings with an available fix, plus `cargo audit` for
   known-vulnerable Rust dependencies (see
   [08-dev-workflow.md](08-dev-workflow.md)). The *platform* images (Gitea,
   Vault, Grafana, ...) are not scanned automatically — run
   `trivy image <image>` against them before bumping a version.
8. **The Docker socket rule.** No container in this repo mounts
   `/var/run/docker.sock` directly except two dedicated proxy containers —
   nothing else ever gets the raw socket. There are **two separate**
   `docker-socket-proxy` instances, not one shared between everything, each
   scoped to exactly what its one consumer needs:

   - `docker-socket-proxy` in [services/portainer](../services/portainer) —
     used only by Portainer, on `net_docker_proxy`. `EXEC: 0`: Portainer's
     UI can list/start/stop/build containers, images, networks, and
     volumes, but cannot exec into a running container (its "console"
     feature won't work — accepted trade-off).
   - `act-runner-docker-proxy` in
     [services/act-runner](../services/act-runner) — used only by
     `act_runner`, on its own isolated `net_act_runner_proxy`. `EXEC: 1`:
     required, not optional. `act_runner`'s whole step-execution model is
     exec'ing each workflow step (checkout, `cargo test`, `docker build`,
     ...) into a single per-job container — this is how every `act`-based
     runner works, no way around it. Confirmed by testing: with `EXEC: 0`,
     job containers were created fine but every `POST /exec/{id}/start`
     came back `403`, and jobs failed within ~250ms with no error surfaced
     anywhere obvious.

   Both proxies deny `SWARM`, `SERVICES`, `NODES`, `SECRETS`, `CONFIGS`,
   `PLUGINS` regardless. Splitting them means Portainer never gains `EXEC`
   just because Act Runner needs it — a compromised Portainer still can't
   exec into anything, even though a compromised CI job legitimately can
   (which is the actual, unavoidable trust boundary of running a CI runner
   at all: it executes whatever code gets pushed).

   act_runner talks to its proxy instead of a separate nested
   Docker-in-Docker engine so CI jobs build and deploy against the *real*
   host daemon — a nested daemon would be its own isolated network
   namespace, unable to resolve hostnames like `vault` or reach
   `localhost:3100` for logging, which would break the logging and secrets
   conventions used everywhere else in this repo. That means CI job
   containers get proxy-mediated access to the host daemon; that's an
   accepted risk for a single-operator homelab running your own pushed
   code, not a multi-tenant CI system running untrusted third-party code.

See [01-network-topology.md](01-network-topology.md) for how these containers
are network-isolated from each other, and `scripts/bootstrap-networks.sh` to
create the required networks before starting any service.
