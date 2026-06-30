# HyperFrames Studio — Source Study & Local Dev Setup

A reverse-engineering + local-dev study of **HeyGen's HyperFrames Studio** — the
open-source visual editor for HTML-native video compositions.

This repo contains **everything you need to set up the Studio locally, understand
how it works, and start hacking on it for an advanced timeline + NLE editing
workflow** — *without* re-bundling the upstream source. The upstream source is
Apache-2.0 and is fetched on demand by `scripts/bootstrap.sh`.

> **Upstream**: <https://github.com/heygen-com/hyperframes> (Apache-2.0, commit `a4303137` at time of study, 2026-06-30)
> **Studio package**: `packages/studio` · **Studio backend**: `packages/studio-server`

---

## Why this repo exists

The user goal: take HeyGen's HyperFrames Studio (a browser-based visual editor
for video compositions), run it locally, fully study how it works, and use it
as the foundation for a more advanced timeline + NLE editing workflow that
integrates into a personal production pipeline.

This repo is the **study artefact**: setup scripts, a sample project, and deep
documentation of the architecture. The upstream source itself is **not** checked
in (it's fetched by `bootstrap.sh`) — only the small bits we add on top.

---

## What's actually in here

```
.
├── README.md                     ← you are here
├── docs/
│   ├── ARCHITECTURE.md           ← end-to-end map of how the Studio works
│   ├── TIMELINE_NLE_DEEPDIVE.md  ← how the timeline + NLE components are built
│   ├── NLE_INTEGRATION_ROADMAP.md← concrete plan for advanced timeline + NLE tweaks
│   └── DEV_NOTES.md              ← gotchas, footguns, fixes encountered during setup
├── scripts/
│   ├── bootstrap.sh              ← clone + install + build + sample project + start
│   ├── run-studio.sh             ← start the Studio dev server (post-bootstrap)
│   ├── build-all.sh              ← build every workspace package
│   ├── render-sample.sh          ← render the sample project to MP4 via the CLI
│   └── doctor.sh                 ← verify the local dev environment
├── sample-project/
│   ├── index.html                ← multi-track demo composition
│   └── compositions/
│       └── logo-sting.html       ← sub-composition drill-down target
└── examples/
    └── .gitkeep                  ← place your own experimental compositions here
```

The upstream HyperFrames source is **cloned into `./hyperframes/`** by
`bootstrap.sh` and is git-ignored by this repo. Treat it as a vendored
dependency.

---

## Quick start

```bash
# 1. Clone THIS repo
git clone <your-new-repo-url> hyperframes-study
cd hyperframes-study

# 2. Bootstrap (clones upstream, installs deps, builds prereqs, installs sample)
./scripts/bootstrap.sh

# → opens http://localhost:5190/
# → click the "sample" project to verify the setup
```

**Prerequisites**: Node 22+, Bun 1.3+, FFmpeg, Git. See `scripts/doctor.sh`
for an environment check.

---

## What "HyperFrames Studio" actually is

HyperFrames is HeyGen's open-source framework for turning HTML, CSS, media, and
**seekable** animations into deterministic MP4 video. The Studio is the
browser-based visual editor that ships inside it.

You compose videos as plain HTML files with `data-*` timing attributes:

```html
<div id="stage" data-composition-id="main"
     data-start="0" data-duration="8" data-width="1920" data-height="1080">
  <h1 id="title" class="clip" data-start="0.5" data-duration="7"
      data-track-index="1">Launch day</h1>
  <audio data-start="0" data-duration="8" data-track-index="5"
         data-volume="0.4" src="bgm.wav"></audio>
</div>
<script>
  const tl = gsap.timeline({ paused: true });
  tl.from("#title", { opacity: 0, y: 40, duration: 0.8 }, 0.5);
  window.__timelines = window.__timelines || {};
  window.__timelines["main"] = tl;
</script>
```

The Studio renders that HTML in an iframe, reads the `data-*` attributes and the
`window.__timelines` registry, and exposes a ** Premiere / Resolve-style NLE
surface** — draggable clips on multi-track timeline, keyframe diamonds, a code
editor (CodeMirror), and a live preview. Edits you make in the UI are written
back to the source HTML via a `sourcePatcher.ts`.

For full architecture, see [`docs/ARCHITECTURE.md`](docs/ARCHITECTURE.md).

---

## Key findings (TL;DR)

A summary of what we learned studying the source. Full details in the `docs/` folder.

1. **It IS open source.** Apache-2.0, actively developed, ~1,800+ commits as of
   the study date. The Studio is package `@hyperframes/studio`, served either
   by the `hyperframes preview` CLI command or as a standalone Vite dev server
   (`packages/studio`, port 5190).

2. **Architecture is a 4-layer stack**:
   - **Studio frontend** (React 19 + Zustand + CodeMirror + Tailwind + Vite)
   - **Studio API backend** (Hono, in `@hyperframes/studio-server`, mounted at `/api/*`)
   - **Core runtime** (`@hyperframes/core`, the in-iframe player that drives
     playback and exposes the clip tree via `postMessage`)
   - **Engine + Producer** (`@hyperframes/engine` + `@hyperframes/producer`,
     Puppeteer + FFmpeg — only needed for actual MP4 rendering, NOT for the
     editor itself)

3. **The Studio frontend NEVER touches the filesystem directly.** Every file
   operation goes through `/api/*` Hono routes in `studio-server`. This is
   what makes the same React app work both in `bun run dev` (Vite middleware)
   and in `hyperframes preview` (embedded CLI server) — only the adapter
   changes.

4. **The timeline is HTML, not Canvas.** Each clip is a `<div data-clip>` with
   `left/width` set from `start * pxPerSec` / `duration * pxPerSec`. Drag,
   resize, razor-split, and keyframe-drag are all pointer-event handlers with
   a custom snap engine (`snapEngine.ts`). A `<canvas>` is used only for
   waveform painting.

5. **There is a real NLE module already.** `packages/studio/src/components/nle/`
   contains `NLELayout.tsx`, `NLEPreview.tsx`, `CompositionBreadcrumb.tsx`,
   `useCompositionStack.ts`, `usePreviewBlockDrop.ts`, `previewZoom.ts`. It's
   already structured like an NLE: resizable timeline height, drill-down into
   sub-compositions, breadcrumb navigation, full-screen preview, keyboard
   shortcuts. **This is the extension point for advanced NLE workflows.**

6. **State is centralized in a single Zustand store** (`playerStore.ts`) with
   ~421 lines covering: playback state, timeline elements, selection
   (single + multi + keyframes), zoom, in/out points, motion-path arming,
   keyframe cache, beat analysis, edit history stubs. There's no React
   Context sprawl — most contexts just wrap this store or the SDK session.

7. **GSAP is a first-class citizen.** There's a whole `hooks/useGsap*.ts`
   family (~30 files) that parses GSAP timelines from the iframe, caches
   keyframes, and writes back tween mutations through the
   `@hyperframes/parsers` GSAP writer (`gsapWriterAcorn.ts`). If you want to
   add an advanced keyframe editor, this is where to plug in.

8. **The dev server has a built-in "preview" mode that bundles compositions
   on the fly** through `@hyperframes/core/compiler`'s `bundleToSingleHtml()`.
   It also injects deterministic `@font-face` declarations
   (`@hyperframes/producer/services/deterministicFonts.ts`) so a render
   produces the same glyphs you see in preview.

9. **The render pipeline is headless-Chrome + FFmpeg.** The Studio's Render
   button calls `/api/render`, which loads `@hyperframes/producer`, points
   Puppeteer at a system Chrome (`PRODUCER_HEADLESS_SHELL_PATH` env var or
   auto-detected), seeks the page frame-by-frame at the target FPS, captures
   PNGs, and pipes them into FFmpeg. **This means the Studio frontend doesn't
   need Chrome installed to function as an editor** — only to actually
   produce MP4s.

10. **Three concrete extension points for an advanced NLE workflow**:
    - `NLELayout.tsx` — add custom timeline toolbars, multi-cam switching,
      J/K/L shuttle, ripple/roll/trim tools
    - `playerStore.ts` — add multi-track selection, locked tracks, marker
      state, work-area loops
    - `studio-server/src/routes/` — add new endpoints for external NLE
      interchange (EDL/XML/FCPXML import-export, asset relinking)

For the full plan with file-by-file change lists, see
[`docs/NLE_INTEGRATION_ROADMAP.md`](docs/NLE_INTEGRATION_ROADMAP.md).

---

## License & attribution

- **HyperFrames source**: Apache-2.0, © HeyGen, Inc. — <https://github.com/heygen-com/hyperframes>
- **This study repo**: MIT — covers only the setup scripts, sample project,
  and documentation we add on top. The upstream source is fetched on demand
  and remains under its original Apache-2.0 license.

This repo is an independent study artefact. It is not affiliated with or
endorsed by HeyGen.
