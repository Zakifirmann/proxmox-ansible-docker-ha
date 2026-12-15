#!/usr/bin/env bash
set -euo pipefail

LB_IP="${1:-192.168.100.210}"
MONITOR_IP="${2:-${MONITOR_IP:-192.168.100.214}}"
REQUIRE_MONITOR=0
if [[ $# -ge 2 ]]; then
  REQUIRE_MONITOR=1
fi
REQUEST_COUNT=6
MIN_HEALTHY_BACKENDS=2

tmp_dir="$(mktemp -d)"
trap 'rm -rf "$tmp_dir"' EXIT
backends_file="$tmp_dir/backends.txt"
: > "$backends_file"

fetch_status() {
  local url="$1"
  local out_file="$2"
  local hdr_file="${3:-}"
  local suppress_err="${4:-0}"
  local code=""
  local curl_args=(-sS -o "$out_file" -w "%{http_code}" --max-time 5)

  if [[ -n "$hdr_file" ]]; then
    curl_args+=(-D "$hdr_file")
  fi

  if [[ "$suppress_err" -eq 1 ]]; then
    code="$(curl "${curl_args[@]}" "$url" 2>/dev/null)" || true
  else
    code="$(curl "${curl_args[@]}" "$url")" || true
  fi

  printf '%s' "${code:-000}"
}

printf '==> Checking Load Balancer health endpoint: http://%s/lb-health\n' "$LB_IP"
health_status="$(fetch_status "http://${LB_IP}/lb-health" "$tmp_dir/lb-health.txt")"
if [[ "$health_status" != "200" ]]; then
  printf 'ERROR: /lb-health returned HTTP %s (expected 200)\n' "$health_status" >&2
  exit 1
fi
printf '    /lb-health -> HTTP %s (%s)\n\n' "$health_status" "$(tr -d '\r\n' < "$tmp_dir/lb-health.txt")"

printf '==> Sending %d round-robin requests to http://%s/\n' "$REQUEST_COUNT" "$LB_IP"
printf '%-5s %-8s %-18s %-22s\n' "Req#" "Status" "Served By" "X-Served-By"
printf '%-5s %-8s %-18s %-22s\n' "----" "------" "---------" "-----------"

failures=0

for i in $(seq 1 "$REQUEST_COUNT"); do
  hdr_file="$tmp_dir/headers_${i}.txt"
  body_file="$tmp_dir/body_${i}.html"

  http_code="$(fetch_status "http://${LB_IP}/" "$body_file" "$hdr_file")"
  x_served_by="$(grep -i '^x-served-by:' "$hdr_file" | head -n1 | sed -E 's/^[^:]+:[[:space:]]*//' | tr -d '\r\n' || true)"
  served_by="$(sed -E 's/<[^>]+>//g' "$body_file" | sed -nE 's/.*Served by:[[:space:]]*([A-Za-z0-9._-]+).*/\1/p' | head -n1 || true)"

  [[ -z "$x_served_by" ]] && x_served_by="missing"
  [[ -z "$served_by" ]] && served_by="unknown"

  printf '%-5s %-8s %-18s %-22s\n' "$i" "$http_code" "$served_by" "$x_served_by"

  if [[ "$http_code" != "200" || "$served_by" == "unknown" || "$x_served_by" == "missing" ]]; then
    failures=$((failures + 1))
  else
    printf '%s\n' "$served_by" >> "$backends_file"
  fi
done

printf '\n==> Backend Distribution Summary\n'
printf '%-18s %-10s\n' "Backend" "Hits"
printf '%-18s %-10s\n' "-------" "----"
distinct_count=0
if [[ -s "$backends_file" ]]; then
  while read -r count backend; do
    printf '%-18s %-10s\n' "$backend" "$count"
    distinct_count=$((distinct_count + 1))
  done < <(sort "$backends_file" | uniq -c)
fi

printf '\nDistinct healthy backends: %d (minimum required: %d)\n' "$distinct_count" "$MIN_HEALTHY_BACKENDS"

if (( failures > 0 )); then
  printf 'ERROR: %d request(s) failed or returned incomplete backend metadata.\n' "$failures" >&2
  exit 1
fi

if (( distinct_count < MIN_HEALTHY_BACKENDS )); then
  printf 'ERROR: Expected at least %d distinct healthy backends, got %d.\n' "$MIN_HEALTHY_BACKENDS" "$distinct_count" >&2
  exit 1
fi

printf 'PASS: Load balancer and backend rotation verified.\n'

printf '\n==> Checking Observability Stack on %s\n' "$MONITOR_IP"
suppress_mon_err=1
if [[ "$REQUIRE_MONITOR" -eq 1 ]]; then
  suppress_mon_err=0
fi
prom_status="$(fetch_status "http://${MONITOR_IP}:9090/-/ready" "$tmp_dir/prom-ready.txt" "" "$suppress_mon_err")"
graf_status="$(fetch_status "http://${MONITOR_IP}:3000/api/health" "$tmp_dir/graf-health.txt" "" "$suppress_mon_err")"

if [[ "$prom_status" == "200" ]]; then
  printf '    Prometheus (/-/ready)       -> HTTP %s\n' "$prom_status"
elif [[ "$REQUIRE_MONITOR" -eq 1 || "$prom_status" != "000" ]]; then
  printf 'ERROR: Prometheus readiness check failed (HTTP %s)\n' "$prom_status" >&2
  exit 1
else
  printf '    Prometheus (/-/ready)       -> skipped (host %s unreachable)\n' "$MONITOR_IP"
fi

if [[ "$graf_status" == "200" ]]; then
  printf '    Grafana (/api/health)       -> HTTP %s\n' "$graf_status"
elif [[ "$REQUIRE_MONITOR" -eq 1 || "$graf_status" != "000" ]]; then
  printf 'ERROR: Grafana health check failed (HTTP %s)\n' "$graf_status" >&2
  exit 1
else
  printf '    Grafana (/api/health)       -> skipped (host %s unreachable)\n' "$MONITOR_IP"
fi
