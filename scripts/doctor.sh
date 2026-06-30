#!/usr/bin/env bash
# doctor.sh — verify the local dev environment is ready to run the Studio
# and render MP4s. Prints a checklist of what's set up and what's missing.

set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
HF_SRC="${HF_SRC:-$ROOT/hyperframes}"

ok()   { printf '  \033[1;32m✓\033[0m %s\n' "$*"; }
warn() { printf '  \033[1;33m!\033[0m %s\n' "$*"; }
miss() { printf '  \033[1;31m✗\033[0m %s\n' "$*"; }

echo "HyperFrames Studio environment doctor"
echo "====================================="

echo
echo "System tooling:"
if command -v node >/dev/null; then
  ok "Node $(node -v)"
  major=$(node -p 'process.versions.node.split(".")[0]')
  [[ "$major" -ge 22 ]] && ok "Node major ($major) >= 22" || warn "Node 22+ recommended, found $major"
else
  miss "Node.js — install Node 22+"
fi

if command -v bun >/dev/null; then ok "Bun $(bun -v)"; else miss "Bun — install from https://bun.sh"; fi
if command -v ffmpeg >/dev/null; then ok "FFmpeg $(ffmpeg -version | head -1 | awk '{print $3}')"; else miss "FFmpeg — install FFmpeg 5+"; fi
if command -v git >/dev/null; then ok "Git $(git --version | awk '{print $3}')"; else miss "Git"; fi

echo
echo "HyperFrames checkout:"
if [[ -d "$HF_SRC" ]]; then
  ok "Found at $HF_SRC"
  if [[ -d "$HF_SRC/.git" ]]; then
    cd "$HF_SRC"
    ok "On commit $(git log -1 --format='%h %s' 2>/dev/null | head -c 80)…"
  fi
else
  miss "Not found at $HF_SRC — run ./scripts/bootstrap.sh"
  exit 1
fi

echo
echo "Dependencies:"
if [[ -d "$HF_SRC/node_modules" ]]; then
  ok "node_modules present"
else
  miss "node_modules missing — run: cd $HF_SRC && PUPPETEER_SKIP_DOWNLOAD=true bun install"
fi

echo
echo "Built packages (required for Studio dev server):"
for pkg in parsers lint core studio-server; do
  if [[ -d "$HF_SRC/packages/$pkg/dist" ]]; then
    ok "@hyperframes/$pkg"
  else
    miss "@hyperframes/$pkg dist missing — run: bun run --filter @hyperframes/$pkg build"
  fi
done

echo
echo "Sample project:"
if [[ -e "$HF_SRC/packages/studio/data/projects/sample/index.html" ]]; then
  ok "Sample project installed at packages/studio/data/projects/sample"
else
  warn "Sample project not installed — run ./scripts/bootstrap.sh or copy sample-project/ there manually"
fi

echo
echo "Chrome for MP4 rendering (optional — only needed for render button):"
if [[ -n "${PUPPETEER_EXECUTABLE_PATH:-}" ]]; then
  ok "PUPPETEER_EXECUTABLE_PATH=$PUPPETEER_EXECUTABLE_PATH"
elif [[ -n "${PRODUCER_HEADLESS_SHELL_PATH:-}" ]]; then
  ok "PRODUCER_HEADLESS_SHELL_PATH=$PRODUCER_HEADLESS_SHELL_PATH"
else
  found=0
  for c in /usr/bin/google-chrome /usr/bin/google-chrome-stable /usr/bin/chromium /usr/bin/chromium-browser /home/z/.agent-browser/browsers/chrome-*/chrome; do
    if [[ -x "$c" ]]; then ok "Found Chrome at $c (export PUPPETEER_EXECUTABLE_PATH=$c to use it)"; found=1; break; fi
  done
  [[ "$found" -eq 0 ]] && warn "No system Chrome found — install Chromium for MP4 rendering"
fi

echo
echo "Studio dev server:"
if command -v lsof >/dev/null; then
  if lsof -i:5190 -sTCP:LISTEN >/dev/null 2>&1; then
    ok "Studio running on http://localhost:5190/"
  else
    warn "Studio not running — start with: ./scripts/run-studio.sh"
  fi
else
  warn "lsof not available — can't check if Studio is running"
fi

echo
echo "Done."
