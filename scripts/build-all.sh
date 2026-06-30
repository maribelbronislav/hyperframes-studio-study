#!/usr/bin/env bash
# build-all.sh — build every workspace package (parsers, lint, core, engine,
# producer, player, studio, shader-transitions, aws-lambda, gcp-cloud-run, sdk,
# cli). Use this after pulling upstream changes to HyperFrames.
#
# NOTE: building @hyperframes/engine and @hyperframes/producer requires a
# working Puppeteer/Chrome setup only if you intend to *run* renders. The build
# itself just bundles TypeScript.

set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
HF_SRC="${HF_SRC:-$ROOT/hyperframes}"

if [[ ! -d "$HF_SRC" ]]; then
  echo "HyperFrames checkout not found at $HF_SRC" >&2
  echo "Run ./scripts/bootstrap.sh first." >&2
  exit 1
fi

cd "$HF_SRC"
echo "Building all packages (this can take 1-2 minutes)…"
PUPPETEER_SKIP_DOWNLOAD=true bun run build
echo "Done."
