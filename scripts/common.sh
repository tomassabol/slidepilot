#!/bin/bash

load_runtime_arn() {
  local outputs="$1/infra/cdk.out/outputs.json"
  if [[ -z "${SLIDEPILOT_RUNTIME_ARN:-}" ]]; then
    if [[ ! -f "$outputs" ]]; then
      echo "Set SLIDEPILOT_RUNTIME_ARN or deploy the CDK stack first." >&2
      return 1
    fi
    SLIDEPILOT_RUNTIME_ARN=$(node -p 'require(process.argv[1]).SlidePilot.RuntimeArn' "$outputs")
  fi
  export SLIDEPILOT_RUNTIME_ARN
}

with_sample_audio() (
  local work
  work=$(mktemp -d)
  trap 'rm -f "$work/sample.aiff" "$work/sample.pcm"; rmdir "$work"' EXIT
  say -o "$work/sample.aiff" "Each consumer subscribes independently. This decouples producers from consumers."
  ffmpeg -loglevel error -i "$work/sample.aiff" -af 'apad=pad_dur=6' -ar 16000 -ac 1 -f s16le "$work/sample.pcm"
  "$@" "$work/sample.pcm"
)
