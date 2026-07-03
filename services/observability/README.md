# Grafana + Loki

Centralized logging for every service in this stack via the **Loki Docker
logging driver** — no Promtail sidecar, no per-container log scraping.

## One-time host setup

```bash
./scripts/install-loki-docker-driver.sh
```

This installs the `loki` Docker plugin once. It's a Docker daemon plugin, not
a container, so it isn't part of `docker compose up` — it has to exist before
any service using `driver: loki` can start.

## The logging convention

Every service's `docker-compose.yml` in this repo uses this `logging:` block
(see `services/gitea/docker-compose.yml` for a live example once added):

```yaml
logging:
  driver: loki
  options:
    loki-url: "http://localhost:3100/loki/api/v1/push"
    loki-external-labels: "service={{.Name}}"
    mode: non-blocking
    max-buffer-size: 4m
```

- `loki-url` points at `localhost:3100` because the driver runs inside the
  Docker daemon process itself, in the host network namespace — not inside
  `net_observability`. This is why Loki's compose file publishes port 3100
  to `127.0.0.1` even though every other service talks to Loki only for log
  ingestion, never queries.
- `loki-external-labels` tags every log line with the container/service name
  so Grafana Explore can filter by `{service="gitea"}` etc.
- `mode: non-blocking` + `max-buffer-size` stop a Loki hiccup from blocking
  the logging service's own stdout.

Apply this same block to any new service, including ones built from
`services/_template-rust-service` — see
[docs/04-new-service-guide.md](../../docs/04-new-service-guide.md).

## Metrics (Prometheus)

Metrics are **pulled**, unlike logs: Prometheus scrapes each service's
`/metrics` endpoint over the dedicated `net_metrics` network. The template
exposes HTTP request counts, latency histograms, and an in-flight gauge via
`axum-prometheus` — nothing to configure in the app beyond what the
template already ships.

Registering a new service takes two lines in
[prometheus.yml](prometheus.yml) (the target + a `service` label) plus the
`net_metrics` network its compose file already joins. Only list services
that are actually deployed: everything in the target list is alerted on
when down.

## Alerting

`grafana-provisioning/alerting/rules.yaml` provisions one rule: any scrape
target down for 2+ minutes fires **Service scrape target down** (visible
under Grafana → Alerting). To actually get notified, add a contact point —
Grafana → Alerting → Contact points → e.g. a webhook to
[ntfy.sh](https://ntfy.sh), Slack, or SMTP email — and set it as the
default notification policy. Contact points hold credentials, which is why
this repo doesn't provision one as code; everything else about the alert
is code.

## Grafana provisioning

`grafana-provisioning/datasources/loki.yaml` wires Loki (default) and
Prometheus as datasources with pinned UIDs, as code — no manual "Add data
source" click. Dashboards drop in as JSON under
`grafana-provisioning/dashboards/json/`; the provisioned **Service
Overview** dashboard (`service-overview.json`) shows golden signals
(up/rate/p95/errors/in-flight) for every scraped service alongside its
Loki logs.
