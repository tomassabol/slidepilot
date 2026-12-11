#!/bin/bash
# Opt-in live integration. Only run when a temporary presentation may take focus.
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ -z "${SLIDEPILOT_RUNTIME_ARN:-}" ]]; then
  export SLIDEPILOT_RUNTIME_ARN
  SLIDEPILOT_RUNTIME_ARN=$(node -p 'require("./infra/cdk.out/outputs.json").SlidePilot.RuntimeArn')
fi
work=$(mktemp -d)
trap 'rm -f "$work/sample.aiff" "$work/sample.pcm"; rmdir "$work"' EXIT
say -o "$work/sample.aiff" "Each consumer subscribes independently. This decouples producers from consumers."
ffmpeg -loglevel error -i "$work/sample.aiff" -af 'apad=pad_dur=6' -ar 16000 -ac 1 -f s16le "$work/sample.pcm"
SLIDEPILOT_KEYNOTE_TEST=1 SLIDEPILOT_TEST_PCM="$work/sample.pcm" swift test --package-path cli --filter KeynoteSmokeTests
