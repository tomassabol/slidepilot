#!/bin/bash
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
source "$root/scripts/common.sh"
load_runtime_arn "$root"
exec "$root/cli/.build/debug/slidepilot" "$@" --remote
