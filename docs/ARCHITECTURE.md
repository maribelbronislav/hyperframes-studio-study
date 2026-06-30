# Architecture

End-to-end map of how HyperFrames Studio works, from the React UI down to the
rendered MP4. Built from reading the upstream source at commit `a4303137`
(2026-06-30).

---

## 1. The four-layer stack

```
┌──────────────────────────────────────────────────────────────────────────────┐
│  Layer 4: Studio Frontend (React 19 + Vite)                                 │
│  packages/studio/src/                                                       │
│  - React components (Timeline, NLELayout, PropertyPanel, Player, …)        │
│  - Zustand playerStore (single source of truth for timeline state)         │
│  - CodeMirror 6 source editor                                              │
│  - Tailwind 3 styling + Phosphor icons                                     │
│  - Hooks: useTimelinePlayer, useGsap*, useDomEdit*, useRazorSplit, …        │
└──────────────┬──────────────────────────────────────────────────────────────┘
               │ fetch('/api/...') + postMessage to iframe
               ▼
┌──────────────────────────────────────────────────────────────────────────────┐
│  Layer 3: Studio API (Hono, in @hyperframes/studio-server)                  │
│  packages/studio-server/src/                                               │
│  - createStudioApi(adapter) → Hono sub-app with all /api/* routes          │
│  - Routes: projects, files, preview, lint, render, thumbnail, waveform,    │
│             storyboard, selection, fonts, registry                          │
│  - Adapter interface (StudioApiAdapter) — implemented by:                   │
│      • vite.adapter.ts   (for `bun run dev`)                                │
│      • cli/src/server/studioServer.ts (for `hyperframes preview`)           │
└──────────────┬──────────────────────────────────────────────────────────────┘
               │ filesystem reads/writes, bundler calls, render job dispatch
               ▼
┌──────────────────────────────────────────────────────────────────────────────┐
│  Layer 2: Core + Parsers + Lint (@hyperframes/core, /parsers, /lint)       │
│  packages/core/src/                                                         │
│  - inline-scripts/hyperframe.ts     ← the runtime injected into the iframe │
│  - runtime/timeline.ts              ← reads data-* attrs, builds clip tree │
│  - runtime/bridge.ts                ← postMessage protocol with parent     │
│  - runtime/clock.ts, media.ts       ← seekable playback, media elements    │
│  - runtime/adapters/{gsap,css,lottie,three,animejs,waapi,d3,…}.ts          │
│  - compiler: bundleToSingleHtml()   ← used by /api/preview to inline deps  │
│  - storyboard/parseStoryboard.ts    ← STROYBOARD.md → frames               │
│  - registry/                          ← block + component catalog          │
└──────────────┬──────────────────────────────────────────────────────────────┘
               │ postMessage (parent ↔ iframe) + bundled HTML
               ▼
┌──────────────────────────────────────────────────────────────────────────────┐
│  Layer 1: Engine + Producer (Puppeteer + FFmpeg, only used for rendering)  │
│  packages/engine/src/services/                                             │
│  - browserManager.ts           ← Puppeteer Chrome pool                     │
│  - frameCapture.ts             ← seek page → screenshot one PNG frame      │
│  - chunkEncoder.ts             ← PNGs → FFmpeg → MP4 chunk                 │
│  - audioMixer.ts               ← mix all <audio> tracks                    │
│  packages/producer/src/services/distributed/                              │
│  - plan.ts + renderChunk.ts    ← split composition into chunks             │
│  - assemble.ts                 ← stitch chunks + audio → final MP4         │
└──────────────────────────────────────────────────────────────────────────────┘
```

The key insight: **Layers 1 and 2 are independent**. The Studio editor
(Layers 3+4) works perfectly fine with no Chrome installed — it just can't
render MP4s. This is why `PUPPETEER_SKIP_DOWNLOAD=true bun install` is safe.

---

## 2. The request flow: open a project → see the timeline

