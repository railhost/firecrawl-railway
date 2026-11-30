#!/usr/bin/env bash
# Builds the images, starts the stack from docker-compose.yml and checks what a
# template user depends on: the API is locked without the key, the key works,
# a scrape works and goes through the Playwright service, a crawl
# finishes, the queue database has its cleanup jobs, and a finished crawl
# survives a restart. Used locally and by CI. Needs docker, curl, python3 and openssl.
set -euo pipefail

cd "$(dirname "$0")/.."
PORT="${SMOKE_PORT:-39300}"
BASE="http://127.0.0.1:$PORT"
TARGET="${SMOKE_TARGET:-https://example.com}"
export SMOKE_PORT="$PORT"
export SMOKE_API_KEY="fc-$(openssl rand -hex 16)"
export SMOKE_BULL_KEY="$(openssl rand -hex 16)"
WORK="$(mktemp -d)"

compose() { docker compose -p firecrawl-smoke -f docker-compose.yml "$@"; }

cleanup() {
  compose down -v --remove-orphans >/dev/null 2>&1 || true
  rm -rf "$WORK"
}
trap cleanup EXIT

fail() {
  echo "FAIL: $*" >&2
  [ -s "$WORK/body" ] && echo "Last response: $(head -c 600 "$WORK/body")" >&2
  compose logs --tail 80 firecrawl playwright >&2 || true
  exit 1
}

# Usage: status [curl options] <path>. Prints the HTTP status code.
status() {
  local path="${!#}" opts=("${@:1:$#-1}")
  curl -s -o /dev/null -w '%{http_code}' ${opts[@]+"${opts[@]}"} "$BASE$path" 2>/dev/null || true
}
# Usage: api <method> <path> [json body]. Sends the key; saves the body to $WORK/body.
api() {
  local args=(-s -o "$WORK/body" -w '%{http_code}' -X "$1" -H "Authorization: Bearer $SMOKE_API_KEY")
  [ $# -ge 3 ] && args+=(-H 'content-type: application/json' -d "$3")
  curl "${args[@]}" "$BASE$2" || true
}
# Usage: json <python expression on d>. Reads $WORK/body.
json() { PYTHONIOENCODING=utf-8 python3 -I -c "import json,sys; d=json.load(open(sys.argv[1])); print($1)" "$WORK/body"; }
# Usage: json_has <python expression on d> <text>. Not a pipe: grep -q would cut python off.
json_has() { json "$1" >"$WORK/value" 2>/dev/null && grep -qF "$2" "$WORK/value"; }

start() {
  compose up -d >/dev/null 2>&1 || { compose logs --tail 60 >&2; fail "containers did not start"; }
  for _ in $(seq 1 180); do
    [ "$(status /health/liveness)" = 200 ] && return 0
    sleep 1
  done
  fail "Firecrawl did not answer /health/liveness"
}

# Usage: scrape <json body>. Retries while the workers warm up.
scrape() {
  local code=""
  for _ in $(seq 1 10); do
    code="$(api POST /v2/scrape "$1")"
    [ "$code" = 200 ] && return 0
    sleep 3
  done
  echo "HTTP $code: $(head -c 400 "$WORK/body")" >&2
  return 1
}

if [ -z "${SKIP_BUILD:-}" ]; then
  compose build
fi
compose down -v --remove-orphans >/dev/null 2>&1 || true

echo "== versions match"
image_sha="$(docker run --rm --entrypoint printenv firecrawl-smoke:latest FIRECRAWL_BUILD_SHA)"
for f in playwright/Dockerfile postgres/Dockerfile; do
  [ "$(sed -n 's/^ARG FIRECRAWL_SHA=//p' "$f")" = "$image_sha" ] \
    || fail "$f pins a different commit than the API image ($image_sha)"
done
echo "Firecrawl $(sed -n 's/^ARG FIRECRAWL_VERSION=//p' Dockerfile) at ${image_sha:0:12}"

echo "== first boot"
start
[ "$(compose exec -T firecrawl stat -c %U /proc/1)" = node ] || fail "Firecrawl is not running as the unprivileged user"
[ "$(compose exec -T playwright stat -c %U /proc/1)" = node ] || fail "Playwright is not running as the unprivileged user"

echo "== the API needs the key"
body="{\"url\":\"$TARGET\"}"
[ "$(status -X POST -H 'content-type: application/json' -d "$body" /v2/scrape)" = 401 ] \
  || fail "scrape works without a key"
[ "$(status -X POST -H 'Authorization: Bearer fc-wrong-key-0000000000' -H 'content-type: application/json' -d "$body" /v2/scrape)" = 401 ] \
  || fail "scrape works with a wrong key"
[ "$(status -X POST -H 'content-type: application/json' -d "$body" /v2/crawl)" = 401 ] \
  || fail "crawl works without a key"
[ "$(status /v2/crawl/00000000-0000-0000-0000-000000000000)" = 401 ] \
  || fail "crawl status works without a key"
[ "$(status /admin/wrong-key/queues)" != 200 ] || fail "the queue dashboard opens with a wrong key"
[ "$(status "/admin/$SMOKE_BULL_KEY/queues")" = 200 ] || fail "the queue dashboard does not open with BULL_AUTH_KEY"

echo "== scrape"
scrape "{\"url\":\"$TARGET\",\"formats\":[\"markdown\"]}" || fail "scrape with the key failed"
json_has "d['data']['markdown']" 'documentation examples' || fail "scrape returned no markdown"

echo "== the scrape went through the browser"
# Self-hosted Firecrawl prefers Playwright when it is configured.
compose logs playwright >"$WORK/playwright.log" 2>&1
grep -qF "Navigating to $TARGET" "$WORK/playwright.log" || fail "the Playwright service never loaded $TARGET"
grep -qF "Scrape successful" "$WORK/playwright.log" || fail "the Playwright service did not finish the scrape"

echo "== crawl"
[ "$(api POST /v2/crawl "{\"url\":\"$TARGET\",\"limit\":1}")" = 200 ] || fail "crawl did not start: $(head -c 400 "$WORK/body")"
crawl_id="$(json "d['id']")"
for _ in $(seq 1 90); do
  api GET "/v2/crawl/$crawl_id" >/dev/null
  [ "$(json "d.get('status')")" = completed ] && break
  sleep 2
done
[ "$(json "d.get('status')")" = completed ] || fail "crawl did not finish: $(head -c 400 "$WORK/body")"
json_has "d['data'][0]['markdown']" 'documentation examples' || fail "crawl returned no page"

echo "== queue cleanup jobs exist"
jobs="$(compose exec -T postgres psql -U postgres -d postgres -tAc 'select count(*) from cron.job')"
[ "${jobs:-0}" -gt 0 ] || fail "pg_cron has no NuQ jobs"

echo "== restart keeps finished crawls"
compose down >/dev/null 2>&1
start
code=""
for _ in $(seq 1 20); do
  code="$(api GET "/v2/crawl/$crawl_id")"
  [ "$code" = 200 ] && break
  sleep 2
done
[ "$code" = 200 ] || fail "crawl status failed after restart (HTTP $code)"
[ "$(json "d.get('status')")" = completed ] || fail "the crawl is not completed after restart"
json_has "d['data'][0]['markdown']" 'documentation examples' || fail "the crawl lost its page after restart"
[ "$(status -X POST -H 'content-type: application/json' -d "$body" /v2/scrape)" = 401 ] \
  || fail "the API is open after restart"

echo "PASS"
