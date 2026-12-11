#!/bin/bash
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
if [[ -z "${SLIDEPILOT_RUNTIME_ARN:-}" ]]; then
  outputs="$root/infra/cdk.out/outputs.json"
  if [[ ! -f "$outputs" ]]; then
    echo "Set SLIDEPILOT_RUNTIME_ARN or deploy the CDK stack first." >&2
    exit 1
  fi
  export SLIDEPILOT_RUNTIME_ARN
  SLIDEPILOT_RUNTIME_ARN=$(node -p 'require(process.argv[1]).SlidePilot.RuntimeArn' "$outputs")
fi
exec "$root/cli/.build/debug/slidepilot" "$@" --remote
