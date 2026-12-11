#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -f "$work/sample.aiff" "$work/sample.pcm"; rmdir "$work"' EXIT
say -o "$work/sample.aiff" "Each consumer subscribes independently. This decouples producers from consumers."
ffmpeg -loglevel error -i "$work/sample.aiff" -af 'apad=pad_dur=6' -ar 16000 -ac 1 -f s16le "$work/sample.pcm"
cli/.build/debug/slidepilot probe --pcm "$work/sample.pcm" "$@"