This is the lifecycle of a single user action: opening the `sample` project.

```
1. User opens http://localhost:5190/                                       (browser)
   ↓
2. Vite serves packages/studio/index.html                                  (Vite)
   ↓ loads /src/main.tsx
3. main.tsx mounts <StudioApp/> in React 19 root                           (browser)
   ↓ App.tsx useEffect fires
4. GET /api/projects                                                       (browser → Hono)
   ↓ vite.adapter.ts: listProjects()
   ↓ reads packages/studio/data/projects/* dirs
5. Response: { projects: [{ id: "sample", dir: "...", title: "sample" }] } (Hono → browser)
   ↓ user clicks "sample"
6. GET /api/projects/sample                                                (browser → Hono)
   ↓ adapter.resolveProject("sample")
   ↓ walkDir() lists files; filterCompositionFiles() keeps HTML with
     data-composition-id
7. Response: { id, dir, title, files, compositions: ["index.html", ...] }  (Hono → browser)
   ↓ App.tsx switches to NLELayout, mounts <NLEPreview/>
8. NLEPreview renders an <iframe src="/api/preview/sample/index.html">     (browser)
   ↓
9. GET /api/preview/sample/index.html                                      (browser → Hono)
   ↓ adapter.bundle(projectDir) calls @hyperframes/core/compiler
   ↓ bundleToSingleHtml(dir, { runtime: "placeholder" }) inlines CSS/JS,
     swaps <script src="gsap"> for inline, injects runtime placeholder
   ↓ adapter.transformPreviewHtml() injects @font-face from
     @hyperframes/producer/services/deterministicFonts.ts
   ↓ returns single self-contained HTML blob
10. Iframe loads the bundled HTML                                          (iframe)
   ↓ the injected runtime (from /api/runtime.js) boots
11. Runtime reads data-* attrs, builds clip tree                           (iframe, core/runtime/timeline.ts)
   ↓ finds window.__timelines["main"] = gsap.timeline({...})
   ↓
12. Runtime sends 'hf:timeline-ready' postMessage to parent                (iframe → parent)
   ↓ payload: { duration, elements: [{id,start,duration,track,kind,…}], … }
13. useTimelinePlayer (parent) receives message                            (parent, hooks/useTimelinePlayer.ts)
   ↓ usePlayerStore.getState().setElements(payload.elements)
   ↓ usePlayerStore.getState().setDuration(payload.duration)
14. <Timeline/> re-renders with clips                                      (parent)
   ↓ clips positioned absolutely: left = start * pxPerSec, width = duration * pxPerSec
   ↓ tracks rendered as rows from playerStore.elements
15. User sees the timeline populated                                       (browser)
```

The same pattern repeats for every edit: UI fires a fetch to `/api/files/...`
to write the source HTML, the file watcher in `vite.adapter.ts` notices the
change, sends a Vite HMR `hf:file-change` event, the parent reloads the iframe,
the runtime re-parses, sends a new `hf:timeline-ready`, and the timeline
re-syncs. **Edits never go directly iframe → parent; they always round-trip
through the file system.** This is what makes the editor deterministic with
the eventual render.

---

## 3. The clip data model

Defined in `packages/studio/src/player/store/playerStore.ts`:

```ts
interface TimelineElement {
  id: string;                    // composition element id (e.g. "title")
  tag: string;                   // "video" | "audio" | "div" | "h1" | …
  start: number;                 // seconds, relative to composition start
  duration: number;              // seconds
  track: number;                 // track index (0 = top)
  domId?: string;                // actual DOM id in the iframe (may differ from id)
  hfId?: string;                 // stable data-hf-id attribute (preferred patch target)
  selector?: string;             // CSS selector for source patching
  selectorIndex?: number;        // for non-unique selectors
  sourceFile?: string;           // composition file that owns this element
  src?: string;                  // media src
  playbackStart?: number;        // for trimming media
  playbackRate?: number;
  volume?: number;
  compositionSrc?: string;       // sub-composition path (for drill-down)
  timelineLocked?: boolean;      // data-timeline-locked → disables move/trim
  timelineRole?: string;         // "music" | "voiceover" | …
  expandedParentStart?: number;  // when expanded from a sub-comp host
  timingSource?: "authored" | "implicit";  // authored = has data-start/duration
}
```

