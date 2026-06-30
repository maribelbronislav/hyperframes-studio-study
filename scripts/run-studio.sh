#!/usr/bin/env bash
# run-studio.sh — convenience launcher for the HyperFrames Studio dev server.
# Assumes bootstrap.sh has already been run at least once.

set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
HF_SRC="${HF_SRC:-$ROOT/hyperframes}"

if [[ ! -d "$HF_SRC" ]]; then
  echo "HyperFrames checkout not found at $HF_SRC" >&2
  echo "Run ./scripts/bootstrap.sh first." >&2
  exit 1
fi

if [[ ! -d "$HF_SRC/packages/studio-server/dist" ]]; then
  echo "Prerequisite packages not built. Re-running bootstrap build phase…"
  (
    cd "$HF_SRC"
    bun run --filter @hyperframes/parsers       build
    bun run --filter @hyperframes/lint          build
    bun run --filter @hyperframes/core          build
    bun run --filter @hyperframes/studio-server build
  )
fi

echo "Starting HyperFrames Studio on http://localhost:5190/"
echo "Open the 'sample' project to verify the setup."
cd "$HF_SRC/packages/studio"
exec bun run dev
