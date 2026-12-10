# Wootzapp Browser

<img src="src/chrome/app/theme/chromium/wootzapp-icon.png" alt="Wootzapp logo" width="120" />

**w8-core** is the Chromium-based engine behind Wootzapp Browser. It supports
interactive browsing, automation, capture, and replay. This repository
contains the maintained source overlay that is applied to a clean Chromium
checkout before the final browser build.

## What Wootzapp Browser provides

- A normal headed desktop browser built on Chromium.
- A headless mode for automation and CI.
- Chrome DevTools Protocol access for external browser tools.
- The ChromiumRL CDP domain for structured capture, observations, comparison,
  layout signals, and model-facing DOM data.
- Named authoring sessions that capture supported network and browser state.
- Offline replay from a previously captured authoring session.

## System requirements

- A 64-bit Linux system, or WSL 2 on Windows.
- At least 32 GiB RAM and 200 GiB free disk space.
- Git, Python 3, and the packages installed by Chromium's dependency script.
- A fast Linux filesystem. On WSL, avoid building under `/mnt/c`.
- Docker with the Compose plugin for the optional Docker/noVNC runtime.

Do not apply the overlay to a Chromium checkout containing unrelated local
changes. Keep the Chromium checkout and this repository beside each other.

## Build Chromium

### 1. Install depot_tools

Create a workspace and clone Chromium's build tools:

```bash
mkdir -p w8-workspace
cd w8-workspace
git clone https://chromium.googlesource.com/chromium/tools/depot_tools.git
export PATH="$PATH:$(pwd)/depot_tools"
```

Add the `export` command to a shell profile to keep `depot_tools` available in
new terminals.

### 2. Fetch the official source

```bash
mkdir -p chromium
cd chromium
fetch --nohooks --no-history chromium
gclient sync --nohooks \
  --revision src@refs/tags/152.0.7948.0 \
  --reset --upstream -D --force --no-history --shallow
```

The fetch creates `chromium/src/` and the `.gclient` configuration.

### 3. Install dependencies and run hooks

```bash
cd src
./build/install-build-deps.sh
gclient runhooks
```

### 4. Build official Chromium first

Generate the Release build with visible, reproducible arguments:

```bash
gn gen out/Release --args='is_debug=false
dcheck_always_on=false
is_component_build=false
symbol_level=0
blink_symbol_level=0
v8_symbol_level=0
proprietary_codecs=true
ffmpeg_branding="Chrome"'
autoninja -C out/Release chrome
./out/Release/chrome --version
```

Keep `dcheck_always_on=false`; the current authoring archive store uses
synchronous file operations.

Do not apply the w8-core files until this build succeeds. This separates
upstream setup failures from w8-core source failures.

## Build w8-core

### 5. Clone the w8-core source overlay

Return to the workspace and clone this repository:

```bash
cd ../..
git clone --depth 1 https://github.com/wootzapp/wootzapp-browser.git
```

The workspace now contains `chromium/`, `depot_tools/`, and
`wootzapp-browser/` beside each other.

### 6. Apply the overlay

```bash
sudo chmod -R u+w chromium/src/
cp -r wootzapp-browser/src/* chromium/src/
```

Only files present under `wootzapp-browser/src/` are copied. The repository
does not contain or replace the complete Chromium checkout.

### 7. Rebuild the browser

```bash
cd chromium
gclient runhooks
cd src
gn gen out/Release
autoninja -C out/Release chrome
./out/Release/chrome --version
```

The second build reuses the Release arguments stored in `out/Release`.

## Run the built browser

Run these commands from the Chromium `src/` directory after the w8-core
rebuild completes.

### Headed mode

Headed mode opens the normal desktop window and exposes CDP locally:

```bash
./out/Release/chrome --user-data-dir=/tmp/w8-core-profile --remote-debugging-address=127.0.0.1 --remote-debugging-port=9222 '--remote-allow-origins=*' about:blank
```

This requires a working desktop display. Use a different `--user-data-dir`
when another browser process is already using this profile. Use the
Docker/noVNC runtime below when the build machine has no desktop display.

### Headless mode

Headless mode runs without a visible browser window:

```bash
./out/Release/chrome --headless=new --disable-gpu --user-data-dir=/tmp/w8-core-profile --remote-debugging-address=127.0.0.1 --remote-debugging-port=9222 '--remote-allow-origins=*' about:blank
```