The runtime constructs these from the iframe DOM (see `core/src/runtime/timeline.ts`).
The studio patches them back to source via `utils/sourcePatcher.ts`, which
finds the matching element by `hfId` → `selector` → `selectorIndex` and rewrites
the `data-start`, `data-duration`, `data-track-index` attributes.

**Sub-composition expansion** is interesting: when a `<div data-composition-src>`
appears on the timeline, double-clicking it pushes a new entry onto the
`compositionStack` (see `useCompositionStack.ts`). The `NLELayout` then loads
the sub-composition into the iframe and rebases the parent's expanded children
onto the master timeline via `expandedParentStart`. Edits to expanded children
are translated back to local coordinates by `toLocalElement()` before being
written to source.

---

## 4. The Zustand store: `playerStore.ts`

Single source of truth for the timeline UI. Highlights (paraphrased):

```ts
interface PlayerState {
  // Playback
  isPlaying: boolean;
  currentTime: number;
  duration: number;
  playbackRate: number;
  audioMuted: boolean;
  loopEnabled: boolean;
  inPoint: number | null;        // work-area in (A key)
  outPoint: number | null;       // work-area out (E key)

  // Timeline data
  elements: TimelineElement[];
  timelineReady: boolean;
  beatAnalysis?: MusicBeatAnalysis;  // BPM detection on music track
  beatEdits: BeatEditState;

  // Selection (3 tiers)
  selectedElementId: string | null;        // primary
  selectedElementIds: Set<string>;         // multi-select
  selectedKeyframes: Set<string>;          // keyframe diamonds
  activeKeyframePct: number | null;        // last-clicked diamond

  // Tools
  activeTool: "select" | "razor";
  zoomMode: "fit" | "manual";
  manualZoomPercent: number;

  // Motion paths
  motionPathArmed: boolean;
  motionPathCreateAvailable: boolean;

  // Keyframe cache (parsed GSAP tweens per element)
  keyframeCache: Map<string, KeyframeCacheEntry>;

  // …actions: setIsPlaying, setCurrentTime, setElements, toggleSelectedKeyframe,
  //   setActiveTool, setMotionPathArmed, setKeyframeCache, …
}
```

**Why this matters for hacking on the editor**: nearly every UI component reads
from this store via hooks (`usePlayerStore((s) => s.elements)` etc.). To add a
new timeline feature (e.g. markers, locked tracks, multi-cam), you typically:

1. Add the state shape to `PlayerState`.
2. Add action(s) to mutate it.
3. Find the relevant component (`Timeline.tsx`, `TimelineClip.tsx`,
   `ClipContextMenu.tsx`) and read the new state.
4. Add a new `/api/*` route only if the feature requires filesystem access.

You rarely need to touch the iframe runtime or the engine.

---

## 5. The Hono backend: `studio-server`

`packages/studio-server/src/createStudioApi.ts` is small:

```ts
export function createStudioApi(adapter: StudioApiAdapter): Hono {
  const api = new Hono();
  registerProjectRoutes(api, adapter);     // /projects, /projects/:id
  registerStoryboardRoutes(api, adapter);  // /storyboard/parse, /storyboard/edit
  registerFileRoutes(api, adapter);        // /projects/:id/files/:path (GET, PUT, DELETE)
  registerPreviewRoutes(api, adapter);     // /preview/:id/:file → bundled HTML
  registerLintRoutes(api, adapter);        // /lint → static structure check
  registerRenderRoutes(api, adapter);      // /render → starts render job
  registerThumbnailRoutes(api, adapter);   // /thumbnail → capture frame
  registerSelectionRoutes(api, adapter);   // /selection → selection snapshot for SDK
  registerWaveformRoutes(api, adapter);    // /waveform → audio waveform PNG
  registerFontRoutes(api);                 // /fonts → list installed fonts
  registerRegistryRoutes(api, adapter);    // /registry → install blocks/components
  return api;
}
```

