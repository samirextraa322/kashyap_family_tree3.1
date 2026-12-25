#!/bin/bash
# The app's own API client and screens against the compiled API on this computer,
# with a made-up family. Usage: scripts/real-journey.sh [--no-build] [extra flutter test args]
# Run it directly (not through kft-heavy.sh): it queues its heavy steps itself.
# Needs the local PostgreSQL and Redis under ~/.cache (see ~/.cache/kft-pg/dbtest.sh).
# One file only: RJ_TESTS=test/real_journey/join_together_test.dart scripts/real-journey.sh --no-build
# Output: the request log with times and query counts in $RJ_OUT (default: a new temp folder).
set -u
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
HEAVY="$HOME/.cache/kft-heavy.sh"; [ -x "$HEAVY" ] || HEAVY=env
FLUTTER="${FLUTTER:-$HOME/.cache/kft-flutter/flutter/bin/flutter}"
P="$HOME/.cache/kft-pg"; N="$P/pkg/package/native"

BUILD=1; [ "${1:-}" = "--no-build" ] && { BUILD=0; shift; }
if [ "$BUILD" = 1 ]; then
  for package in contracts localization test-fixtures; do
    (cd "$ROOT/packages/$package" && "$HEAVY" ../../services/api/node_modules/.bin/tsc) || exit 1
  done
  (cd "$ROOT/services/api" && rm -rf dist tsconfig.build.tsbuildinfo && "$HEAVY" ./node_modules/.bin/nest build) || exit 1
fi

# Each file starts from an empty database, so one file's family news or events
# cannot crowd another's Home.
if [ -z "${RJ_TESTS:-}" ]; then
  ALL=0; OUT="${RJ_OUT:-$(mktemp -d)}"
  for file in "$ROOT"/apps/mobile/test/real_journey/*_test.dart; do
    name="$(basename "$file")"
    RJ_TESTS="test/real_journey/$name" RJ_OUT="$OUT/${name%_test.dart}" "$0" --no-build "$@" || ALL=1
  done
  exit $ALL
fi

# PostgreSQL and Redis are shared with the database tests, so they are left running.
if ! LD_LIBRARY_PATH=$N/lib $N/bin/pg_ctl -D $P/data status >/dev/null; then
  LD_LIBRARY_PATH=$N/lib $N/bin/pg_ctl -D $P/data -w -l $P/log -o "-p 55432 -c listen_addresses=127.0.0.1 -c unix_socket_directories='' -c shared_buffers=64MB -c fsync=off -c synchronous_commit=off -c full_page_writes=off -c max_connections=60" start || exit 1
fi
(exec 3<>/dev/tcp/127.0.0.1/56379) 2>/dev/null || ~/.cache/kft-redis/src/redis-7.4.12/src/redis-server --bind 127.0.0.1 --port 56379 --save "" --appendonly no --maxmemory 64mb --daemonize yes >/dev/null

free_port() { node -e 'const s=require("net").createServer().listen(0,"127.0.0.1",()=>{console.log(s.address().port);s.close()})'; }
RJ_OUT="${RJ_OUT:-$(mktemp -d)}"; mkdir -p "$RJ_OUT/media"; : > "$RJ_OUT/requests.jsonl"
export DB_HOST=127.0.0.1 DB_PORT=55432 DB_USER=postgres DB_PASSWORD=unused DB_NAME="kft_real_journey_$$"
export REDIS_URL=redis://127.0.0.1:56379/13 PORT="$(free_port)" RJ_CONTROL_PORT="$(free_port)"
export RJ_MEDIA_DIR="$RJ_OUT/media" RJ_REQUEST_LOG="$RJ_OUT/requests.jsonl"
SERVER=
cleanup() {
  [ -n "$SERVER" ] && kill "$SERVER" 2>/dev/null && wait "$SERVER" 2>/dev/null
  node "$ROOT/scripts/real-journey-server.js" drop
  rm -rf "$RJ_MEDIA_DIR"
}
trap cleanup EXIT
node "$ROOT/scripts/real-journey-server.js" create || exit 1
(cd "$ROOT/services/api" && node -e 'const R=require("ioredis");const r=new R(process.env.REDIS_URL);r.flushdb().then(()=>r.quit())') || exit 1
NODE_OPTIONS=--max-old-space-size=400 node "$ROOT/scripts/real-journey-server.js" serve > "$RJ_OUT/server.log" 2>&1 &
SERVER=$!
for _ in $(seq 120); do
  curl -sf "http://127.0.0.1:$PORT/health/ready" >/dev/null && break
  kill -0 "$SERVER" 2>/dev/null || { tail -40 "$RJ_OUT/server.log"; exit 1; }
  sleep 1
done
curl -sf "http://127.0.0.1:$PORT/health/ready" >/dev/null || { tail -40 "$RJ_OUT/server.log"; exit 1; }
echo "API on port $PORT, logs in $RJ_OUT"

(cd "$ROOT/apps/mobile" && "$HEAVY" "$FLUTTER" test --no-pub --suppress-analytics --concurrency=1 \
  --dart-define=REAL_JOURNEY_API="http://127.0.0.1:$PORT" \
  --dart-define=REAL_JOURNEY_CONTROL="http://127.0.0.1:$RJ_CONTROL_PORT" \
  --dart-define=ENABLE_EMAIL_PILOT=true \
  "$@" "$RJ_TESTS")
STATUS=$?

node - "$RJ_OUT/requests.jsonl" <<'JS'
const rows = require('fs').readFileSync(process.argv[2], 'utf8').trim().split('\n').filter(Boolean).map(JSON.parse);
const worst = new Map();
for (const r of rows) {
  const key = `${r.method} ${r.path}`;
  const at = worst.get(key) || { n: 0, ms: 0, queries: 0 };
  worst.set(key, { n: at.n + 1, ms: Math.max(at.ms, r.ms), queries: Math.max(at.queries, r.queries) });
}
console.log(`\n${rows.length} requests. Over 300 ms or over 25 queries (worst of each):`);
for (const [key, v] of [...worst].sort((a, b) => b[1].ms - a[1].ms)) {
  if (v.ms > 300 || v.queries > 25) console.log(`  ${Math.round(v.ms)} ms  ${v.queries} queries  x${v.n}  ${key}`);
}
console.log('Server errors:', rows.filter((r) => r.status >= 500).map((r) => `${r.status} ${r.method} ${r.path}`));
JS
exit $STATUS