Replace `about:blank` with a URL to open a specific page. Add other Chromium
flags before the URL.

### Check CDP

While the browser is running, open:

```text
http://127.0.0.1:9222/json/version
```

The response includes `webSocketDebuggerUrl`, which CDP clients use to
connect to the browser.

### Docker and noVNC

The Docker runtime packages an existing `out/Release` build with Xvfb, VNC,
and noVNC. Run the image builder from the `wootzapp-browser` repository and
pass the path to the Chromium `src/` directory:

```bash
CHROMIUM_IMAGE_NAME=wootzapp/w8-core:local \
  ./docker/build-image.sh ../chromium/src
```

The build command stages only the runtime dependencies reported by the
Release target, checks the staged browser, builds the image, and inspects the
result. Rebuild Chromium first when source or protocol files change.

Start the local image:

```bash
CHROMIUM_IMAGE_NAME=wootzapp/w8-core:local \
  docker compose -f docker/compose.yaml up -d --wait
```

To use the hosted image instead, skip the local image build and run:

```bash
docker compose -f docker/compose.yaml up -d --wait
```

Check the browser and print its endpoints:

```bash
docker compose -f docker/compose.yaml exec browser \
  chromium-runtime-entrypoint status
```

Check the bundled agent-browser CLI:

```bash
docker compose -f docker/compose.yaml exec browser \
  agent-browser --version
```

Use a named foreground tab for headed actions, then capture an interactive
snapshot through CDP:

```bash
docker compose -f docker/compose.yaml exec browser \
  agent-browser --cdp 9222 tab new --label demo
docker compose -f docker/compose.yaml exec browser \
  agent-browser --cdp 9222 tab demo
docker compose -f docker/compose.yaml exec browser \
  agent-browser --cdp 9222 open https://example.com
docker compose -f docker/compose.yaml exec browser \
  agent-browser --cdp 9222 snapshot --interactive --json
```

The Docker image pins agent-browser `0.27.3`. The CLI supplies observations
and browser actions; an integrating application supplies any model, prompts,
credentials, limits, and retry policy.

The same pinned CLI can run on the host with Node.js 24 or later:

```bash
cd agent-browser
npm ci
./node_modules/.bin/agent-browser \
  --cdp http://127.0.0.1:9222 snapshot --interactive --json
```

Open the browser desktop at:

```text
http://127.0.0.1:6080/vnc.html?resize=scale&autoconnect=1&path=websockify
```

When Docker runs on a remote server, forward noVNC from the computer where
the browser window will be opened:

```bash
ssh -N -L 6080:127.0.0.1:6080 user@SERVER_ADDRESS
```

CDP is available at:

```text
http://127.0.0.1:9222/json/version
```

The supplied local and hosted images use container ports `9222` for CDP,
`6080` for noVNC, and `5900` for VNC. Change the host ports without editing
the Compose file:

```bash
CDP_HOST_PORT=49335 \
NOVNC_HOST_PORT=16191 \
VNC_HOST_PORT=15911 \
CHROMIUM_IMAGE_NAME=wootzapp/w8-core:local \
  docker compose -f docker/compose.yaml up -d --wait
```

With these values, open noVNC at
`http://127.0.0.1:16191/vnc.html?resize=scale&autoconnect=1&path=websockify`.
The `CDP_CONTAINER_PORT`, `NOVNC_CONTAINER_PORT`, and `VNC_CONTAINER_PORT`
variables are available for an image that uses different internal ports.

Stop and remove the container while retaining its profile volume:

```bash
docker compose -f docker/compose.yaml down
```

## What the overlay provides

The overlay adds w8-core browser behavior while retaining Chromium's normal
desktop build and DevTools support. Its main additions include:

- ChromiumRL commands for structured browser capture and model-facing DOM;
- capture and replay support for named authoring sessions;
- offline-page support used by replay workflows;
- w8-core product names, icons, and desktop branding.

### ChromiumRL CDP domain

The ChromiumRL protocol schema is maintained at:

```text
src/third_party/blink/public/devtools_protocol/domains/ChromiumRL.pdl
```

The complete command surface is:

