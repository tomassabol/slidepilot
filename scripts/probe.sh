#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/common.sh
with_sample_audio cli/.build/debug/slidepilot probe "$@" --pcm
