use axum::{
    extract::{Form, State},
    response::{Html, Redirect},
    routing::{get, post},
    Router,
};
use axum_prometheus::PrometheusMetricLayer;
use rusqlite::Connection;
use serde::Deserialize;
use std::sync::{Arc, Mutex};
use tracing_subscriber::EnvFilter;

type Db = Arc<Mutex<Connection>>;

#[derive(Deserialize)]
struct NewItem {
    name: String,
}

#[tokio::main]
async fn main() {
    // Default to info, not EnvFilter's own default of error-only: with no
    // RUST_LOG set, `from_default_env()` silently drops every info! below,
    // so a deployed service ships zero application logs to Loki and looks
    // healthy-but-mute in Grafana. RUST_LOG still overrides this when set
    // (including via a Vault key — vault-bootstrap.sh exports each one).
    tracing_subscriber::fmt()
        .json()
        .with_env_filter(
            EnvFilter::try_from_default_env().unwrap_or_else(|_| EnvFilter::new("info")),
        )
        .init();

    let db_path = std::env::var("DATABASE_PATH").unwrap_or_else(|_| "/data/app.db".to_string());
    let conn = Connection::open(&db_path).expect("failed to open sqlite database");
    conn.execute(
        "CREATE TABLE IF NOT EXISTS items (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            name TEXT NOT NULL,
            created_at TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP
        )",
        (),
    )
    .expect("failed to create items table");
    let db: Db = Arc::new(Mutex::new(conn));

    // HTTP metrics (request counts, latency histograms, in-flight gauge)
    // exposed at /metrics in Prometheus format — scraped over net_metrics,
    // charted by the provisioned "Service Overview" Grafana dashboard, and
    // alerted on when the scrape target goes dark. Register new services in
    // services/observability/prometheus.yml on the platform side.
    let (prometheus_layer, metric_handle) = PrometheusMetricLayer::pair();

    let app = Router::new()
        .route("/", get(index))
        .route("/items", post(create_item))
        .route("/healthz", get(healthz))
        .route("/metrics", get(|| async move { metric_handle.render() }))
        .layer(prometheus_layer)
        .with_state(db);

    let port: u16 = std::env::var("PORT")
        .ok()
        .and_then(|p| p.parse().ok())
        .unwrap_or(8080);

    let listener = tokio::net::TcpListener::bind(("0.0.0.0", port))
        .await
        .expect("failed to bind port");
    tracing::info!(port, "starting service-template");
    axum::serve(listener, app).await.expect("server error");
}

async fn healthz() -> &'static str {
    "ok"
}

async fn index(State(db): State<Db>) -> Html<String> {
    let conn = db.lock().expect("db lock poisoned");
    let mut stmt = conn
        .prepare("SELECT name, created_at FROM items ORDER BY id DESC LIMIT 50")
        .expect("failed to prepare query");
    let rows = stmt
        .query_map((), |row| {
            let name: String = row.get(0)?;
            let created_at: String = row.get(1)?;
            Ok((name, created_at))
        })
        .expect("failed to query items");

    let mut count = 0usize;
    let mut items_html = String::new();
    for row in rows {
        let (name, created_at) = row.expect("failed to read row");
        count += 1;
        items_html.push_str(&format!(
            "<li class=\"item\"><span class=\"item-name\">{}</span><time>{}</time></li>",
            html_escape(&name),
            html_escape(&created_at)
        ));
    }
    if count == 0 {
        items_html =
            "<li class=\"item empty\">Nothing here yet — add the first row above.</li>".to_string();
    }

    // The service brands itself: the fork script (new-service-from-template.sh)
    // rewrites the Cargo package name, so CARGO_PKG_NAME is the real service
    // name at compile time — no per-fork edit to this file needed.
    let service = env!("CARGO_PKG_NAME");
    // Proof the Vault wiring is live: GREETING is fetched from Vault at
    // startup by vault-bootstrap.sh (empty when run without a token locally).
    let greeting = std::env::var("GREETING").unwrap_or_default();
    let greeting_html = if greeting.is_empty() {
        String::new()
    } else {
        format!(
            "<p class=\"vault-note\"><span class=\"dot\"></span>Config from Vault: <em>{}</em></p>",
            html_escape(&greeting)
        )
    };

    Html(
        PAGE.replace("__SERVICE__", &html_escape(service))
            .replace("__GREETING__", &greeting_html)
            .replace("__COUNT__", &count.to_string())
            .replace("__ITEMS__", &items_html),
    )
}