| Command | Purpose |
| --- | --- |
| `ChromiumRL.enable` | Starts ChromiumRL tracing and selects the touch, layout, CLS, and compositor signals to collect. |
| `ChromiumRL.disable` | Stops ChromiumRL tracing. |
| `ChromiumRL.getTouchTraces` | Returns captured touch events and the elements attributed to them. |
| `ChromiumRL.getLayoutTimings` | Returns element geometry and frame metrics; layout, style, and paint timings are zero placeholders. |
| `ChromiumRL.getCLSAttribution` | Returns cumulative layout-shift entries and their attributed elements. |
| `ChromiumRL.getCompositorLayers` | Returns compositor-layer information, optional paint/transform details, and GPU memory estimates from layer geometry. |
| `ChromiumRL.captureInteraction` | Returns buffered touch, layout, CLS, and compositor signals immediately without performing an interaction; target and duration are ignored. |
| `ChromiumRL.getVisualHash` | Returns a hash of the current visual state and whether a visual update occurred. |
| `ChromiumRL.captureStateSnapshot` | Captures the semantic and visual node state used by the earlier state-comparison API. |
| `ChromiumRL.computeStateDiff` | Compares the current page with a supplied state snapshot. |
| `ChromiumRL.saveDOMState` | Captures a rich DOM state containing styles, XPath information, and layout geometry. |
| `ChromiumRL.compareDOMState` | Compares a saved rich DOM state with the current live page. |
| `ChromiumRL.getAgentObservation` | Returns interactive elements and optional page content for browser navigation. |
| `ChromiumRL.captureStructuredSnapshot` | Captures the structured page graph from DOM, accessibility, and layout data. |
| `ChromiumRL.compareStructuredSnapshots` | Compares two supplied structured snapshots without reading the live document. |
| `ChromiumRL.captureSnapshotDiff` | Captures the live after-state and compares it with a supplied before-snapshot in one call. |
| `ChromiumRL.getModelDOM` | Builds model-facing structured DOM data from a supplied snapshot without recapturing the page. |
| `ChromiumRL.startDOMDiff` | Starts observing DOM mutations and emits diffs when mutations occur. |
| `ChromiumRL.stopDOMDiff` | Stops live DOM-difference tracking. |

Optional filters on touch, layout, and CLS queries are currently ignored.

The domain can also emit `domDiffOccurred`, `layoutShiftDetected`,
`touchInteractionCompleted`, and `layerTreeChanged` events. The exact command
parameters, return objects, events, and type definitions are in
`ChromiumRL.pdl`. A tool does not need to use every command; it selects the
part of the protocol required by its workflow.

These commands are browser-side APIs. A separate harness may call them over
the Chrome DevTools Protocol and decide how to store or use their responses.

### Structured capture example

Connect to a page WebSocket returned by `/json/list`, or attach to a page
target through the browser WebSocket. A CDP client can then send:

```json
{
  "id": 1,
  "method": "ChromiumRL.captureStructuredSnapshot",
  "params": {
    "inViewportOnly": true,
    "includeOffscreen": false
  }
}
```

The returned `result.snapshot` is structured browser data. To build the
model-facing representation from that exact snapshot, send it back without
recapturing the live page:

```json
{
  "id": 2,
  "method": "ChromiumRL.getModelDOM",
  "params": {
    "snapshot": {
      "...": "complete result.snapshot object"
    }
  }
}
```

The placeholder represents the complete snapshot object, not a string.

## Authoring capture and replay

Authoring has two separate browser runs. Capture visits the live site and
writes an archive. Replay reads that archive. Both runs must use the same
profile and session name.

`AUTHORING_MODE=off` runs normal browsing and is the default.

Capture appends to the named session. Use a new session name for a fresh
recording.

### Capture with Docker

```bash
export CHROMIUM_IMAGE_NAME=wootzapp/w8-core:local
export CHROMIUM_PROFILE_VOLUME=w8-authoring-example
export CHROMIUM_START_URL=https://example.com
export AUTHORING_MODE=capture
export AUTHORING_SESSION=example

docker compose -f docker/compose.yaml up -d --wait --force-recreate
```

Use the browser through noVNC and complete the flow that must be recorded:

```text
http://127.0.0.1:6080/vnc.html?resize=scale&autoconnect=1&path=websockify
```

