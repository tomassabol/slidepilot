#!/bin/bash
# Opt-in live integration. Only run when a temporary presentation may take focus.
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/common.sh
load_runtime_arn "$PWD"

run_live_test() {
  SLIDEPILOT_KEYNOTE_TEST=1 SLIDEPILOT_TEST_PCM="$1" swift test --package-path cli --filter KeynoteSmokeTests
}

with_sample_audio run_live_test
