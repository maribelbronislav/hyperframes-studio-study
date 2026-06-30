# NLE Integration Roadmap

A concrete plan for extending HyperFrames Studio into an advanced timeline +
NLE editing workflow that integrates into a personal production pipeline.

Each item is sized (S/M/L) and tagged with the files you'd touch. Start with
S items to build momentum; the L items are the ones that meaningfully change
the workflow.

---

## Phase 1: Workflow fundamentals (week 1-2)

### 1.1 [S] Ripple delete + ripple split

**Problem**: Only razor split exists. There's no way to delete a clip and
close the gap, or split all tracks and shift the right half later.

**Files**:
- `packages/studio/src/hooks/useTimelineEditing.ts` — add `onRippleDelete`, `onRippleSplit`
- `packages/studio/src/player/components/ClipContextMenu.tsx` — add menu items
- `packages/studio/src/utils/timelineElementSplit.ts` — extend for ripple
- `packages/studio/src/utils/sourcePatcher.ts` — handle bulk updates
- `packages/studio/src/player/store/playerStore.ts` — possibly add `rippleEnabled` flag

**Approach**: For ripple delete, after deleting the target clip, shift every
clip on every track with `start >= deleted.start + deleted.duration` left by
`deleted.duration`. Write all changes in a single `/api/files/...` PUT.

**Test**: Open `sample-project/index.html`, delete the lower-third, verify
the title's start doesn't change but everything after shifts left.

---

### 1.2 [S] Markers + regions

**Problem**: No way to mark a beat, a chapter, or a "needs review" region on
the timeline. Only the work-area in/out points exist.

**Files**:
- `packages/studio/src/player/store/playerStore.ts` — add `markers: Marker[]`, `addMarker`, `removeMarker`, `updateMarker`
- `packages/studio/src/player/components/MarkerStrip.tsx` — new component, rendered above the ruler
- `packages/studio/src/player/components/Timeline.tsx` — mount the strip
- `packages/studio/src/utils/editHistoryStorage.ts` — persist markers per project (localStorage keyed by projectId)
- `packages/studio/src/player/components/ClipContextMenu.tsx` — "Add marker at playhead"

**Marker shape**:
```ts
interface Marker {
  id: string;
  time: number;
  label?: string;
  color?: string;
  kind: "marker" | "region-start" | "region-end";
}
```

For Phase 1, just discrete markers. Regions (paired start/end) can come later.

---

### 1.3 [S] J / K / L shuttle + arrow seek

**Problem**: NLE muscle memory (J = play backward, K = pause, L = play
forward, I/O = set in/out, arrows = frame step) is partially implemented but
not complete.

**Files**:
- `packages/studio/src/hooks/useAppHotkeys.ts` — add the missing bindings
- `packages/studio/src/player/lib/playbackShortcuts.ts` — core logic

**Verify**: open `useAppHotkeys.ts`, see what's already there, fill in the
gaps. The infrastructure is in place — this is mostly a config change.

---

### 1.4 [M] Locked tracks + solo/mute per track

**Problem**: `data-timeline-locked` exists at the element level but there's
no track-level lock. No solo/mute either.

**Files**:
- `packages/studio/src/player/store/playerStore.ts` — add `trackStates: Map<number, { locked, muted, solo, hidden }>`
- `packages/studio/src/player/components/Timeline.tsx` — render track headers with lock/mute/solo buttons
- `packages/studio/src/player/components/timelineLayout.ts` — track header column
- `packages/studio/src/hooks/useTimelineEditing.ts` — respect `trackStates.locked` in move/resize/delete handlers
- `packages/studio/src/player/hooks/useTimelinePlayer.ts` — apply `muted` / `solo` to iframe via postMessage

**Note**: track-level state is editor-only — it doesn't need to be written
back to source HTML. Persist in `localStorage` keyed by `projectId + compositionPath`.

---

## Phase 2: Advanced editing (week 3-4)

### 2.1 [M] Graph editor for keyframe eases

**Problem**: You can change ease via a dropdown (`KeyframeEaseList.tsx`) but
there's no visual curve editor. NLE editors expect a bezier handle graph.

**Files**:
- `packages/studio/src/components/editor/GraphEditorPanel.tsx` — new component
- `packages/studio/src/components/editor/GraphEditorCanvas.tsx` — the canvas
- `packages/studio/src/hooks/useGsapKeyframeOps.ts` — extend with `onChangeEaseControlPoints`
- `packages/studio/src/components/editor/propertyPanelTimingSection.tsx` — mount the panel
- `packages/parsers/src/gsapWriterAcorn.ts` — write cubic-bezier control points back to source

**Approach**: The GSAP ease string format is `power3.out`, `sine.inOut`,
`cubic-bezier(0.4, 0, 0.2, 1)`, etc. For custom curves, write
`CustomEase.create("custom", "M0,0 C0.4,0 0.2,1 1,1")` (requires
`CustomEase` plugin). The graph editor renders the curve, you drag the two
control points, and on commit we emit the CustomEase SVG path.

