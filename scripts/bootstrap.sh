#!/usr/bin/env bash
# bootstrap.sh — clone HyperFrames, install deps, build prerequisite packages,
# drop a sample project into the studio's data dir, and start the dev server.
#
# Usage:
#   ./scripts/bootstrap.sh                       # full setup + start dev server
#   ./scripts/bootstrap.sh --no-clone            # use an existing ./hyperframes checkout
#   ./scripts/bootstrap.sh --no-start            # set up only, don't start the dev server
#   ./scripts/bootstrap.sh --sample symlink|copy # how to install the sample project (default: symlink)
#
# Requirements: Node 22+, Bun 1.3+, FFmpeg, git. See README.md for full prereqs.

set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
HF_SRC="${HF_SRC:-$ROOT/hyperframes}"
STUDIO_DATA_DIR="$HF_SRC/packages/studio/data/projects"
SAMPLE_SRC="$ROOT/sample-project"

CLONE=1
START=1
SAMPLE_MODE="symlink"

while [[ $# -gt 0 ]]; do
  case "$1" in
    --no-clone) CLONE=0; shift ;;
    --no-start) START=0; shift ;;
    --sample)   SAMPLE_MODE="$2"; shift 2 ;;
    -h|--help)
      sed -n '2,12p' "$0" | sed 's/^# \{0,1\}//'
      exit 0 ;;
    *) echo "unknown arg: $1" >&2; exit 2 ;;
  esac
done

log()  { printf '\033[1;36m[bootstrap]\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33m[bootstrap]\033[0m %s\n' "$*" >&2; }
die()  { printf '\033[1;31m[bootstrap]\033[0m %s\n' "$*" >&2; exit 1; }

# ── 1. Tooling checks ────────────────────────────────────────────────────────
command -v node   >/dev/null || die "Node.js not found. Install Node 22+."
command -v bun    >/dev/null || die "Bun not found. Install from https://bun.sh"
command -v ffmpeg >/dev/null || die "FFmpeg not found. Install FFmpeg 5+."

node_major="$(node -p 'process.versions.node.split(".")[0]')"
[[ "$node_major" -ge 22 ]] || die "Node 22+ required, found Node $node_major."

log "Tooling OK: Node $(node -v), Bun $(bun -v), FFmpeg $(ffmpeg -version | head -1 | awk '{print $3}')"

# ── 2. Clone (or verify existing checkout) ───────────────────────────────────
if [[ "$CLONE" -eq 1 ]]; then
  if [[ -d "$HF_SRC" ]]; then
    warn "$HF_SRC already exists — skipping clone. Use --no-clone to suppress this warning."
  else
    log "Cloning HeyGen HyperFrames (depth 1)…"
    # Skip LFS smudge: golden MP4 baselines under packages/producer/tests are ~240MB
    # and aren't needed for running the Studio frontend.
    GIT_LFS_SKIP_SMUDGE=1 git clone --depth 1 \
      https://github.com/heygen-com/hyperframes.git "$HF_SRC"
  fi
else
  [[ -d "$HF_SRC" ]] || die "--no-clone set but $HF_SRC does not exist."
fi

# ── 3. Install deps (skip puppeteer's Chrome download — see README) ──────────
log "Running bun install (PUPPETEER_SKIP_DOWNLOAD=true)…"
(
  cd "$HF_SRC"
  PUPPETEER_SKIP_DOWNLOAD=true bun install
)

# ── 4. Build prerequisite workspace packages in dependency order ─────────────
# The Studio dev server imports @hyperframes/studio-server via esbuild, which
# doesn't honour the package's `bun` export condition, so a built dist/ is required.
log "Building prerequisite packages: parsers, lint, core, studio-server…"
(
  cd "$HF_SRC"
  bun run --filter @hyperframes/parsers       build
  bun run --filter @hyperframes/lint          build
  bun run --filter @hyperframes/core          build
  bun run --filter @hyperframes/studio-server build
)

# ── 5. Install the sample project so the Studio has something to open ────────
log "Installing sample project into $STUDIO_DATA_DIR (mode: $SAMPLE_MODE)…"
mkdir -p "$STUDIO_DATA_DIR"
target="$STUDIO_DATA_DIR/sample"
if [[ -e "$target" || -L "$target" ]]; then
  rm -rf "$target"
fi
case "$SAMPLE_MODE" in
  symlink)
    ln -s "$SAMPLE_SRC" "$target"
    ;;
  copy)
    cp -r "$SAMPLE_SRC" "$target"
    ;;
  *)
    die "unknown --sample mode: $SAMPLE_MODE (use symlink|copy)"
    ;;
esac

# ── 6. Render-engine Chrome (optional, only needed for MP4 rendering) ────────
#
# The Studio dev server itself does NOT need a headless Chrome — that's only
# required by @hyperframes/producer for actual MP4 rendering. If you want to
# render from the Studio's Render button, point Puppeteer at a system Chrome:
#
#   export PUPPETEER_EXECUTABLE_PATH=/path/to/chrome
#   # or set PRODUCER_HEADLESS_SHELL_PATH (read by vite.adapter.ts)
#
# We attempt to auto-detect one of the common locations below.
if [[ -z "${PUPPETEER_EXECUTABLE_PATH:-}" ]]; then
  for candidate in \
    /usr/bin/google-chrome \
    /usr/bin/google-chrome-stable \
    /usr/bin/chromium \
    /usr/bin/chromium-browser \
    /home/z/.agent-browser/browsers/chrome-*/chrome; do
    if [[ -x "$candidate" ]]; then
      log "Found Chrome at: $candidate"
      log "  → export PUPPETEER_EXECUTABLE_PATH=$candidate before rendering MP4s."
      break
    fi
  done
fi

# ── 7. Start the Studio dev server ───────────────────────────────────────────
if [[ "$START" -eq 1 ]]; then
  log "Starting Studio dev server on http://localhost:5190/ …"
  log "Press Ctrl+C to stop. The sample project appears at /project/sample."
  (
    cd "$HF_SRC/packages/studio"
    exec bun run dev
  )
else
  log "Setup complete. Start the Studio with:"
  log "    cd $HF_SRC/packages/studio && bun run dev"
  log "Then open http://localhost:5190/ and select the 'sample' project."
fi
