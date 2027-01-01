# Building an app for ApexApp

This is the integration guide for a **web app that runs inside ApexApp** — the
desktop shell that hosts your frontend and lends it access to POS hardware.

- Repository: <https://github.com/deniskipeles/apexapp>
- Protocol source of truth: [`src/modules/bridge.ts`](../src/modules/bridge.ts)
- ApexKit backend (your server, database, auth, APIs): use the ApexKit docs
  search API described in [ApexKit docs for AI](#apexkit-docs-for-ai) instead of
  guessing. This document deliberately does **not** restate ApexKit.

This page is written to be handed to an AI coding agent as-is. Everything below
is the complete, current message contract: no other message types are handled.

## 1. What you are building

ApexApp is a Tauri desktop window that contains two webviews:

| Webview | Loads | Purpose |
| --- | --- | --- |
| `#frame-app` | `http://localhost:5000/` (your app) | The tenant frontend you build |
| `#frame-dash` | `http://localhost:5000/_dashboard` | The ApexKit admin dashboard |

ApexApp also runs the ApexKit server as a sidecar process, so your frontend and
API share an origin (`http://localhost:5000`). Your app is a normal web app: it
talks to its own backend over `fetch`, and talks to the *desktop shell* over
`postMessage`.

```
┌──────────────────────────── ApexApp window ────────────────────────────┐
│  host document (ApexApp, Tauri)                                        │
│    ├── #frame-app  ── your frontend (localhost:5000)                   │
│    └── #frame-dash ── ApexKit dashboard (localhost:5000/_dashboard)    │
└────────────────────────────────────────────────────────────────────────┘
        your frontend ── postMessage ──▶ host ──▶ printer / drawer / scale
        your frontend ◀── postMessage ── host ◀── hardware events
```

Your app can also be opened in a **separate native window** (Settings → "Open in
separate window", or `__apexapp_open_dashboard { newWindow: true }`). That window
loads your app directly, so it has **no bridge**. Always detect the host first
and degrade gracefully (see [Environment detection](#2-environment-detection)).

## 2. Environment detection

```js
// true only when rendered inside the ApexApp host
export const isApexAppHost = window.parent !== window;
```

Rules of thumb:

| Situation | `window.parent !== window` | Bridge available |
| --- | --- | --- |
| Embedded in the ApexApp window | `true` | yes |
| Opened in a separate native window | `false` | no |
| Opened in a plain browser (dev, phone on the LAN) | `false` | no |

For hardware features, prefer a capability check over a browser check:

```js
const info = await request('__apexapp_get_device_info', undefined, '__apexapp_device_info');
if (info.info.capabilities.hasHardwarePrinter) {
  // show "Print to printer" UI
} else {
  // fall back to window.print() or a download
}
```

## 3. Transport rules

1. Send with `window.parent.postMessage(message, '*')`.
2. Receive with `window.addEventListener('message', handler)` on your own window.
3. Every message has a `type` string starting with `__apexapp_`.
4. Requests carry their arguments in a `payload` object (may be omitted).
5. Responses are separate messages whose `type` is the response type. There is
   **no request id**: correlate by response type, and keep at most one in-flight
   request per response type.
6. The host replies to the window that sent the request (`event.source`), so a
   response is only delivered to the frame that asked.
7. Some requests are fire-and-forget and never answer; the reference below says
   so explicitly.
8. Unknown `__apexapp_*` types are ignored, so newer apps keep working on older
   shells. Check `capabilities` before relying on a feature.

## 4. Quick start: a small client

Drop this in your app (`src/apexapp.ts` or `apexapp.js`) and import it wherever
you need hardware access. It is dependency-free and safe to load in a browser.

```js
// apexapp.js — thin client for the ApexApp host bridge
export const isApexAppHost = window.parent !== window;

const pending = new Map(); // responseType -> { resolve, reject, timer }

window.addEventListener('message', (event) => {
  const data = event.data;
  if (!data || typeof data.type !== 'string') return;
  const waiter = pending.get(data.type);
  if (!waiter) return;
  clearTimeout(waiter.timer);
  pending.delete(data.type);
  if (data.error && data.success === false) waiter.reject(new Error(data.error));
  else waiter.resolve(data);
});

function send(type, payload) {
  window.parent.postMessage({ type, payload }, '*');
}

/** Fire-and-forget request. */
export function emit(type, payload) {
  if (!isApexAppHost) return;
  send(type, payload);
}

/** Request that waits for `responseType`. Rejects on timeout. */
export function request(type, payload, responseType, timeoutMs = 5000) {
  if (!isApexAppHost) {
    return Promise.reject(new Error('ApexApp host not available'));
  }
  if (pending.has(responseType)) {
    return Promise.reject(new Error(`A request for ${responseType} is already in flight`));
  }
  return new Promise((resolve, reject) => {
    const timer = setTimeout(() => {
      pending.delete(responseType);
      reject(new Error(`Timed out waiting for ${responseType}`));
    }, timeoutMs);
    pending.set(responseType, { resolve, reject, timer });
    send(type, payload);
  });
}

/** Subscribe to host-pushed events (scan results, printer changes, deep links). */
export function on(type, handler) {
  const listener = (event) => {
    if (event.data?.type === type) handler(event.data);
  };
  window.addEventListener('message', listener);
  return () => window.removeEventListener('message', listener);
}
```

Convenience wrappers built on the two primitives:

```js
export const apex = {
  deviceInfo: () => request('__apexapp_get_device_info', undefined, '__apexapp_device_info'),

  print: (payload, timeoutMs = 15000) =>
    request('__apexapp_print_request', payload, '__apexapp_print_response', timeoutMs),

  printer: () => request('__apexapp_get_printer', undefined, '__apexapp_printer_state'),

  openCashDrawer: (payload = {}) =>
    request('__apexapp_open_cash_drawer', payload, '__apexapp_cash_drawer_response'),

  scanCamera: () => emit('__apexapp_camera_scan_request'),
  scanUsb: () => emit('__apexapp_usb_scan_request'),
  onScan: (handler) => on('__apexapp_scan_result', handler),

  beep: (frequency = 1200, durationMs = 150) => emit('__apexapp_beep', { frequency, durationMs }),

  notify: (payload) => request('__apexapp_notify', payload, '__apexapp_notify_response'),
  onNotificationAction: (handler) => on('__apexapp_notification_action', handler),

  exportFile: (payload) => request('__apexapp_export_file', payload, '__apexapp_export_response'),

  readScale: (payload = {}) =>
    request('__apexapp_read_scale', payload, '__apexapp_scale_reading', 8000),

  poleDisplay: (payload) => request('__apexapp_pole_display', payload, '__apexapp_pole_response'),

  authenticate: (reason) =>
    request('__apexapp_authenticate_biometrics', { reason }, '__apexapp_biometrics_result'),

  setKiosk: (enabled) => request('__apexapp_set_kiosk', { enabled }, '__apexapp_kiosk_response'),
  setFullscreen: (enabled) => emit('__apexapp_set_fullscreen', { enabled }),

  openDashboard: (path, newWindow = false) =>
    emit('__apexapp_open_dashboard', { path, newWindow }),

  clipboardWrite: (text) => emit('__apexapp_clipboard_write', { text }),
  clipboardRead: () => request('__apexapp_clipboard_read', undefined, '__apexapp_clipboard_data'),

  keepAwake: (enabled) => emit('__apexapp_set_wakelock', { enabled }),

  battery: () => request('__apexapp_get_battery', undefined, '__apexapp_battery_status'),
  network: () => request('__apexapp_get_network', undefined, '__apexapp_network_status'),
};
```

## 5. Message reference

`Iframe ➔ Host` requests, and the response the host posts back.

| Request `type` | Payload | Response `type` | Answer |
| --- | --- | --- | --- |
| `__apexapp_get_device_info` | – | `__apexapp_device_info` | `{ info }` |
| `__apexapp_print_request` | `{ html, file_path?, file_name?, custom_dir?, copies? }` | `__apexapp_print_response` | `{ success, savedPath?, error? }` |
| `__apexapp_get_printer` | – | `__apexapp_printer_state` | `{ printerId, printerName }` |
| `__apexapp_open_cash_drawer` | `{ printerId?, pin? }` | `__apexapp_cash_drawer_response` | `{ success, error? }` |
| `__apexapp_camera_scan_request` | – | *(event)* `__apexapp_scan_result` | `{ value, source }` |
| `__apexapp_usb_scan_request` | – | *(event)* `__apexapp_scan_result` | `{ value, source }` |
| `__apexapp_read_scale` | `{ port?, baudRate? }` | `__apexapp_scale_reading` | `{ reading }` |
| `__apexapp_pole_display` | `{ port?, line1, line2 }` | `__apexapp_pole_response` | `{ success, error? }` |
| `__apexapp_notify` | `{ title, body?, tenantId?, icon?, action?, id? }` | `__apexapp_notify_response` | `{ success }` |
| `__apexapp_beep` | `{ frequency?, durationMs? }` | – | fire-and-forget |
| `__apexapp_export_file` | `{ file_name, base64_data, custom_dir?, auto_open? }` | `__apexapp_export_response` | `{ success, filePath?, error? }` |
| `__apexapp_authenticate_biometrics` | `{ reason? }` | `__apexapp_biometrics_result` | `{ authenticated, error? }` |
| `__apexapp_set_kiosk` | `{ enabled }` | `__apexapp_kiosk_response` | `{ success, error? }` |
| `__apexapp_set_fullscreen` | `{ enabled }` | – | fire-and-forget |
| `__apexapp_open_dashboard` | `{ path?, newWindow? }` | – | fire-and-forget |
| `__apexapp_clipboard_write` | `{ text }` | – | fire-and-forget |
| `__apexapp_clipboard_read` | – | `__apexapp_clipboard_data` | `{ text }` |
| `__apexapp_set_wakelock` | `{ enabled }` | – | fire-and-forget |
| `__apexapp_get_battery` | – | `__apexapp_battery_status` | `{ status }` |
| `__apexapp_get_network` | – | `__apexapp_network_status` | `{ network }` |

Host-pushed events (no request needed):

| Event `type` | Payload | When |
| --- | --- | --- |
| `__apexapp_scan_result` | `{ value, source }` | A camera or USB scan completed |
| `__apexapp_printer_connected` | `{ printerId, printerName }` | Operator picked a printer in Settings |
| `__apexapp_printer_disconnected` | – | Operator disconnected the printer |
| `__apexapp_notification_action` | `{ action }` | Operator clicked a desktop notification |

Events are broadcast to both the app and the dashboard iframe. Filter by `type`
and ignore anything you do not handle.

## 6. Messages in detail

### 6.1 Device info and capabilities

```js
window.parent.postMessage({ type: '__apexapp_get_device_info' }, '*');
```

```json
{
  "type": "__apexapp_device_info",
  "info": {
    "client": "desktop",
    "platform": "windows",
    "formFactor": "desktop",
    "osVersion": "10.0.19045",
    "arch": "x86_64",
    "deviceModel": "TILL-01",
    "appVersion": "0.1.0",
    "screen": { "width": 1280, "height": 800, "pixelRatio": 1 },
    "capabilities": {
      "hasHardwarePrinter": true,
      "hasCashDrawer": true,
      "hasSerialScale": true,
      "hasPoleDisplay": true,
      "hasCameraScanner": true,
      "hasUsbScanner": true,
      "hasHaptics": false,
      "hasBiometrics": true,
      "hasBattery": false,
      "hasTouch": false
    }
  }
}
```

Notes:

- `platform` is `windows`, `macos` or `linux`; `arch` is the Rust target arch.
- `deviceModel` is the machine hostname. Use it as the till/station name.
- `screen.width`/`height` are the **host window** CSS pixels, not the screen.
- `hasTouch` is derived from the touch capability of the host window.
- `hasBattery` is reported as `false` for desktop stations; use
  `__apexapp_get_battery` if you need the real reading.
- If the platform query fails, the host still answers with the same shape and a
  `windows` default, so this call always resolves.

### 6.2 Printing

The host prints through the printer selected in Settings, or silently writes an
HTML file when no physical printer is selected (the "virtual PDF" mode).

Request:

```js
window.parent.postMessage(
  {
    type: '__apexapp_print_request',
    payload: {
      html: '<div style="width:220px;font-family:monospace">…</div>',
      file_name: 'order-1042',      // optional
      custom_dir: '/Users/till/Desktop', // optional, overrides Settings
      copies: 1,                    // optional, 1..20
    },
  },
  '*'
);
```

Response:

```json
{ "type": "__apexapp_print_response", "success": true, "savedPath": "/Users/till/ApexApp_Receipts/order-1042.html" }
{ "type": "__apexapp_print_response", "success": false, "error": "Printer offline" }
```

Fields:

| Field | Type | Meaning |
| --- | --- | --- |
| `html` | `string` | Required. HTML for receipts, raw ESC/POS text for hardware printers |
| `file_path` | `string` | Optional. Print an existing file instead of `html` |
| `file_name` | `string` | Optional. Base name for the saved receipt (`.html` appended if missing) |
| `custom_dir` | `string` | Optional. Directory for the saved file, overrides the Settings folder |
| `copies` | `number` | Optional. 1–20, defaults to 1. Values outside the range are clamped |

Behaviour:

- With no printer selected, the receipt is saved as HTML and `savedPath` is
  returned. `copies` has no effect on the saved file.
- With a hardware printer selected, `html` is sent as raw content, once per
  copy. Use plain text or ESC/POS for that path.
- `file_path` jobs go through the OS spooler and honour `copies`.
- The file name comes from `file_name`, else from the Settings base name, else
  `Receipt_<YYYY-MM-DD_HH-mm-ss>.html`. Ask `__apexapp_get_printer` first if your
  UI needs to show which destination will be used.

Receipt HTML tips:

- Thermal paper is 58 mm (≈ 220 px) or 80 mm (≈ 302 px / 576 dots). Design for
  one of those widths, monospace, black on white, no external assets.
- Inline all CSS. The receipt is rendered/saved offline.
- Keep it under a few hundred kilobytes.

### 6.3 Printer state

```js
window.parent.postMessage({ type: '__apexapp_get_printer' }, '*');
```

```json
{ "type": "__apexapp_printer_state", "printerId": "EPSON TM-T20III", "printerName": "Front Counter" }
```

`printerId` and `printerName` are `null` when nothing is selected. The host also
pushes `__apexapp_printer_connected` / `__apexapp_printer_disconnected` when the
operator changes the printer, so listen instead of polling.

### 6.4 Cash drawer

```js
window.parent.postMessage({ type: '__apexapp_open_cash_drawer', payload: { pin: 0 } }, '*');
```

```json
{ "type": "__apexapp_cash_drawer_response", "success": true }
{ "type": "__apexapp_cash_drawer_response", "success": false, "error": "No active printer selected" }
```

| Field | Type | Meaning |
| --- | --- | --- |
| `printerId` | `string` | Optional. Target printer; defaults to the active printer |
| `pin` | `number` | Optional. Drawer kick pin, `0` (default) or `1` |

The drawer is kicked through the receipt printer, so a printer must be selected.
This fails with `success: false` and a message you can surface to the operator.

### 6.5 Barcode and QR scanning

Two modes, both deliver results as an event:

```js
window.parent.postMessage({ type: '__apexapp_usb_scan_request' }, '*');    // handheld gun
window.parent.postMessage({ type: '__apexapp_camera_scan_request' }, '*'); // webcam overlay

window.addEventListener('message', (event) => {
  if (event.data?.type !== '__apexapp_scan_result') return;
  const { value, source } = event.data; // source: "Camera" | "USB Scanner"
  addItemToCart(value);
});
```

- USB mode arms a keystroke buffer in the host. The value is emitted when the
  scanner sends Enter, or after ~100 ms without a keystroke. Codes of three
  characters or fewer are ignored. The buffer disarms after each scan, so send
  `__apexapp_usb_scan_request` again for continuous scanning.
- Camera mode opens the host overlay and closes itself after a successful decode.
- Supported symbologies: EAN-13, EAN-8, CODE-128, CODE-39, UPC-A, UPC-E, QR.
- The operator's Settings control whether the host beeps and copies the value to
  the clipboard. Do not duplicate that behaviour in your app.

### 6.6 Serial scale

```js
window.parent.postMessage(
  { type: '__apexapp_read_scale', payload: { port: 'COM3', baudRate: 9600 } },
  '*'
);
```

```json
{
  "type": "__apexapp_scale_reading",
  "reading": { "success": true, "raw": "ST,GS,+1.234kg", "weight": 1.234, "unit": "kg", "stable": true }
}
```

| Field | Type | Meaning |
| --- | --- | --- |
| `port` | `string` | Serial port, defaults to `COM1`. Use `/dev/ttyUSB0` on Linux/macOS |
| `baudRate` | `number` | Defaults to `9600` |

Failures come back as a reading object with `success: false` and the error text
in `raw`, not as a rejected request. Allow ~8 s: the host waits on the port.

### 6.7 Customer pole display

```js
window.parent.postMessage(
  { type: '__apexapp_pole_display', payload: { port: 'COM2', line1: 'TOTAL', line2: '12.50' } },
  '*'
);
```

```json
{ "type": "__apexapp_pole_response", "success": true }
```

Two 20-character lines over serial; `port` defaults to `COM2`. Keep each line
short — most VFD displays truncate at 20 columns.

### 6.8 Notifications and deep links

```js
window.parent.postMessage(
  {
    type: '__apexapp_notify',
    payload: {
      title: 'New order',
      body: 'Table 4 — 3 items',
      tenantId: 'joes-cafe',
      id: 'order-1042',
      action: { route: '/orders/1042', section: 'orders', id: 1042 },
    },
  },
  '*'
);
```

```json
{ "type": "__apexapp_notify_response", "success": true }
```

The host shows an in-app toast, then a native OS notification when available. If
the operator clicks the notification, the host focuses the window, switches back
to the app view and posts:

```json
{ "type": "__apexapp_notification_action", "action": { "route": "/orders/1042" } }
```

`action` is echoed verbatim, so put whatever routing data you need in it and
handle it in your router:

```js
on('__apexapp_notification_action', ({ action }) => {
  if (action?.route) router.push(action.route);
});
```

`title` defaults to `ApexApp Alert`. `body`, `tenantId`, `icon` and `id` are
optional: `tenantId` and `action` are stored with the OS notification so a click
can be routed back, `icon` is used where the platform supports a notification
icon, and `id` is reserved for notification identity (the host does not
deduplicate on it yet). The host escapes HTML in `title`/`body`, so plain text
only.

### 6.9 Audio feedback

```js
window.parent.postMessage({ type: '__apexapp_beep', payload: { frequency: 1400, durationMs: 90 } }, '*');
```

Fire-and-forget. Defaults are `frequency: 1200`, `durationMs: 150`. The host
plays a synthesized tone and also asks the OS for a system beep, so this works
even when your iframe is not allowed to create an `AudioContext`. Use it for
scan confirmations, cash-drawer opens and error alerts.

### 6.10 File export

For anything that is not a receipt — CSV, PDF, images, backups:

```js
window.parent.postMessage(
  {
    type: '__apexapp_export_file',
    payload: {
      file_name: 'sales-2026-01-02.csv',
      base64_data: 'YSxiLGMK',   // raw base64, data URI prefix is tolerated
      custom_dir: '/Users/till/Desktop',
      auto_open: false,
    },
  },
  '*'
);
```

```json
{ "type": "__apexapp_export_response", "success": true, "filePath": "/Users/till/Desktop/sales-2026-01-02.csv" }
```

| Field | Type | Meaning |
| --- | --- | --- |
| `file_name` | `string` | Required. Saved file name |
| `base64_data` | `string` | Required. File bytes, base64. `data:*;base64,` prefixes are stripped |
| `custom_dir` | `string` | Optional. Target folder; the OS download folder is used otherwise |
| `auto_open` | `boolean` | Optional. Open the file/folder after writing |

Read files as base64 in the browser:

```js
const buffer = await blob.arrayBuffer();
const base64 = btoa(String.fromCharCode(...new Uint8Array(buffer)));
```

For large files use `FileReader.readAsDataURL` and pass the full data URI.

### 6.11 Supervisor authentication

```js
window.parent.postMessage(
  { type: '__apexapp_authenticate_biometrics', payload: { reason: 'Void order #1042' } },
  '*'
);
```

```json
{ "type": "__apexapp_biometrics_result", "authenticated": true }
{ "type": "__apexapp_biometrics_result", "authenticated": false, "error": "Cancelled" }
```

`reason` is shown to the operator. Use it to gate voids, refunds, discounts and
drawer opens. Always treat a timeout or `authenticated: false` as a denial.

### 6.12 Kiosk and fullscreen

```js
window.parent.postMessage({ type: '__apexapp_set_kiosk', payload: { enabled: true } }, '*');
window.parent.postMessage({ type: '__apexapp_set_fullscreen', payload: { enabled: true } }, '*');
```

```json
{ "type": "__apexapp_kiosk_response", "success": true }
```

Kiosk mode sets the window fullscreen, always-on-top and non-resizable.
`__apexapp_set_fullscreen` only toggles fullscreen and never answers. Provide an
escape hatch in your UI (a long-press or a hidden gesture) before enabling kiosk
on a customer-facing till.

### 6.13 Dashboard

```js
window.parent.postMessage({ type: '__apexapp_open_dashboard', payload: { path: '/admin' } }, '*');
window.parent.postMessage({ type: '__apexapp_open_dashboard', payload: { newWindow: true } }, '*');
```

Fire-and-forget. The host switches to the dashboard view, or opens it in a
separate window when `newWindow` is `true`. `path` overrides the configured
dashboard path for this call; a missing leading slash is added.

### 6.14 Clipboard and wake lock

```js
window.parent.postMessage({ type: '__apexapp_clipboard_write', payload: { text: 'ABC-123' } }, '*');
window.parent.postMessage({ type: '__apexapp_clipboard_read' }, '*');
window.parent.postMessage({ type: '__apexapp_set_wakelock', payload: { enabled: true } }, '*');
```

```json
{ "type": "__apexapp_clipboard_data", "text": "ABC-123" }
```

Wake lock keeps the display on while the operator is at the till — useful for
long order screens, kiosk mode and self-service flows. Release it when idle.

### 6.15 Battery and network telemetry

```js
window.parent.postMessage({ type: '__apexapp_get_battery' }, '*');
window.parent.postMessage({ type: '__apexapp_get_network' }, '*');
```

```json
{ "type": "__apexapp_battery_status", "status": { "has_battery": true, "percentage": 87, "is_charging": true } }
{ "type": "__apexapp_network_status", "network": { "is_online": true, "local_ip": "192.168.1.45", "gateway_ping_ms": 12 } }
```

`gateway_ping_ms` is `null` when the gateway does not answer. These two requests
stay silent when the host cannot read the value — always guard with a timeout.

## 7. ApexKit docs for AI

Your backend is ApexKit. Do **not** infer its schema, auth, RLS or API shape from
this document — ApexKit publishes a vector-search endpoint over its own
documentation, intended for coding agents.

```bash
# Public endpoint (CORS-enabled, no key needed)
curl -s -X POST https://apexkit.pages.dev/api/official-docs \
  -H 'Content-Type: application/json' \
  -d '{"query":"how do I create an RLS policy for a table","limit":3}'
```

```bash
# Same search against a locally running ApexKit
curl -s -X POST http://localhost:5000/api/v1/webhook/apexkit-docs \
  -H 'Content-Type: application/json' \
  -d '{"query":"vector search","limit":3}'
```

Request body: `{ "query": "<non-empty string, ≤ 4000 chars>", "limit": 3 }` —
`limit` is optional, `1..20`.

Response:

```json
{
  "query": "how do I create an RLS policy for a table",
  "limit": 3,
  "mode": "vector",
  "count": 3,
  "results": [
    {
      "id": 12,
      "file_path": "usage/auth.md",
      "title": "Authentication",
      "score": 0.8742,
      "distance": 0.5016,
      "content": "…"
    }
  ]
}
```

Rank by `score` (higher is closer). When `mode` is `"keyword"`, `distance` is
`null`; fall back to keyword ranking. `GET` on the endpoint returns the usage
text. Errors are `400` for a bad `query`/`limit`, `502` when the backend is
unreachable.

Workflow for an agent: search the docs for the feature you need, quote the
relevant `content` in your plan, then implement against it.

## 8. Error handling and timeouts

- A response with `success: false` also carries `error`. Surface it to the
  operator; do not retry hardware calls in a loop.
- Requests can hang (serial ports, spooler, biometric prompt). Use a timeout
  (5 s default, 8 s for scale, 15 s for printing) and show a retry action.
- One in-flight request per response type: the protocol has no request ids.
  Serialise print jobs and drawer kicks instead of firing them concurrently.
- The bridge can disappear mid-session (the operator closes the host window).
  Treat repeated timeouts as "host gone" and fall back to browser behaviour.

## 9. Security notes

- The bridge is unauthenticated: anything running in the hosted frames can ask
  the host to print, open the drawer or export files. Only load first-party code
  in your app, and never render untrusted HTML into the hosted iframe.
- The host does not validate message origins. Do not add a wildcard listener that
  forwards arbitrary messages to privileged endpoints.
- Receipt and export payloads are written to disk. Escape user data before
  putting it into receipt HTML, and validate file names.
- Biometrics are a convenience gate, not an authorization boundary. Re-check
  permissions server-side before applying a void, refund or discount.

## 10. Testing your app without the desktop

The bridge is just `postMessage`, so you can fake it in Vitest/Jest with a small
harness:

```js
// test/apexapp-host.js — fake host for unit tests
export function mountFakeHost({ handlers = {}, capabilities = {} } = {}) {
  const sent = [];
  const parentPost = (message) => {
    sent.push(message);
    const handler = handlers[message.type];
    if (!handler) return;
    const reply = handler(message.payload);
    window.dispatchEvent(new MessageEvent('message', { data: reply }));
  };

  window.parent.postMessage = parentPost; // iframe perspective
  return { sent };
}
```

```js
import { describe, expect, it } from 'vitest';
import { apex } from '../src/apexapp.js';
import { mountFakeHost } from './apexapp-host.js';

it('prints a receipt', async () => {
  const host = mountFakeHost({
    handlers: {
      __apexapp_print_request: () => ({ type: '__apexapp_print_response', success: true, savedPath: '/tmp/r.html' }),
    },
  });

  const result = await apex.print({ html: '<h1>Receipt</h1>' });

  expect(result.savedPath).toBe('/tmp/r.html');
  expect(host.sent[0].type).toBe('__apexapp_print_request');
});
```

Test the degraded path too: with `window.parent === window`, `isApexAppHost` is
`false` and every wrapper must reject or no-op instead of throwing.

## 11. Shipping checklist

- [ ] `window.parent !== window` checked before any hardware call
- [ ] `capabilities` consulted; browser fallback for print and scan
- [ ] every `request()` has a timeout and an operator-visible error state
- [ ] receipts tested at 58 mm and 80 mm widths
- [ ] drawer opens only after a completed sale or a supervisor approval
- [ ] notification `action.route` values match your router
- [ ] kiosk mode has an escape gesture
- [ ] no wildcard `message` listener that acts on unvalidated input
- [ ] app works in a plain browser and in the separate-window mode

## 12. Troubleshooting

| Symptom | Cause | Fix |
| --- | --- | --- |
| Nothing happens on a request | Not in the host, or the type is misspelled | Log `isApexAppHost`; types must start with `__apexapp_` |
| Response never arrives | Waiting for a response type the host does not send | Check the reference table; some requests are fire-and-forget |
| `No active printer selected` | No printer chosen in Settings | Ask the operator to connect a printer, or use the receipt fallback |
| Print returns `success: true` but no paper | Virtual PDF mode is active | Select a hardware printer in Settings |
| `Timed out waiting for …` on scale | Wrong port or baud rate | Try `/dev/ttyUSB0`, `COM3`, and 9600/19200 |
| Scan events never arrive | USB mode not armed | Re-arm with `__apexapp_usb_scan_request` after each scan |
| `request` rejects with "already in flight" | Two calls of the same type at once | Serialise hardware calls |
| Hardware works, nothing visible | Response handled in the wrong window | Listen on your own `window`, not on `window.parent` |
