<!--
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
-->
# Muse Nyx Browser Harness (M14–M19)

The browser harness is a pure Pascal (`pas2js 3.3.1`) frontend built on the
pinned [`vendor/nyx`](../vendor/nyx) browser backend and hosted same-origin by
the native loopback daemon (`muse.serviced --web-root build/browser`). The
browser never opens Argo storage directly and never receives server-side
filesystem paths or Argo peer credentials.

## Layout and Separation

All browser build outputs stay under `build/browser/`, completely isolated from
native compiler outputs under `build/native/<version>/<cpu>-<os>/`:

- `build-browser.ps1` — discovers `pas2js` (`-Compiler`, `$env:PAS2JS`, `PATH`,
  or fpcupdeluxe path) and its matched `pas2js.cfg`, checks the pinned
  `vendor/nyx` submodule, compiles `browser/muse.harness.lpr` into
  `build/browser/muse.harness.js`, copies `browser/index.html` and
  `browser/style.css` into `build/browser/`, and runs `node --check` when Node
  is available.
- `browser/index.html` — minimal HTML5 shell with **zero inline `<script>`**
  and **zero inline `style="..."` attributes**, loading `./style.css` and
  `./muse.harness.js` via relative URLs so strict CSP (`default-src 'self';
  script-src 'self'; style-src 'self'; connect-src 'self'; object-src 'none';
  base-uri 'none'`) works without `'unsafe-inline'`.
- `browser/style.css` — responsive dark and light-readable theme tested for
  both wide desktop (`1280x800`) and narrow mobile (`420x844`) viewports.
- `browser/muse.browser.state.pas` — pure Pascal application state, RFC 4648
  Base64 codec, UTF-8 / lossy display decoder, raw hex dump & parser,
  outcome-table presentation mapper, retry selector preservation, and sign-out
  state wiping. Zero DOM or Nyx dependencies.
- `browser/muse.browser.api.pas` — typed same-origin `fetch` JSON + Base64 /
  `Uint8Array` client speaking `X-Muse-Protocol: 1` over `/v1/*` with
  `cache: 'no-store'`, `credentials: 'same-origin'`, and `redirect: 'error'`.
