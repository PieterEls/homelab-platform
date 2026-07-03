# Network Topology

Source of truth for Docker network isolation across the stack. Every network
listed here is created once by `scripts/bootstrap-networks.sh` and referenced
as `external: true` in each service's `docker-compose.yml` — this lets any one
service be started on its own without bringing up the whole stack.

| Network | Members | Why isolated together |
|---|---|---|
| `net_gitea` | gitea, gitea's cloudflared | Git server + its public ingress only |
| `net_gitea_ci` | gitea (second interface), act_runner | The runner needs to reach Gitea to pull jobs/code |
| `net_portainer` | portainer, portainer's cloudflared | Public UI ingress only |
| `net_docker_proxy` | portainer, docker-socket-proxy | Portainer's own path to the Docker socket. `EXEC: 0` on this proxy — Portainer never gets exec access |
| `net_act_runner_proxy` | act_runner, act-runner-docker-proxy | act_runner's own, *separate* path to the Docker socket, deliberately not shared with `net_docker_proxy`. This proxy has `EXEC: 1` (required for CI jobs to run workflow steps — see docs/00), which Portainer must never have, hence two proxies instead of one |
| `net_observability` | grafana, loki, prometheus | Grafana reads from Loki and Prometheus; no other service needs to reach into this network — logs flow out via the Docker logging driver, not an inbound connection |
| `net_metrics` | prometheus, every service exposing `/metrics` (template-derived apps) | Metrics are pull-based, so Prometheus needs an inbound path to each scraped service — this network is that path and nothing else; scraped services gain no route to Grafana/Loki through it |
| `net_vault` | vault, vault's cloudflared | Vault's own admin/public ingress |
| `net_vault_clients` | vault, gitea, act_runner, portainer, grafana, every template-derived service | Read-path so services can call Vault's HTTP API for secrets, without giving those services a path to each other |
| `net_svc_<name>` | one per template-derived service + its own cloudflared | Per-service isolation; nothing in this network can reach another service directly |

CI job containers deploy straight to this same host daemon (through
`act-runner-docker-proxy`), so a template-derived service ends up on the
host exactly like every other service here — reachable at `vault:8200`,
`localhost:3100` for logging, etc. There is no separate nested Docker
daemon in this stack.

## Rules

1. A service only joins the networks it strictly needs. Two services that
   never need to talk to each other never share a network.
2. Public exposure happens exclusively through a `cloudflared` container
   attached to that service's own network plus nothing else — cloudflared
   containers are never shared between services.
3. `net_vault_clients` is a one-way read path: services call Vault's API on
   this network, but nothing on it can reach another client service, because
   each client is *also* on its own separate network (e.g. Gitea is on
   `net_gitea` + `net_gitea_ci` + `net_vault_clients`, but that doesn't give
   it a path to Portainer, which never joins `net_gitea`).
4. `net_docker_proxy` and `net_act_runner_proxy` are the only two documented
   exceptions to "no container touches the Docker socket." Only
   `docker-socket-proxy` and `act-runner-docker-proxy` mount
   `/var/run/docker.sock`, each read-only, each on its own isolated network
   with exactly one consumer — Portainer never shares a proxy with
   act_runner, specifically so Portainer never inherits the `EXEC`
   capability act_runner's CI jobs require. See
   [00-docker-install-and-hardening.md](00-docker-install-and-hardening.md).

## Verifying isolation

```bash
docker network ls | grep net_
docker network inspect net_docker_proxy       # should list only portainer + docker-socket-proxy
docker network inspect net_act_runner_proxy   # should list only act_runner + act-runner-docker-proxy
docker network inspect net_svc_demo           # should list only that one service + its cloudflared
```
