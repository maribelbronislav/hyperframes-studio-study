# Dev Notes

Gotchas, footguns, and fixes encountered while setting up HyperFrames Studio
locally. Read this before you debug.

---

## 1. `PUPPETEER_SKIP_DOWNLOAD=true` is required for `bun install`

**Symptom**: `bun install` fails with:

```
Error: ERROR: Failed to set up chrome v148.0.7778.97!
Set "PUPPETEER_SKIP_DOWNLOAD" env variable to skip download.
```

**Cause**: Puppeteer's postinstall tries to download a specific Chrome
version. In sandboxed/offline environments this fails. The studio frontend
doesn't need this Chrome — only the engine/producer (for actual MP4
rendering) does.

**Fix**: Always run `PUPPETEER_SKIP_DOWNLOAD=true bun install`. This is in
`scripts/bootstrap.sh` already.

**If you need to render MP4s**: install a system Chrome/Chromium and set
`PUPPETEER_EXECUTABLE_PATH=/path/to/chrome` (or
`PRODUCER_HEADLESS_SHELL_PATH`, which `vite.adapter.ts` checks first).

---

## 2. Build prerequisite packages before `bun run dev`

**Symptom**: `bun run dev` (from `packages/studio`) fails with:

```
ERROR: [plugin: externalize-deps] Failed to resolve entry for package
"@hyperframes/studio-server". The package may have incorrect main/module/exports
specified in its package.json.
```

**Cause**: `packages/studio/vite.config.ts` imports
`@hyperframes/studio-server`. The package.json exports field has
`bun: ./src/index.ts` and `node: ./dist/index.js`. Vite uses esbuild to
bundle the config, and esbuild picks the `node` (or default `import`)
condition, which resolves to `./src/index.ts` — but TypeScript source isn't
directly importable as JS without transpilation, hence the failure.

**Fix**: Build the prerequisite packages in order:

```bash
bun run --filter @hyperframes/parsers       build
bun run --filter @hyperframes/lint          build
bun run --filter @hyperframes/core          build
bun run --filter @hyperframes/studio-server build
```

Then `bun run dev` works. This is automated in `scripts/bootstrap.sh` and
`scripts/run-studio.sh`.

**Why `parsers` and `core` first**: `studio-server` imports from both.
`lint` is also a dependency of `core`. The full dependency order is in
the root `package.json` build script.

---

## 3. The studio needs a sample project in `data/projects/`

**Symptom**: `bun run dev` starts, but `http://localhost:5190/` shows an
empty project list. No way to get into the editor.

**Cause**: `vite.adapter.ts:listProjects()` scans
`packages/studio/data/projects/*` for directories containing `index.html`
or `<dirname>.html`. If the directory doesn't exist, the list is empty.

**Fix**: Either:

- Use the CLI: `npx hyperframes init my-video` from
  `packages/studio/data/projects/`, which scaffolds a blank project.
- Symlink or copy the sample project from this repo:

  ```bash
  ln -s /path/to/hyperframes-study/sample-project \
        hyperframes/packages/studio/data/projects/sample
  ```

`scripts/bootstrap.sh` does the symlink by default.

---

## 4. Git LFS not required for studio dev

**Symptom**: Cloning the full upstream repo pulls 240MB of `.mp4` golden
regression baselines via Git LFS.

**Cause**: `packages/producer/tests/**/output.mp4` are LFS-tracked. These
are only used by the producer's regression test suite.

**Fix**: Use `GIT_LFS_SKIP_SMUDGE=1 git clone ...` (set in
`bootstrap.sh`). You only need LFS if you're running the producer's
regression tests. For studio dev, source files are sufficient.

---

## 5. The runtime artifact is built from `packages/core/src/inline-scripts/`

**Symptom**: `/api/runtime.js` returns 404 or empty content.

**Cause**: `vite.config.ts`'s `devProjectApi()` plugin tries to load the
runtime source from `packages/core/src/inline-scripts/hyperframe.ts` via
Vite's `ssrLoadModule`. If `@hyperframes/core` isn't built, this fails
silently and the runtime endpoint returns 404.

**Fix**: Build `@hyperframes/core` (which runs
`scripts/build-hyperframes-runtime-artifact.ts` to generate
`packages/core/dist/hyperframe.runtime.iife.js`). The dev server then
falls back to reading this file.

Verify with: `curl -sS -o /dev/null -w "%{http_code} %{size_download}\n"
http://localhost:5190/api/runtime.js` — should return `200 230004` (or
similar size).

---

## 6. The studio server's `bun` export condition is Bun-runtime-only

**Symptom**: You import `@hyperframes/studio-server` from a Node script
and get TypeScript source instead of built JS.

**Cause**: The package's `exports` field has conditions `bun`, `node`,
`import`, `types`. The `bun` condition points to source (so Bun can JIT-
transpile). The `node` condition points to `dist/`. The default `import`
condition also points to source.

**Fix**: When importing from Node, either:

1. Build `studio-server` first (preferred — see #2).
2. Use a runtime that supports the `bun` condition (Bun itself, or
   `tsx`/`ts-node` with TypeScript transpilation).
3. Import the dist path directly: `import { createStudioApi } from
   "@hyperframes/studio-server/dist/index.js"`.

---

## 7. File watcher only fires for project files, not arbitrary paths

**Symptom**: You edit a file outside `data/projects/<id>/` and the studio
doesn't reload.

**Cause**: `vite.adapter.ts` only adds project directories to the Vite
watcher. Files outside `data/projects/` are invisible.

**Fix**: Either move the file into a project directory, or symlink it in
and the watcher will follow the symlink target (via `realpathSync`).

---

## 8. Composition ID regex is strict

**Symptom**: Your HTML file isn't recognized as a composition (doesn't
appear in the `compositions` list).

