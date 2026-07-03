#!/usr/bin/env bash
# Checks every service in the stack is up and responding. Run after
# `docker compose up -d` (root or per-service) to verify a phase before
# moving to the next one.
set -uo pipefail

pass=0
fail=0

check() {
  local name="$1" url="$2"
  if curl -fsS -o /dev/null --max-time 5 "$url"; then
    echo "OK    $name  ($url)"
    pass=$((pass + 1))
  else
    echo "FAIL  $name  ($url)"
    fail=$((fail + 1))
  fi
}

check_container() {
  local name="$1"
  if docker inspect -f '{{.State.Running}}' "$name" 2>/dev/null | grep -q true; then
    echo "OK    $name  (container running)"
    pass=$((pass + 1))
  else
    echo "FAIL  $name  (container not running)"
    fail=$((fail + 1))
  fi
}

echo "-- HTTP endpoints (local ports, before Cloudflare) --"
check "gitea"      "http://localhost:3000/api/healthz"
check "portainer"  "http://localhost:9000/api/status"
check "grafana"    "http://localhost:3001/api/health"
check "prometheus" "http://localhost:9090/-/healthy"

echo ""
echo "-- Vault (must be unsealed with no manual step) --"
if curl -fsS --max-time 5 http://localhost:8200/v1/sys/health | grep -q '"sealed":false'; then
  echo "OK    vault  (unsealed)"
  pass=$((pass + 1))
else
  echo "FAIL  vault  (sealed or unreachable)"
  fail=$((fail + 1))
fi

echo ""
echo "-- Containers without an HTTP health endpoint --"
check_container "act_runner"
check_container "act-runner-docker-proxy"
check_container "docker-socket-proxy"
check_container "loki"

echo ""
echo "-- Services forked from the template (from Prometheus's target list) --"
# Anything Prometheus is configured to scrape should be up; this reuses the
# same source of truth the scrape-target-down alert watches.
targets=$(curl -fsS --max-time 5 "http://localhost:9090/api/v1/targets" 2>/dev/null \
  | python3 -c "import json,sys; [print(t['labels'].get('service',''), t['health']) for t in json.load(sys.stdin)['data']['activeTargets'] if t['labels'].get('job')=='service-metrics']" 2>/dev/null)
if [ -n "$targets" ]; then
  while read -r svc health; do
    if [ "$health" = "up" ]; then
      echo "OK    $svc  (scrape target up)"
      pass=$((pass + 1))
    else
      echo "FAIL  $svc  (scrape target $health)"
      fail=$((fail + 1))
    fi
  done <<< "$targets"
else
  echo "SKIP  (prometheus unreachable or no service targets configured)"
fi

echo ""
echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