**This is the single most impactful feature** for matching NLE muscle memory.

---

### 2.2 [M] Slip + slide trims

**Problem**: Only razor split. No slip (change `playbackStart` without
changing `start` or `duration` — useful for showing a different part of the
same media) or slide (move a clip between its neighbors without changing
its duration, shifting neighbors to make room).

**Files**:
- `packages/studio/src/hooks/useTimelineEditing.ts` — add `onSlipElement`, `onSlideElement`
- `packages/studio/src/player/components/ClipContextMenu.tsx` — add menu items
- `packages/studio/src/player/components/useTimelineClipDrag.ts` — add modifier-key modes (Alt = slip)

**Approach for slip**: drag with Alt held → update `playbackStart` instead
of `start`. Clamp to `[0, sourceDuration - duration]`.

---

### 2.3 [M] Multi-cam switching

**Problem**: No native multi-cam. You can stack video tracks and toggle
visibility, but there's no "switcher" UI.

**Files**:
- `packages/studio/src/components/nle/MultiCamSwitcher.tsx` — new component, mounted in `timelineToolbar` slot
- `packages/studio/src/player/store/playerStore.ts` — add `multiCamAngles: Map<track, angleId>`, `activeAngle`
- `packages/studio/src/hooks/useTimelineEditing.ts` — at playhead, when angle changes, cut the target track and insert a new clip referencing the angle's source

**Approach**: Treat each camera angle as a separate video source. The
switcher UI shows thumbnails; clicking one (or pressing 1-9) inserts a cut
at the playhead on a "program" track. This is essentially automated razor
+ source swap.

---

### 2.4 [L] EDL / FCPXML / Premiere XML interchange

**Problem**: No way to round-trip a timeline from Resolve/Premiere/FCP into
HyperFrames or vice versa.

**Files**:
- `packages/studio-server/src/routes/interchange.ts` — new route family `/api/interchange/{import,export}`
- `packages/studio-server/src/helpers/edlParser.ts` — CMX 3600 EDL parser
- `packages/studio-server/src/helpers/fcpxmlParser.ts` — FCPXML parser (XML, use `linkedom`)
- `packages/studio-server/src/helpers/premiereXmlParser.ts` — Premiere XML parser
- `packages/studio-server/src/helpers/interchangeWriter.ts` — write HyperFrames timeline → external format
- `packages/studio/src/components/sidebar/ImportTab.tsx` — UI for import
- `packages/studio-server/src/types.ts` — extend `StudioApiAdapter` with `importTimeline`, `exportTimeline`

**Approach**: For import, parse the EDL/XML into a list of
`{ sourceFile, start, duration, track, playbackStart }` entries, then
generate HyperFrames HTML with `<video class="clip" data-start=...>` entries.
Asset relinking is the hard part — you'd map EDL reel names to local files
via a user-supplied mapping.

For export, walk `playerStore.elements`, emit EDL/XML entries. The render
output MP4 can be the "media" for each clip in the destination NLE.

**This is the integration point** for connecting HyperFrames into an
existing NLE pipeline. Once you have FCPXML export, you can render in
HyperFrames and finish in Resolve.

---

## Phase 3: Production pipeline integration (week 5+)

### 3.1 [M] Watch folder → auto-render

**Problem**: Studio is interactive-only. No way to say "watch this folder,
when a new composition appears, render it to MP4 with these settings".

**Files**:
- `packages/cli/src/commands/watch.ts` — new CLI command `hyperframes watch`
- `packages/cli/src/server/fileWatcher.ts` — extend existing watcher
- `packages/cli/src/utils/producer.ts` — already has the render plumbing

**Approach**: `hyperframes watch ./inbox --output ./outbox --fps 30 --quality standard`.
On any new `.html` file (or `index.html` in a new subdirectory), queue a
render. Logs progress to stdout. Optionally webhook on completion.

---

### 3.2 [M] Headless render API for pipeline integration

**Problem**: The Studio's render endpoint is designed for interactive use.
For a production pipeline you want a stable HTTP API you can curl from CI.

**Files**:
- `packages/studio-server/src/routes/render.ts` — extend with `/api/render/sync` (blocking until complete)
- `packages/cli/src/commands/render.ts` — `--json` output mode for scripting
- `packages/cli/src/cloud/` — already has cloud render plumbing

**Approach**: Add `POST /api/render/sync` that accepts a composition HTML
blob (not just a project ID), renders synchronously, and streams back the
MP4. This lets external pipelines submit compositions without setting up a
project directory.

---

### 3.3 [L] Custom block + component registry for your pipeline

**Problem**: The default registry (`/registry/blocks/`, `/registry/components/`)
has generic blocks. Your pipeline probably has recurring elements (lower-thirds
templates, brand-specific transitions, standard intro/outro) that should be
first-class.

**Files**:
- `registry/blocks/<your-brand-lower-third>/registry-item.json` — manifest
- `registry/blocks/<your-brand-lower-third>/index.html` — the composition
- `registry/components/<your-brand-transition>/...` — same pattern
- Optionally: `packages/cli/src/registry/resolver.ts` — extend to support
  private registries (HTTP-fetched, not just local)

