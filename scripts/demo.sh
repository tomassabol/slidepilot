#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
export PORT="${PORT:-18763}"
node runtime/dist/server.js &
runtime_pid=$!
trap 'kill "$runtime_pid" 2>/dev/null || true' EXIT
for attempt in {1..50}; do
  kill -0 "$runtime_pid" 2>/dev/null || { echo "Runtime failed to start." >&2; exit 1; }
  if curl --silent --fail --max-time 1 "http://127.0.0.1:$PORT/ping" >/dev/null; then
    cli/.build/debug/slidepilot demo
    exit 0
  fi
  sleep 0.1
done
echo "Runtime did not become ready." >&2
exit 1