// Self-contained page: all CSS inline, no CDN or external asset, so it renders
// even on a network-isolated service with no outbound internet. Token
// placeholders (__SERVICE__ etc.) are filled by index() via replace(), which
// sidesteps the brace-doubling that format! would force on all this CSS.
const PAGE: &str = r##"<!DOCTYPE html>
<html lang="en">
<head>
  <meta charset="utf-8">
  <meta name="viewport" content="width=device-width, initial-scale=1">
  <title>__SERVICE__ · Homelab Platform</title>
  <style>
    :root {
      --bg: #0b0e14;
      --panel: #131824;
      --panel-2: #1a2130;
      --border: #232c3d;
      --text: #e6ebf2;
      --muted: #8b97ac;
      --accent: #ff6b35;
      --accent-2: #f7931e;
      --green: #3fb950;
    }
    * { box-sizing: border-box; }
    body {
      margin: 0;
      font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, Helvetica, Arial, sans-serif;
      color: var(--text);
      background:
        radial-gradient(1200px 600px at 80% -10%, rgba(255,107,53,0.14), transparent 60%),
        radial-gradient(900px 500px at -10% 110%, rgba(63,185,80,0.10), transparent 55%),
        var(--bg);
      min-height: 100vh;
      line-height: 1.55;
    }
    .wrap { max-width: 960px; margin: 0 auto; padding: 48px 24px 64px; }
    .badge {
      display: inline-flex; align-items: center; gap: 8px;
      font-family: ui-monospace, "SF Mono", Menlo, Consolas, monospace;
      font-size: 13px; color: var(--accent-2);
      background: rgba(247,147,30,0.10);
      border: 1px solid rgba(247,147,30,0.30);
      padding: 5px 12px; border-radius: 999px;
    }
    .badge .pulse {
      width: 8px; height: 8px; border-radius: 50%; background: var(--green);
      box-shadow: 0 0 0 0 rgba(63,185,80,0.6); animation: pulse 2s infinite;
    }
    @keyframes pulse {
      0% { box-shadow: 0 0 0 0 rgba(63,185,80,0.5); }
      70% { box-shadow: 0 0 0 7px rgba(63,185,80,0); }
      100% { box-shadow: 0 0 0 0 rgba(63,185,80,0); }
    }
    h1 {
      font-size: clamp(34px, 6vw, 52px); line-height: 1.05; margin: 20px 0 10px;
      letter-spacing: -0.02em;
    }
    h1 .name {
      background: linear-gradient(90deg, var(--accent), var(--accent-2));
      -webkit-background-clip: text; background-clip: text; color: transparent;
    }
    .lede { color: var(--muted); font-size: 18px; max-width: 640px; margin: 0 0 8px; }
    .vault-note {
      display: inline-flex; align-items: center; gap: 8px;
      font-size: 14px; color: var(--muted); margin-top: 4px;
    }
    .vault-note em { color: var(--text); font-style: normal; }
    .vault-note .dot { width: 7px; height: 7px; border-radius: 50%; background: var(--accent); }

    .grid {
      display: grid; grid-template-columns: repeat(auto-fit, minmax(210px, 1fr));
      gap: 14px; margin: 34px 0 40px;
    }
    .card {
      background: linear-gradient(180deg, var(--panel), var(--panel-2));
      border: 1px solid var(--border); border-radius: 14px; padding: 18px;
    }
    .card h3 {
      margin: 0 0 6px; font-size: 15px; display: flex; align-items: center; gap: 9px;
    }
    .card p { margin: 0; color: var(--muted); font-size: 13.5px; }
    .ic {
      width: 26px; height: 26px; border-radius: 7px; flex: 0 0 auto;
      display: grid; place-items: center;
      background: rgba(255,107,53,0.12); border: 1px solid rgba(255,107,53,0.25);
    }
    .ic svg { width: 15px; height: 15px; stroke: var(--accent); fill: none; stroke-width: 2; }

    .demo {
      background: linear-gradient(180deg, var(--panel), var(--panel-2));
      border: 1px solid var(--border); border-radius: 18px; padding: 26px;
    }
    .demo-head { display: flex; align-items: baseline; justify-content: space-between; gap: 12px; margin-bottom: 16px; }
    .demo-head h2 { margin: 0; font-size: 20px; }
    .demo-head .count {
      font-family: ui-monospace, monospace; font-size: 13px; color: var(--muted);
      border: 1px solid var(--border); border-radius: 999px; padding: 3px 11px;
    }
    form.add { display: flex; gap: 10px; margin-bottom: 18px; }
    form.add input {
      flex: 1; background: var(--bg); border: 1px solid var(--border);
      color: var(--text); border-radius: 10px; padding: 12px 14px; font-size: 15px;
      outline: none; transition: border-color .15s, box-shadow .15s;
    }
    form.add input:focus { border-color: var(--accent); box-shadow: 0 0 0 3px rgba(255,107,53,0.18); }
    form.add button {
      border: 0; cursor: pointer; border-radius: 10px; padding: 12px 20px; font-size: 15px;
      font-weight: 600; color: #1a1005;
      background: linear-gradient(90deg, var(--accent), var(--accent-2));
      transition: transform .08s, filter .15s;
    }
    form.add button:hover { filter: brightness(1.07); }
    form.add button:active { transform: translateY(1px); }
    ul.items { list-style: none; margin: 0; padding: 0; display: flex; flex-direction: column; gap: 8px; }
    li.item {
      display: flex; align-items: center; justify-content: space-between; gap: 12px;
      background: var(--bg); border: 1px solid var(--border); border-radius: 10px;
      padding: 12px 14px;
    }
    li.item .item-name { font-size: 15px; word-break: break-word; }
    li.item time { font-family: ui-monospace, monospace; font-size: 12px; color: var(--muted); flex: 0 0 auto; }
    li.item.empty { color: var(--muted); justify-content: center; font-style: italic; }

    footer {
      margin-top: 34px; color: var(--muted); font-size: 13px; text-align: center;
    }
    footer code {
      font-family: ui-monospace, monospace; color: var(--text);
      background: var(--panel); border: 1px solid var(--border);
      border-radius: 6px; padding: 1px 6px;
    }
    a { color: var(--accent-2); text-decoration: none; }
    a:hover { text-decoration: underline; }
  </style>