**Approach**: Each block is just a directory with `registry-item.json` +
`index.html`. The Studio's `BlocksTab.tsx` sidebar lists them; drag onto
timeline to install. For a personal pipeline, commit these to a separate
repo and symlink/copy into the registry directory.

---

### 3.4 [L] External asset relinking

**Problem**: When you move a project between machines, all `<video src>`
and `<audio src>` paths break. There's no relink UI.

**Files**:
- `packages/studio-server/src/routes/assets.ts` — new route family `/api/assets/{list,relink,scan}`
- `packages/studio/src/components/sidebar/AssetsTab.tsx` — extend with relink UI
- `packages/studio/src/utils/sourcePatcher.ts` — bulk `src` rewriting

**Approach**: Walk the project for media references, check existence, list
broken ones. For each broken reference, let user pick a new path; rewrite
the source HTML. Optionally scan a "media library" directory for fuzzy
matches by filename.

---

### 3.5 [L] Proxy workflow for heavy media

**Problem**: Editing with 4K source files is slow because the iframe has to
decode them in real time.

**Files**:
- `packages/cli/src/commands/proxy.ts` — new `hyperframes proxy generate` command
- `packages/studio-server/src/routes/proxy.ts` — proxy resolution API
- `packages/studio/vite.adapter.ts` — `transformPreviewHtml` rewrites `src`
  to proxy path in preview mode
- `packages/studio-server/src/helpers/manualEditsRenderScript.ts` — restore
  original paths at render time

**Approach**: Generate 720p H.264 proxies alongside originals
(`video.original.mp4` → `video.proxy.mp4`). In preview, the iframe loads
the proxy. At render time, the manual edits script swaps `src` back to the
original. This is the standard NLE proxy workflow, just adapted to HTML.

---

## Phase 4: Quality of life (ongoing)

### 4.1 [S] Undo/redo completion

`usePersistentEditHistory.ts` exists but is incomplete. Audit, fill in
gaps, persist across sessions.

### 4.2 [S] Timeline clip virtualization

For 50+ track compositions, add `react-window` or similar to the track
list to avoid rendering off-screen clips.

### 4.3 [S] Customizable keyboard shortcuts

`useAppHotkeys.ts` has hardcoded bindings. Add a settings UI that persists
overrides to `localStorage`.

### 4.4 [M] Composition templates + scaffolding

The CLI has `hyperframes init` with a blank template. Add project templates
for common NLE starting points: "Talking head with captions", "Beat-synced
slideshow", "Multi-cam interview".

### 4.5 [M] Render queue + batch

`packages/cli/src/commands/batchRender.ts` exists but isn't surfaced in the
Studio. Add a queue UI in the sidebar showing pending/completed/failed
renders across multiple compositions.

---

## Suggested order of attack

If you're doing this solo, here's the order I'd recommend:

1. **1.3** (J/K/L + arrow seek) — half a day, immediate quality of life
2. **1.1** (Ripple delete + split) — 1 day, removes the biggest NLE friction
3. **1.4** (Locked + solo/mute tracks) — 1 day, matches NLE expectations
4. **1.2** (Markers) — half a day, useful for collaboration
5. **2.1** (Graph editor) — 3-5 days, the biggest perceived value-add
6. **3.1** (Watch folder) — 1 day, unlocks the pipeline
7. **2.4** (EDL/FCPXML interchange) — 1-2 weeks, the big integration play
8. **3.5** (Proxy workflow) — 1 week, required for 4K editing

After 1-5, you have a "real" NLE. After 6-8, you have a production pipeline.

---

## Forking strategy

**Recommendation: do NOT fork HyperFrames.** Instead:

1. Keep this repo (`hyperframes-study`) as your working root.
2. Let `bootstrap.sh` clone upstream into `./hyperframes/`.
3. Make your changes directly in `./hyperframes/packages/studio/src/...`.
4. To preserve changes across `bootstrap.sh` re-clones, either:
   - **Option A**: Commit changes in `./hyperframes/` as a fork on your own
     GitHub, and update `bootstrap.sh` to clone from your fork.
   - **Option B**: Maintain a `patches/` directory with diff files, applied
     by a new `scripts/apply-patches.sh` after bootstrap.
   - **Option C**: Use `git subtree` to vendor HyperFrames into this repo
     (heavier, but self-contained).

Option A is simplest. Option B is best if you want to track upstream
closely. Option C is best if this repo will be the canonical source for
your team.

---

## Upstreaming

HyperFrames is Apache-2.0 and actively developed. Items 1.1, 1.2, 1.3, 1.4,
2.2, and 4.x are generic enough that they could be PR'd upstream — which
means less maintenance burden for you. Items 2.4 (interchange formats),
3.x (pipeline integration), and the brand-specific registry are personal-
workflow specific and should stay in your fork.

Before implementing any item, check `https://github.com/heygen-com/hyperframes/issues`
for existing work — the maintainers are responsive and may have started.