Every route takes an `adapter: StudioApiAdapter` — this is the **portable**
abstraction that lets the same API run in two contexts:

| Adapter | File | Used by |
|---|---|---|
| `createViteAdapter` | `packages/studio/vite.adapter.ts` | `bun run dev` |
| (CLI's adapter) | `packages/cli/src/server/studioServer.ts` | `hyperframes preview` |

The adapter implements:

```ts
interface StudioApiAdapter {
  listProjects(): ResolvedProject[];
  resolveProject(id: string): ResolvedProject | null;
  resolveSession?(sessionId: string): { projectId: string; title: string } | null;
  bundle(dir: string): Promise<string | null>;
  transformPreviewHtml(opts: { html: string }): Promise<{ html: string }>;
  getProjectSignature(projectDir: string): string;
  lint(html: string, opts?: { filePath?: string }): Promise<LintResult>;
  runtimeUrl: string;
  rendersDir(): string;
  startRender(opts: RenderOpts): RenderJobState;
  generateThumbnail(opts: ThumbnailOpts): Promise<Buffer>;
  listRegistryCatalog(): Promise<RegistryItem[]>;
  installRegistryBlock(opts: { project: ResolvedProject; blockName: string }): Promise<{ written: string[]; block: RegistryItem }>;
}
```

**To add a new backend capability** (e.g. EDL export), you add a new
`registerXxxRoutes(api, adapter)` function in `routes/`, augment
`StudioApiAdapter` with the new method, implement it in BOTH adapters, and
mount it in `createStudioApi`. Both `bun run dev` and `hyperframes preview`
pick it up automatically.

---

## 6. The iframe runtime: `core/src/runtime/`

The runtime is the JavaScript that runs **inside the preview iframe**. It's
inlined into the bundled HTML by `bundleToSingleHtml()` and served fresh on
every preview reload.

Key files (under `packages/core/src/runtime/`):

| File | Role |
|---|---|
| `entry.ts` | Boot sequence: parse composition, set up clock, register adapters |
| `timeline.ts` | Walk DOM, build `RuntimeTimelineClip[]` from `data-*` attrs |
| `clipTree.ts` | Stable IDs for clips (handles duplicates, sub-compositions) |
| `clock.ts` | The seekable clock — `requestAnimationFrame` loop with `media.getCurrentTime()` |
| `media.ts` | Wraps `<video>`/`<audio>` to seek deterministically (no wall-clock drift) |
| `bridge.ts` | `postMessage` protocol with the parent Studio |
| `globals.ts` | `window.__timelines`, `window.__composition` etc. |
| `state.ts` | Internal state machine |
| `player.ts` | The public `<hyperframes-player>` web component (separate concern) |
| `adapters/gsap.ts` | Seeks GSAP timelines frame-by-frame |
| `adapters/css.ts` | Seeks CSS animations and transitions |
| `adapters/{lottie,three,animejs,waapi,d3,leaflet,mapbox,maplibre,google-maps,typegpu}.ts` | Other seekable animation runtimes |
| `startResolver.ts` | Resolves `data-start` / `data-end` / `data-duration` precedence |
| `webAudioTransport.ts` | Web Audio graph for sample-accurate audio mixing during preview |
| `colorGrading.ts` | Optional LUT/color-grade element |

**Why this matters**: the runtime is the **contract** between the editor and
the renderer. Anything the runtime doesn't expose via `bridge.ts` postMessage,
the editor UI can't see. Anything the runtime doesn't seek deterministically,
the renderer can't capture. When you add a new clip feature to the editor,
you usually need to:

1. Add the data attribute (e.g. `data-timeline-role="music"`) to your HTML.
2. Teach `timeline.ts` to read it and put it on the `RuntimeTimelineClip`.
3. Teach `bridge.ts` to include it in the `hf:timeline-ready` payload.
4. Teach `playerStore.ts` to accept it on `TimelineElement`.
5. Teach the UI components to render/act on it.
6. Teach `sourcePatcher.ts` to write it back when edited.

This contract is the spine of the whole system.

---

## 7. The render pipeline: when you click "Render"

```
1. Studio UI POST /api/render  { projectId, fps, quality, format, outputResolution }
   ↓
2. studio-server/routes/render.ts → adapter.startRender(opts)
   ↓
3. vite.adapter.ts: startRender()
   ↓ ensures PRODUCER_HEADLESS_SHELL_PATH or auto-detected Chrome
   ↓ imports @hyperframes/producer (lazy, may build it on first call)
   ↓ createRenderJob({ fps, quality, format, renderBodyScripts, outputResolution })
   ↓ executeRenderJob(job, projectDir, outputPath, onProgress)
4. Producer:
   a. plan.ts: split composition into renderable chunks by track + time
   b. For each chunk:
      - browserManager.ts: acquire Puppeteer page
      - Load bundled HTML (same bundleToSingleHtml as preview, but with
        runtime: "inline" instead of "placeholder")
      - frameCapture.ts: for each frame t in [chunk_start, chunk_end):
          * page.evaluate(() => window.__hfSeek(t))
          * wait for `hf:seek-complete` postMessage
          * page.screenshot() → PNG buffer
      - chunkEncoder.ts: pipe PNGs → FFmpeg → intermediate MP4 chunk
   c. assemble.ts: concat MP4 chunks
   d. audioMixer.ts: extract + mix <audio> tracks with volume envelopes
   e. Final mux: video + audio → output MP4
5. RenderJobState.progress updates → /api/render/:jobId polls → UI shows %
6. On completion: writes meta.json next to output MP4
```

The `renderBodyScripts` option is what lets the Studio inject extra scripts
into the rendered HTML — used for **manual edits** (DOM changes that aren't
in the source HTML, e.g. from the visual property panel) and **studio motion**
(motion path tweens created via the drag-overlay UI). See
`studio-server/src/helpers/manualEditsRenderScript.ts` and
`studioMotionRenderScript.ts`.

This is why the editor can show edits live that haven't been written to source
yet: the edits live in a JSON sidecar (`STUDIO_MANUAL_EDITS_PATH`), and at
render time they're replayed as injected body scripts.

---

## 8. The GSAP parser + writer (advanced keyframe editing)

The Studio's keyframe diamond UI is powered by `@hyperframes/parsers`'s GSAP
module. This is what lets you click on a keyframe, drag it, change its ease,
or add a new one — and have the change written back to the source `<script>`
block.

Pipeline:

```
iframe: window.__timelines["main"] = gsap.timeline({ paused: true })…
   ↓ postMessage 'hf:animation-fetch'
parent: useGsapAnimationFetchFallback.ts asks the iframe for the timeline
   ↓
parent: useGsapTweenCache.ts parses the timeline via gsapParser.ts
   ↓ gsapParser.ts uses @babel/parser + recast to AST-walk the <script>
   ↓ produces: { tweens: [...], keyframes: [...], ease: "power3.out", … }
   ↓
parent: useGsapKeyframeOps.ts mutates the AST (move keyframe, change ease)
   ↓ gsapWriterAcorn.ts re-emits the modified <script> source
   ↓
parent: POST /api/files/:path with patched HTML
   ↓
file watcher → iframe reloads → runtime re-parses → bridge → store updates
```

The use of `recast` (a lossless JS AST printer) is significant: it preserves
whitespace, comments, and quote style, so the diff between original and
patched source is minimal and reviewable.

**If you want to add an advanced keyframe editor** (e.g. a graph editor with
bezier handles), this is the integration point: parse with
`gsapParser.ts`, mutate the AST, write with `gsapWriterAcorn.ts`.

---

## 9. The NLE module (`packages/studio/src/components/nle/`)

This is the most important directory for anyone extending the editor. Files:

| File | Role |
|---|---|
| `NLELayout.tsx` | Top-level NLE shell: preview + player controls + resizable timeline |
| `NLEPreview.tsx` | Wraps the preview iframe with loading state + pan/zoom |
| `CompositionBreadcrumb.tsx` | Shows drill-down stack: `main / logo-sting / …` |
| `useCompositionStack.ts` | Manages the composition navigation stack |
| `usePreviewBlockDrop.ts` | Drag-and-drop blocks from sidebar onto preview |
| `previewZoom.ts` | Pixel-zoom math for the preview (cmd+scroll) |

`NLELayout` is a `memo`'d component with explicit prop-drilling for **every
edit handler** (`onMoveElement`, `onResizeElement`, `onSplitElement`,
`onDeleteElement`, `onAssetDrop`, `onBlockDrop`, …). It uses the
`TimelineEditContext` to intercept edits to expanded sub-composition children
and rebase them to local coordinates via `toLocalElement()`.

The layout has:

- A **resizable timeline height** (drag handle, `MIN_TIMELINE_H = 100px`,
  `DEFAULT_TIMELINE_H = 220px`, `MIN_PREVIEW_H = 120px`)
- A **fullscreen mode** (containerRef → `requestFullscreen()`)
- **Keyboard**: `Escape` pops one composition level
- **Composition breadcrumb** appears when `compositionStack.length > 1`
- **Loading overlay** disables timeline while a composition is loading

**This is the extension point for advanced NLE workflows**. The component is
explicitly designed to be wrapped: it accepts `timelineToolbar`,
`timelineFooter`, `previewOverlay` slots, and `onSelectTimelineElement`,
`onBlockedEditAttempt`, `onCompositionChange` callbacks. You can build a
custom NLE shell around it without forking the timeline component itself.

---

## 10. The build & dependency graph

Root `package.json` build script (in order):

```bash
bun run --filter @hyperframes/{parsers,lint,studio-server} build  # tier 1: pure TS libs
bun run --filter @hyperframes/core build                          # tier 2: depends on parsers
bun run --filter @hyperframes/{core,engine,producer,player,studio,shader-transitions,aws-lambda,gcp-cloud-run,sdk} build  # tier 3
bun run --filter @hyperframes/cli build                           # tier 4: depends on everything
```

For **just running the Studio dev server**, you only need tiers 1+2 for
`parsers`, `lint`, `core`, `studio-server`. The Studio frontend itself is
served by Vite on the fly (no pre-build needed). The `engine`, `producer`,
`player`, `cli` packages are only needed for rendering, embedding, or
CLI usage.

This is what `scripts/bootstrap.sh` automates.

---

## 11. Open questions / things to verify

Things I noticed but didn't fully trace:

- **Edit history** (`usePersistentEditHistory.ts`, `editHistoryStorage.ts`) —
  there's a stub for undo/redo backed by `localStorage`, but I didn't verify
  how complete it is. If you're building an NLE workflow, you'll want this
  solid.
- **Multi-cam** — no native support; you'd simulate it with stacked video
  tracks and a custom switcher UI in `NLELayout`'s `timelineToolbar` slot.
- **Ripple/roll/slip/slide trims** — only razor split is implemented
  (`useRazorSplit.ts`). The other NLE trim modes would be new work.
- **EDL / XML / FCPXML interchange** — no import/export. Would be a new
  `/api/interchange/*` route family + a parser per format.
- **Markers / regions** — no native concept beyond the work-area in/out
  points. `draftMarkers.ts` exists in studio-server but appears to be for
  storyboard drafts, not timeline markers.

See `docs/NLE_INTEGRATION_ROADMAP.md` for a concrete plan to address these.