</head>
<body>
  <main class="wrap">
    <span class="badge"><span class="pulse"></span>live on the homelab platform</span>
    <h1>Meet <span class="name">__SERVICE__</span></h1>
    <p class="lede">A tiny Rust + SQLite service — and every arrow in a production-grade
      delivery pipeline already points at it. Nothing below is aspirational; it's how this
      page got in front of you.</p>
    __GREETING__

    <section class="grid">
      <div class="card">
        <h3><span class="ic"><svg viewBox="0 0 24 24"><path d="M4 12l5 5L20 6"/></svg></span>Gated CI/CD</h3>
        <p>Every push runs tests, a RustSec dependency audit, and a Trivy image scan before it can merge or deploy.</p>
      </div>
      <div class="card">
        <h3><span class="ic"><svg viewBox="0 0 24 24"><path d="M12 3l7 4v5c0 5-3.5 7.5-7 9-3.5-1.5-7-4-7-9V7z"/></svg></span>Secrets from Vault</h3>
        <p>Config and credentials are pulled from HashiCorp Vault at boot — none of it lives in the image or the repo.</p>
      </div>
      <div class="card">
        <h3><span class="ic"><svg viewBox="0 0 24 24"><path d="M3 12h4l3 8 4-16 3 8h4"/></svg></span>Metrics &amp; alerts</h3>
        <p>Exposes Prometheus metrics at <code style="all:unset;font-family:monospace">/metrics</code>, charted in Grafana and alerted on when it goes dark.</p>
      </div>
      <div class="card">
        <h3><span class="ic"><svg viewBox="0 0 24 24"><path d="M4 6h16M4 12h16M4 18h10"/></svg></span>Centralised logs</h3>
        <p>Structured JSON logs stream to Loki via the Docker driver — searchable next to every other service.</p>
      </div>
      <div class="card">
        <h3><span class="ic"><svg viewBox="0 0 24 24"><circle cx="12" cy="12" r="9"/><path d="M3 12h18M12 3c3 3.5 3 14 0 18M12 3c-3 3.5-3 14 0 18"/></svg></span>Public via Cloudflare</h3>
        <p>Reached the internet through its own Cloudflare Tunnel — one tunnel, one service, locked to one port.</p>
      </div>
      <div class="card">
        <h3><span class="ic"><svg viewBox="0 0 24 24"><rect x="4" y="4" width="16" height="16" rx="3"/><path d="M4 10h16"/></svg></span>Network-isolated</h3>
        <p>Its own Docker network plus a read-only path to Vault — no lateral route to any neighbour service.</p>
      </div>
      <div class="card">
        <h3><span class="ic"><svg viewBox="0 0 24 24"><ellipse cx="12" cy="6" rx="8" ry="3"/><path d="M4 6v12c0 1.7 3.6 3 8 3s8-1.3 8-3V6"/><path d="M4 12c0 1.7 3.6 3 8 3s8-1.3 8-3"/></svg></span>DR &amp; backups, out of the box</h3>
        <p>One command snapshots every volume and secret; another restores it. The recovery runbook for every failure this stack has actually had is already written down.</p>
      </div>
      <div class="card">
        <h3><span class="ic"><svg viewBox="0 0 24 24"><path d="M12 3l1.5 4.5L18 9l-4.5 1.5L12 15l-1.5-4.5L6 9l4.5-1.5z"/><path d="M19 15l.7 2.1L22 18l-2.3.9L19 21l-.7-2.1L16 18l2.3-.9z"/></svg></span>Claude runs it, not just built it</h3>
        <p>Scheduled backups, log-driven bug fixes, alert response, dependency bumps — the same agent that stood this stack up can operate it, locally, on a schedule you set.</p>
      </div>
    </section>

    <section class="demo">
      <div class="demo-head">
        <h2>Try it — the SQLite demo</h2>
        <span class="count">__COUNT__ rows</span>
      </div>
      <form class="add" method="post" action="/items">
        <input type="text" name="name" placeholder="Type something and hit Add…" required autofocus>
        <button type="submit">Add</button>
      </form>
      <ul class="items">__ITEMS__</ul>
    </section>

    <footer>
      Forked from <code>_template-rust-service</code> ·
      copy it with <code>scripts/new-service-from-template.sh</code> to ship your own.
    </footer>
  </main>
</body>
</html>
"##;

async fn create_item(State(db): State<Db>, Form(new_item): Form<NewItem>) -> Redirect {
    let conn = db.lock().expect("db lock poisoned");
    conn.execute("INSERT INTO items (name) VALUES (?1)", [&new_item.name])
        .expect("failed to insert item");
    tracing::info!(name = %new_item.name, "inserted item");
    Redirect::to("/")
}

fn html_escape(s: &str) -> String {
    s.replace('&', "&amp;").replace('<', "&lt;").replace('>', "&gt;")
}