- `browser/muse.browser.ui.pas` — Nyx-composed views for Sign-in / local admin
  bootstrap (M14), simple Chat Home (M14), on-demand Session History drawer
  (M15), Model Switch modal (M16), and Admin-only workspace (Accounts M14,
  Collections M17, Learning Jobs M18, Releases M19, Compare Runs and
  [Themis training](themis.md#train-in-nyx)).
- `browser/muse.harness.lpr` — `TBrowserApplication` entrypoint wiring
  `TMuseBrowserState`, `TMuseBrowserApi`, and `TMuseBrowserUi`.

## Building and Hosting Same-Origin

```powershell
# 1. Build the browser bundle into build/browser/
./build-browser.ps1 -Clean

# 2. Verify native build remains completely isolated from browser dependencies
./build.ps1 -Rebuild -Win64 -Tests accounts

# 3. Serve the Nyx app and /v1/* API same-origin on loopback
./build/native/3.3.1/x86_64-win64/bin/muse.serviced.exe `
  --root E:\muse-service-data `
  --port 45101 `
  --web-root build/browser
```

Then open `http://127.0.0.1:45101/` in a local browser. No Node, Python, or
external dev proxy is required to host the application.

Use `./build-browser.ps1 -Clean -TestState` for the optional Node test.
It compiles [the Pascal state tests](../tests/browser/muse.browserstate.lpr)
separately from the browser application. They check byte-preserving retries,
replay, switching away from an empty branch, switching accounts, and stale
collection and release responses. The build checks its staged output before
copying assets. `-Clean` asks the compiler to rebuild and preserves unrelated
files in the destination.

## What `vendor/nyx` Provides vs Harness Additions

### Provided by pinned `vendor/nyx` (`7b84cbf`)

- `INyxUI` (`NewNyxUI`) + `TNyxRenderSettingsBrowserImpl` mounting root views
  into `#muse-root`.
- `INyxContainer` (`NewNyxContainer`) for top-level views, cards, header bar,
  transcript host, composer dock, history drawer, modal backdrops, and admin
  workspace container.
- `INyxElementStaticText` (`NewNyxStaticText`) for titles, labels, status
  banners, branch strip, and confirmation summaries.
- `INyxElementInput` (`NewNyxInput`) for username, password (`type="password"`),
  branch search, rename, modal title, and generation options.
- `INyxElementInputMulti` (`NewNyxInputMulti`) for the primary chat composer.
- `INyxElementButton` (`NewNyxButton`) for primary actions across auth, header,
  composer, retry banner, drawer, and modals.
- `INyxElementCheckbox` (`NewNyxCheckbox`) for Raw Hex Prompt mode, archived
  history toggle, and cloud option flags.

### Supplied by the Muse harness (outside `vendor/nyx`)

- **Native HTML controls absent from Nyx:** `<select>` / `<option>` (model &
  exact published revision pickers, roles, learning modes), `<input type="file">`
  (chunked binary source uploads & `.ctx` checkpoint imports), `<table>` (admin
  accounts, collection sources, diffs, learning jobs, revisions, release audit),
  and `<pre>` (monospaced lossless hex dumps and verbatim plain-text turns).
- **CSP-safe visibility & responsive layout:** CSS classes (`.muse-hidden` and
  flexbox/grid breakpoints in `browser/style.css`) govern visibility and
  responsive layout rather than relying on Nyx's inline `style` attributes or
  window resize re-renders.
- **Keyboard send, scroll, & Blob downloads:** `keydown` handler on the Nyx
  composer (`Enter` / `Ctrl+Enter` sends; `Shift+Enter` inserts a newline),
  transcript auto-scroll, and lossless `Uint8Array` + `Blob` checkpoint `.ctx`
  downloads.
- **Startup without inline `<script>`:** `build-browser.ps1` appends a small
  `DOMContentLoaded` `rtl.run()` footer via pas2js `-Ja` into
  `build/browser/muse.harness.js` so `browser/index.html` needs zero inline
  scripts.
- **`pas2js 3.3.1` compatibility note for pinned `vendor/nyx` (`7b84cbf`):**
  Upstream `vendor/nyx/src/nyx.element.pas` declares `GetSize` and `SetSize` as
  `strict private`, which causes `pas2js 3.3.1` (including upstream
  `nyx_web_socket.lpr`) to reject derived classes implementing `INyxElement`
  sub-interfaces (`INyxContainer`, `INyxElementBrowser`). Without modifying the
  pinned `vendor/nyx` submodule, `build-browser.ps1` stages a build-time
  copy of the units and moves those declarations to `protected` there. The
  pinned browser backend also writes style attributes during initialization,
  including empty declarations. Chromium reported 114 CSP violations on the
  initial mount. The staged units skip unchanged styles and use DOM style
  properties for the remaining writes. Keep the policy unchanged. Retire
  the staging changes after both fixes land in Nyx and the new pin passes
  compilation and a real browser console check.

## Compare saved runs

Open **Admin → Compare Runs → Try an example** for seven synthetic cases.
The example covers an incomplete prefix, a regression, an empty answer,
repeated bytes, an unconfirmed ending and a binary response. Choosing a real
file replaces the example. The viewer reads local files with the browser's
FileReader. It never sends reports to the server or starts inference or
learning. Leaving the tab, signing out or choosing **Clear files** discards
the comparison.

Choose a **Baseline** and a **Candidate** from the same evaluation suite.
The two reports must use the same format. Each file may contain up to
20,000 data rows and 16 MiB of unquoted UTF-8 tab-separated text. The limit
per field is 1 MiB. Column order is flexible. Use one row per case per mode.

| Files | Matching rule | Ending evidence |
| --- | --- | --- |
| Neon per-case evaluation TSVs | Match `id` and check group, domain, record kind, expected bytes and end labels. | For the current exporter, add the original input TSV under **Inputs** to see prompts, history and verified endings. |
| Two `muse.stoptrial` TSVs | Select a policy, stopping mode and cloud mode on each side. Match case index and offset and check prompt and reference bytes. | Compare outputs and prefix lengths only. Offset and match of −1 mean there was no reference. |

The viewer cannot verify that two exports came from the same model or
suite. Use the experiment manifests to confirm provenance. Repeated keys,
unmatched cases and conflicting labels stay visible outside the paired
totals. When available, prompt and history bytes must agree across files.
Any conflicting truncation or censorship flag also excludes the pair, even
if a run exports only one of those flags. Use the original evaluation file
and only data you have permission to inspect.

A **win** gains an exact completed reply. A **regression** loses one.
Only rows with a witnessed end and explicit evidence that the reference
was neither truncated nor censored are eligible. These three flags can
come from a matching input row or both self-contained reports. An exact
empty reply qualifies. **Changed** covers other differences in output,
prefix match, reason or budget. **Same** can still have different latency
or disk reads. Missing optional measurements are omitted.

Select a case to inspect the first difference between the two outputs.
Offsets start at zero. Text mode marks the containing UTF-8 character and
escapes invalid bytes. **Hex** marks the exact byte. An **End** label
indicates that one output ended there. **Read from start** expands a long
excerpt in bounded blocks. The divergence cause in a Neon row describes that
run versus its reference, independently of the two-output highlight.

## Session and learning behavior

- **Options → Adaptive search** starts enabled. Muse uses the prompt, recent
  history and active model to choose rounds, byte extent, backtracks, island
  and cloud work per turn. Seed and cloud mode controls still apply. The
  same policy follows a contextual branch. Switch adaptive search off and
  keep Options open when sending to use the manual limits. Turning it on
  again leaves the old numbers editable for the next manual run.
- Every response belongs to the browser session that started the request.
  Signing out invalidates outstanding callbacks and clears hidden controls,
  including drafts, file inputs, retry details and model selectors. A pending
  file read cannot continue under the next account.
- The service pages from the earliest turn. For long histories Muse fetches
  the last 50 turns using the reported total, checks the branch tip, and
  prepends older pages only when their parent links and counts still agree.
  A changed conversation requires a refresh.
- A failed send keeps the prompt. **Retry** replays the original bytes and
  options. To use a different budget, change **Options** and press **Send**.
  During a send the branch and model selectors stay fixed. A model switch
  on an empty chat drops the old branch binding.
- Collection, diff, and release data follow the selected model. Comparing
  a revision keeps its identifier in the freeze form. Freezing supplies
  the model, selection and base to the job form with a new request ID.
  **Publish**, **Rollback** and **Collect** ask for confirmation.
- The upload client checks the cumulative byte offset after each append.
  If an acknowledgement is lost, inspect the collection before restarting.
  The append endpoint still lacks idempotent chunk replay.

## Security, XSS, Raw-Byte, and Outcome Contracts

1. **In-memory session token and sign-out wipe (M14):**
   - The bearer session token lives strictly in RAM inside `TMuseBrowserState`
     (never stored in `localStorage`, `sessionStorage`, or cookies).
   - Clicking **Sign Out** calls `POST /v1/auth/sign-out`, cancels job polling,
     clears all state arrays/records, wipes transcript/history/modal/admin DOM,
     unmounts the Admin button and workspace from DOM, and clears all inputs so
     a second user signing into the same browser sees zero prior private data.
2. **Admin UI isolation (M14, M17–M19):**
   - For ordinary users (`role = 'user'`), the **Admin** button and Admin
     workspace are completely absent from the DOM (not merely hidden).
   - Authoritative enforcement remains on the native service (`403 Forbidden`).
3. **Strict plain-text rendering & lossless raw bytes (M02, M14):**
   - Every prompt and reply is rendered strictly via `.textContent` — zero
     `innerHTML` anywhere in `browser/`. Markup-like text such as
     `<script>alert(1)</script>` displays literally and never executes.
   - Exact `PromptBytes` and `ReplyBytes` (`TByteArray`, `0x00..0xFF`) are stored
     independently of lossy UTF-8 text decoding. Each turn's **Raw Bytes / Hex**
     toggle renders exact `byte_length` and a verbatim hex dump preserving
     embedded NULs and invalid UTF-8 sequences (such as all 267 bytes of
     `tests/fixtures/bytes.bin`).
   - **Raw Hex Prompt** mode lets callers submit exact binary frames (including
     empty 0-byte frames).
4. **Outcome Table mapping & safe retry (M13-03, M14):**
   - Every outcome in `docs/context.md#outcome-and-persistence-contract` maps to
     a distinct visual state: `Complete`, `Complete · Search Limited` (with
     reported budget kept separate from failure/partial),
     `Complete · Lookup Limited`, `Completed Empty (0 bytes)`,
     `Model Switched (Neutral Rebind)`, `Best-Effort Partial`,
     `No Candidate · Hard Exhausted`, `No Candidate`, and
     `Unavailable / Damaged / Conflict`.
   - Diagnostics render in a separate collapsible panel away from transcript
     bytes.
   - On network failure, service unavailability, damaged storage, stale-tip
     conflict, or `no_candidate`, the harness **never appends a bubble or
     advances the branch tip**. It keeps the composer unchanged. When offered,
     **Retry** replays the exact original `RequestId`,
     branch/parent selectors, model/revision, prompt bytes, and options.

## Manual & Live Browser Verification Checklist

1. **Build & syntax:** Run `./build-browser.ps1 -Clean` and confirm `pas2js`
   exits `0`, `node --check build/browser/muse.harness.js` passes, and
   `build/browser/` contains only `index.html`, `style.css`, and
   `muse.harness.js`.
2. **CSP & same-origin hosting:** Start `muse.serviced --web-root build/browser`,
   open `http://127.0.0.1:<port>/`, confirm zero CSP script violations and
   `GET /../secret` returns `404`.
3. **Auth, role boundary & sign-out:** Bootstrap admin or sign in as `alice`
   (`user`) — confirm **Admin** button is absent from DOM. Send a real turn on
   published Argo v2 and v3 models via keyboard (`Enter` / `Ctrl+Enter`). Sign
   out during a request, sign in as `bob` in the same tab, and verify zero
   transcript, history, or account state from `alice` remains visible.
4. **Raw bytes & XSS:** Send `<script>alert(1)</script>` and verify inert plain
   text. Enable **Raw Hex Prompt**, submit `bytes.bin` hex bytes and an empty
   0-byte prompt, and compare the **Raw Bytes / Hex** dump and `byte_length`
   against the native M13 service response.
5. **Outcome & retry parity:** Exercise complete, complete-but-search-limited,
   completed empty (0 bytes), best-effort partial, hard state exhaustion
   (`max_active_states = 1`), damaged pack, and disconnected daemon; verify no
   bubble/tip advance on failure and that **Retry** reuses the exact `RequestId`
   and commits once upon recovery.
6. **Responsive viewports:** Check both `1280x800` desktop and `420x844` narrow
   viewports across Chat Home, History drawer, Model Switch modal, and Admin
   tabs.
7. **M15–M19 workflows:** Exercise History search/rename/archive/restore/delete
   (preserving surviving child branches), Model Switch (**Start fresh chat** vs
   **Branch with history**), and as `admin` exercise Accounts, chunked binary
   Collections + diff + selection freeze, Learning Jobs + timing/stats + cancel,
   and guarded CAS Publish / Rollback / Collect / Orphan Pin Recovery / Audit.
