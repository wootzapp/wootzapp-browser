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
gclient sync --nohooks --revision src@refs/tags/152.0.7948.0 --reset --upstream -D --force --no-history --shallow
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
gn gen out/Release --args='is_debug=false dcheck_always_on=false is_component_build=false symbol_level=0 blink_symbol_level=0 v8_symbol_level=0 proprietary_codecs=true ffmpeg_branding="Chrome"'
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

Run the native commands from Chromium's `src/` directory. Profiles are kept
under `~/.local/share/`; close a running browser before reusing its profile.

Native launches require a working Chromium sandbox. For a host reporting
`No usable sandbox!`, use Docker or configure the host sandbox first.

### Headed mode

Headed mode opens a visible browser window. It needs a desktop display;
Docker/noVNC provides a display on servers without a desktop.

```bash
./out/Release/chrome --user-data-dir="$HOME/.local/share/w8-browser" --remote-debugging-port=9222 '--remote-allow-origins=*' about:blank
```

### Headless mode

Headless mode runs without a visible window or desktop display. CDP remains
available for browser actions and observations.

```bash
./out/Release/chrome --headless=new --disable-gpu --user-data-dir="$HOME/.local/share/w8-browser" --remote-debugging-port=9222 '--remote-allow-origins=*' about:blank
```

### Open a specific website

The final argument selects the starting website. Browser flags go before it.

Headed:

```bash
./out/Release/chrome --user-data-dir="$HOME/.local/share/w8-browser" --remote-debugging-port=9222 '--remote-allow-origins=*' https://example.com
```

Headless:

```bash
./out/Release/chrome --headless=new --disable-gpu --user-data-dir="$HOME/.local/share/w8-browser" --remote-debugging-port=9222 '--remote-allow-origins=*' https://example.com
```

### Check CDP

While the browser is running, open:

```text
http://127.0.0.1:9222/json/version
```

The response includes `webSocketDebuggerUrl`, which CDP clients use to
connect to the browser.

## Docker runtime

Docker packages the built browser with CDP, agent-browser, and an optional
noVNC desktop. Build the image once from the overlay repository root:

```bash
CHROMIUM_IMAGE_NAME=wootzapp/w8-core:local ./docker/build-image.sh ../chromium/src
```

The argument points to Chromium's `src/` directory. Source or protocol changes
require a browser rebuild and a new image; starting another session does not.

Run the Docker commands below from `wootzapp-browser/docker/`:

```bash
cd docker
```

Select one image. Local image:

```bash
export CHROMIUM_IMAGE_NAME=wootzapp/w8-core:local
```

Hosted image, without a local build:

```bash
export CHROMIUM_IMAGE_NAME=wootzapp/w8-core:latest
```

### Headed browser

Headed mode starts the browser on a virtual display. noVNC shows that desktop
in a web browser; headed mode is the default.

```bash
AUTHORING_MODE=off CHROMIUM_HEADLESS=0 docker compose up -d --wait
```

Open the desktop:

```text
http://127.0.0.1:6080/vnc.html?resize=scale&autoconnect=1&path=websockify
```

### Headless browser

Headless mode exposes the same CDP endpoint without starting Xvfb, VNC, or
noVNC. It is suitable for automation and CI.

```bash
AUTHORING_MODE=off CHROMIUM_HEADLESS=1 docker compose up -d --wait
```

### Open a specific website

`CHROMIUM_START_URL` selects the starting page. Set `CHROMIUM_HEADLESS` to `0`
for the noVNC desktop or `1` for headless automation.

Headed:

```bash
AUTHORING_MODE=off CHROMIUM_HEADLESS=0 CHROMIUM_START_URL=https://example.com docker compose up -d --wait
```

Headless:

```bash
AUTHORING_MODE=off CHROMIUM_HEADLESS=1 CHROMIUM_START_URL=https://example.com docker compose up -d --wait
```

Additional browser flags go in `CHROMIUM_EXTRA_ARGS`:

```bash
CHROMIUM_EXTRA_ARGS="--disable-extensions" docker compose up -d --wait
```

### Status, ports, and shutdown

Status checks CDP and prints the browser version and endpoints:

```bash
docker compose exec browser chromium-runtime-entrypoint status
docker compose exec browser chromium-runtime-entrypoint version
```

```text
CDP:   http://127.0.0.1:9222/json/version
noVNC: http://127.0.0.1:6080/vnc.html?resize=scale&autoconnect=1&path=websockify
VNC:   127.0.0.1:5900
```

Different host ports:

```bash
CDP_HOST_PORT=19322 NOVNC_HOST_PORT=16380 VNC_HOST_PORT=15980 docker compose up -d --wait
```

The noVNC link then uses port `16380`. Images with different internal ports
can set `CDP_CONTAINER_PORT`, `NOVNC_CONTAINER_PORT`, and `VNC_CONTAINER_PORT`.

For Docker on a remote server, forward the noVNC port from a local terminal:

```bash
ssh -N -L 6080:127.0.0.1:6080 user@SERVER_ADDRESS
```

Stop and remove the container while retaining its profile volume:

```bash
docker compose down
```

### Agent-browser

Agent-browser `0.27.3` connects to the running browser over CDP and performs
actions or reads observations. It does not include a model-driven agent loop.

```bash
docker compose exec browser agent-browser --version
docker compose exec browser agent-browser --cdp 9222 tab new --label demo
docker compose exec browser agent-browser --cdp 9222 tab demo
docker compose exec browser agent-browser --cdp 9222 open https://example.com
docker compose exec browser agent-browser --cdp 9222 snapshot --interactive --json
```

The named tab is brought to the foreground before headed actions. From the
overlay repository root, the same CLI can run on a host with Node.js 24:

```bash
npm ci --prefix agent-browser
./agent-browser/node_modules/.bin/agent-browser --cdp http://127.0.0.1:9222 snapshot --interactive --json
```

## Browser features

The overlay adds structured page observations and named network archives to
Chromium's normal browsing and DevTools support.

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
| `ChromiumRL.getVisualHash` | Hashes compositor-layer geometry and reports a new compositor frame; it is not a screenshot-pixel hash. |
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

### Page capture

ChromiumRL page capture reads the rendered page: DOM nodes, accessibility,
geometry, and browser signals. It returns data to the calling tool; it does
not create an authoring network archive.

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

## Authoring

Authoring prepares named website sessions for repeatable browsing, debugging,
and automation. A session stores responses, selected browser state, and page
routes; capture writes the session and replay reads it.

The modes are `off`, `capture`, and `replay`. Normal browsing uses `off`;
recording a new session needs no browser rebuild.

### Session setup

From `wootzapp-browser/docker/`, select the local image and a dedicated
persistent profile for recordings:

```bash
export CHROMIUM_IMAGE_NAME=wootzapp/w8-core:local CHROMIUM_PROFILE_VOLUME=w8-authoring-example
```

The profile keeps recordings across container restarts. Session names use
letters, numbers, dots, underscores, and dashes; `.` and `..` are not valid.

Open the session profile without recording, for example to sign in:

```bash
AUTHORING_MODE=off CHROMIUM_START_URL=https://example.com CHROMIUM_HEADLESS=0 docker compose up -d --wait
```

### Capture

Capture browses the live website and records supported HTTP/HTTPS responses,
redirects, cookies, localStorage, and application routes. Only visited pages
and requested data are recorded; capture does not record clicks or typing.

```bash
AUTHORING_MODE=capture AUTHORING_SESSION=example CHROMIUM_START_URL=https://example.com CHROMIUM_HEADLESS=0 docker compose up -d --wait
```

Headless capture:

```bash
AUTHORING_MODE=capture AUTHORING_SESSION=example CHROMIUM_START_URL=https://example.com CHROMIUM_HEADLESS=1 docker compose up -d --wait
```

Complete the flow through noVNC or automation. After the final requests,
wait three seconds, check the archive, and stop the container:

```bash
sleep 3
docker compose exec browser test -s /home/wootz/wootz-browser-sessions/Default/WootzAuthoring/sessions/example/index.jsonl
docker compose down
```

Capture appends to an existing session. Use a different `AUTHORING_SESSION`
for a fresh recording.

### Replay

Replay restores recorded cookies and localStorage and serves matching
responses from disk. Page JavaScript runs again; actions come from normal
browsing or an automation tool. Unmatched proxied requests receive `404`.

```bash
AUTHORING_MODE=replay AUTHORING_SESSION=example CHROMIUM_START_URL=https://example.com CHROMIUM_HEADLESS=0 docker compose up -d --wait
```

Headless replay:

```bash
AUTHORING_MODE=replay AUTHORING_SESSION=example CHROMIUM_START_URL=https://example.com CHROMIUM_HEADLESS=1 docker compose up -d --wait
```

Keep the image, profile, session name, and starting URL the same as capture.
`CHROMIUM_RESET_PROFILE=0` is the default; setting it to `1` deletes recordings.

Replay adds `MAP * 0.0.0.0` to hostname resolution. This is an extra offline
guard, not a network firewall. `CHROMIUM_HOST_RESOLVER_RULES` overrides it.

### Native capture and replay

From Chromium's `src/`, capture with a persistent profile:

```bash
./out/Release/chrome --user-data-dir="$HOME/.local/share/w8-authoring" --wootz-authoring-capture --wootz-authoring-session=example https://example.com
```

Wait three seconds after the final requests, close the capture browser, and
replay with the same profile:

```bash
./out/Release/chrome --user-data-dir="$HOME/.local/share/w8-authoring" --wootz-authoring-replay --wootz-authoring-session=example '--host-resolver-rules=MAP * 0.0.0.0' https://example.com
```

Headless capture:

```bash
./out/Release/chrome --headless=new --disable-gpu --user-data-dir="$HOME/.local/share/w8-authoring" --remote-debugging-port=9222 '--remote-allow-origins=*' --wootz-authoring-capture --wootz-authoring-session=example https://example.com
```

Headless replay, after closing capture:

```bash
./out/Release/chrome --headless=new --disable-gpu --user-data-dir="$HOME/.local/share/w8-authoring" --remote-debugging-port=9222 '--remote-allow-origins=*' --wootz-authoring-replay --wootz-authoring-session=example '--host-resolver-rules=MAP * 0.0.0.0' https://example.com
```

### Recording files and limits

Native recordings live under
`~/.local/share/w8-authoring/Default/WootzAuthoring/sessions/<session>/`.
Docker uses the selected profile volume, at
`/home/wootz/wootz-browser-sessions/Default/WootzAuthoring/sessions/<session>/`.

- `index.jsonl` stores response, redirect, storage, cookie, and route records.
- `payloads/` stores response bodies by content hash; identical bodies share a file.
- Capture clears IndexedDB, CacheStorage, and service workers but keeps cookies
  and localStorage. Replay clears live state before restoring recorded values.
- Cookie and localStorage snapshots run after page load and two seconds after
  the last captured response.
- Response bodies over 50 MiB are not archived. IndexedDB, CacheStorage, and
  service workers are not archived.
- `HEAD`, `OPTIONS`, server-sent events, and ping requests are skipped; replay
  returns an empty `204`. WebSockets open silently without recorded messages.
- Downloads, prefetch, DevTools, and early-hints factories are not proxied.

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