Wait for the final requests and client-state snapshot, then check the archive:

```bash
sleep 3
docker compose -f docker/compose.yaml exec browser sh -c \
  'test -s /home/wootz/wootz-browser-sessions/Default/WootzAuthoring/sessions/example/index.jsonl'
docker compose -f docker/compose.yaml exec browser find \
  /home/wootz/wootz-browser-sessions/Default/WootzAuthoring/sessions/example \
  -maxdepth 2 -type f
```

Stop and remove only the capture container. The named profile volume keeps the
archive:

```bash
docker compose -f docker/compose.yaml stop browser
docker compose -f docker/compose.yaml rm -f browser
```

### Replay with Docker

Keep `CHROMIUM_IMAGE_NAME`, `CHROMIUM_PROFILE_VOLUME`, and
`CHROMIUM_START_URL` unchanged. Change only the mode:

```bash
export AUTHORING_MODE=replay

docker compose -f docker/compose.yaml up -d --wait --force-recreate
docker compose -f docker/compose.yaml exec browser \
  agent-browser --cdp 9222 snapshot --interactive --json
```

Replay automatically adds `MAP * 0.0.0.0` as the host resolver rule. Set
`CHROMIUM_HOST_RESOLVER_RULES` only to replace that rule. Do not set
`CHROMIUM_RESET_PROFILE=1` for replay; it deletes the archive with the profile.

### Direct browser commands

Capture:

```bash
./out/Release/chrome \
  --user-data-dir="$HOME/.local/share/w8-authoring" \
  --remote-debugging-address=127.0.0.1 \
  --remote-debugging-port=9222 \
  '--remote-allow-origins=*' \
  --wootz-authoring-capture \
  --wootz-authoring-session=example \
  https://example.com
```

After the final page action, wait three seconds and close the capture browser.
Replay with the same profile, session, and start URL:

```bash
./out/Release/chrome \
  --user-data-dir="$HOME/.local/share/w8-authoring" \
  --remote-debugging-address=127.0.0.1 \
  --remote-debugging-port=9222 \
  '--remote-allow-origins=*' \
  --wootz-authoring-replay \
  --wootz-authoring-session=example \
  '--host-resolver-rules=MAP * 0.0.0.0' \
  https://example.com
```

The direct archive is stored at:

```text
~/.local/share/w8-authoring/Default/WootzAuthoring/sessions/example/
├── index.jsonl
└── payloads/sha256_...
```

### Internal flow

Capture proxies navigation, document, worker, and service-worker requests.
It clears IndexedDB, CacheStorage, and service workers, but keeps cookies and
`localStorage`.
Each completed response is stored once by content hash under `payloads/`.
`index.jsonl` holds `response`, `redirect`, `storage_state`, `cookie_state`,
and `same_document_route` records. Cookies and `localStorage` are sampled after
page load and two seconds after the last captured response.

Replay loads the index, clears live cookies and application storage, restores
the archived cookies and `localStorage`, then releases page requests. Request
matching checks the exact request first, followed by normalized fields,
static/document query fallbacks, scored fields, and document/SPA shell fallbacks.
An unmatched proxied request receives a `404` replay-miss response.

WebSocket traffic is not recorded. Replay creates an open, silent WebSocket:
outgoing frames are discarded and no incoming frames are produced.

### Boundaries

- Response bodies larger than 50 MiB are not archived.
- IndexedDB, CacheStorage, and service workers are cleared but not archived.
- `HEAD`, `OPTIONS`, server-sent events, and ping requests are not captured;
  replay returns a synthetic `204` for them.
- Downloads, prefetch, DevTools, and early-hints factories are not proxied.
  Keep the resolver rule enabled for an offline boundary.
- If both mode flags are supplied, replay mode takes precedence.

## Repository layout

- `src/` contains the maintained source overlay copied onto Chromium.
- `agent-browser/` pins the agent-browser CLI for host and Docker use.
- `docker/` contains the local image builder and Docker/noVNC runtime.
- `README.md` documents the reproducible desktop build.
- `LICENSE` contains the project license.

Generated browser runtime files are staged under `docker/build/` and are not
committed.

## License

The w8-core source overlay is licensed under the GNU Affero General Public
License v3.0. See [`LICENSE`](LICENSE).
