#!/usr/bin/env bash
# render-sample.sh — render the sample project to MP4 using the HyperFrames CLI.
# Requires PUPPETEER_EXECUTABLE_PATH to point at a system Chrome (see bootstrap.sh).
#
# Usage:
#   ./scripts/render-sample.sh                # render sample project to ./out/sample.mp4
#   ./scripts/render-sample.sh my-project     # render a different project under hyperframes/packages/studio/data/projects
#   OUT_DIR=./renders ./scripts/render-sample.sh   # custom output location

set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
HF_SRC="${HF_SRC:-$ROOT/hyperframes}"
PROJECT_ID="${1:-sample}"
OUT_DIR="${OUT_DIR:-$ROOT/renders}"
STUDIO_DATA="$HF_SRC/packages/studio/data/projects"
PROJECT_DIR="$STUDIO_DATA/$PROJECT_ID"

if [[ ! -d "$PROJECT_DIR" ]]; then
  echo "Project '$PROJECT_ID' not found in $STUDIO_DATA" >&2
  echo "Available projects:" >&2
  ls -1 "$STUDIO_DATA" 2>/dev/null | sed 's/^/  /' >&2
  exit 1
fi

if [[ -z "${PUPPETEER_EXECUTABLE_PATH:-}" && -z "${PRODUCER_HEADLESS_SHELL_PATH:-}" ]]; then
  echo "Warning: PUPPETEER_EXECUTABLE_PATH not set." >&2
  echo "The producer needs a headless Chrome to render. Auto-detecting…" >&2
  for candidate in \
    /usr/bin/google-chrome \
    /usr/bin/google-chrome-stable \
    /usr/bin/chromium \
    /usr/bin/chromium-browser \
    /home/z/.agent-browser/browsers/chrome-*/chrome; do
    if [[ -x "$candidate" ]]; then
      export PUPPETEER_EXECUTABLE_PATH="$candidate"
      echo "  Using $candidate" >&2
      break
    fi
  done
  [[ -n "${PUPPETEER_EXECUTABLE_PATH:-}" ]] || { echo "No Chrome found. Install Chromium or set PUPPETEER_EXECUTABLE_PATH."; exit 1; }
fi

mkdir -p "$OUT_DIR"
OUT_FILE="$OUT_DIR/$PROJECT_ID.mp4"
echo "Rendering $PROJECT_DIR → $OUT_FILE"

# The CLI ships in packages/cli. We invoke it directly via bun rather than
# relying on `npx hyperframes`, which would pull a published version.
cd "$HF_SRC"
exec bun run --filter @hyperframes/cli start -- \
  render \
  --project "$PROJECT_DIR" \
  --output "$OUT_FILE" \
  --quality standard \
  --fps 30