**Cause**: `studio-server/src/routes/projects.ts` filters HTML files with
`/data-composition-id\s*=/.test(content)`. The attribute must be present
in the source HTML.

**Fix**: Ensure your composition has
`<div data-composition-id="something" ...>` at the top level.

---

## 9. GSAP timelines must be paused + registered on `window.__timelines`

**Symptom**: Preview plays but the timeline UI shows no keyframe diamonds,
and `playerStore.keyframeCache` is empty.

**Cause**: The runtime only picks up timelines registered as
`window.__timelines[compositionId] = tl` AND `tl.paused()` must be true
(the runtime seeks it manually; an un-paused timeline would drift on
wall-clock time).

**Fix**: Always:

```js
const tl = gsap.timeline({ paused: true });
// ... add tweens ...
window.__timelines = window.__timelines || {};
window.__timelines["<composition-id>"] = tl;
```

The `<composition-id>` must match the `data-composition-id` attribute on
your composition root.

---

## 10. The render button silently does nothing without Chrome

**Symptom**: Click "Render" in the studio, the progress bar appears at 0%,
then nothing. No error, no MP4.

**Cause**: `vite.adapter.ts:startRender()` checks
`PRODUCER_HEADLESS_SHELL_PATH` then auto-detects a system Chrome. If
neither is found, the render job fails silently in the async IIFE.

**Fix**:

```bash
# Find a Chrome
which google-chrome chromium-browser chromium 2>/dev/null

# Set before starting the studio
export PRODUCER_HEADLESS_SHELL_PATH=/usr/bin/chromium
# or
export PUPPETEER_EXECUTABLE_PATH=/usr/bin/chromium
./scripts/run-studio.sh
```

Check the studio dev server console (the terminal where you ran
`bun run dev`) for `[Studio] @hyperframes/producer dist missing; building
producer package for local renders…` — that's the first sign the render
path is being exercised.

---

## 11. `lefthook install` runs on every `bun install`

**Symptom**: `bun install` output includes `sync hooks: ✔️ (pre-commit, commit-msg)`.

**Cause**: Root `package.json` has `"prepare": "test -d .git && lefthook install || true"`.
This installs git hooks for conventional commits and lint/format checks.

**Fix**: None needed — this is intentional. If the hooks are bothersome,
`lefthook skip` on a per-commit basis, or remove the `prepare` script.

---

## 12. React 19 strict mode double-invokes effects

**Symptom**: Custom hooks fire twice on mount; API calls happen twice;
console logs appear duplicated.

**Cause**: `main.tsx` mounts the app in `<StrictMode>`. React 19
double-invokes effects in development to surface bugs.

**Fix**: This is intentional — write your effects to be idempotent. If
you're seeing actual duplicate API calls, add a `useRef` guard:

```ts
const didInit = useRef(false);
useEffect(() => {
  if (didInit.current) return;
  didInit.current = true;
  // ... do init ...
}, []);
```

Or use the included `useMountEffect` hook in `hooks/useMountEffect.ts`.

---

## 13. Tailwind 3, not 4

**Symptom**: You try to upgrade Tailwind to v4 and styles break.

**Cause**: `packages/studio/package.json` pins `tailwindcss: ^3.4.0`.
The `tailwind.config.js` and `src/styles/tailwind-preset.ts` are written
for v3 syntax.

**Fix**: Stay on Tailwind 3. The HyperFrames team will upgrade when ready;
don't get ahead of them.

---

## 14. Don't use pnpm or npm

**Symptom**: Workspace resolution fails or behaves oddly.

**Cause**: `bun.lock` is the canonical lockfile. `package.json` has
`"workspaces": ["packages/*"]` which Bun, pnpm, and npm all support, but
the workspace protocol (`workspace:*`) and Bun-specific export conditions
are only fully supported by Bun.

**Fix**: Use Bun. AGENTS.md explicitly says: "Package manager: bun (not
pnpm, not npm for workspace operations)".

---

## 15. oxlint + oxfmt, not eslint/prettier

**Symptom**: You try `npx eslint .` and nothing happens.

**Cause**: The repo uses `oxlint` (Oxc's linter) and `oxfmt` (formatter).
Lefthook pre-commit runs them automatically.

**Fix**: `bunx oxlint <files>` and `bunx oxfmt <files>`. Don't add eslint
or prettier configs.

---

## 16. Preview URL is `/api/projects/:id/preview/<file>`, not `/api/preview/...`

**Symptom**: `GET /api/preview/sample/index.html` returns 404.

**Cause**: The preview route is registered as `api.get("/projects/:id/preview/*")`
in `studio-server/src/routes/preview.ts`. There's no top-level `/preview/...`
route.

**Fix**: Use the correct URL:

```bash
# Serve the bundled preview of a project's index.html
curl http://localhost:5190/api/projects/sample/preview/index.html

# Serve a sub-composition file
curl http://localhost:5190/api/projects/sample/preview/compositions/logo-sting.html
```

The bundled preview is a single self-contained HTML blob (CSS/JS inlined,
runtime injected, deterministic `@font-face` declarations added). For our
sample, the index.html preview is ~5KB; for `/preview` (no file specified)
or `/preview/comp/<file>` you get the full inline runtime (~57MB).
