# ApexApp & ApexClient: Complete Technical Documentation

ApexApp is a cross-platform desktop application host and hardware runtime bridge built on [Tauri v2](https://tauri.app/). It acts as an execution shell for [ApexKit](https://github.com/deniskipeles/apex-kit) and web applications, exposing operating system and point-of-sale (POS) hardware capabilities to sandboxed iframes.

ApexClient is its mobile companion for Android and iOS, providing a native mobile shell with adaptive theming, optical camera scanning, Wi-Fi/tunnel routing, and hardware haptics.

---

## 1. System Architecture

```
┌─────────────────────────────────────────────────────────────────────────────────┐
│                           HOST APPLICATION ECOSYSTEM                            │
├────────────────────────────────────────┬────────────────────────────────────────┤
│          DESKTOP SHELL (apexapp)       │       MOBILE CLIENT (apexclient)       │
│  - Tauri v2 (Rust + Vite / TypeScript) │  - Tauri v2 Mobile (Android / iOS)     │
│  - Sidecar Supervisor (ApexKit, FRP)   │  - Workspace Manager (Multi-Host)      │
│  - Hardware Bridges (Printers, Scales) │  - Native Bottom Sheets & Viewfinder   │
│  - Multi-Format File Exporter          │  - Dynamic System Theme (Light / Dark) │
│  - Local LAN & Cloudflare Tunnels      │  - Tactile Haptics & Camera Engine     │
└───────────────────────────────────┬────┴────────────────────────────────────────┘
                                    │ window.postMessage (HTML5 Bridge)
                                    ▼
┌─────────────────────────────────────────────────────────────────────────────────┐
│                      SANDBOXED WEB APPLICATION (IFRAME)                         │
│  Running at http://localhost:5000, 192.168.x.x, or public tunnel (WSS / CF)     │
│  (React, Vue, Svelte, Angular, Solid, or Plain Vanilla JavaScript)              │
└─────────────────────────────────────────────────────────────────────────────────┘
```

Because iframes operate within an isolated security sandbox across loopback origins, regular browser APIs block access to serial ports, hardware printers, cash drawer solenoids, cross-origin clipboards, and local filesystems. ApexApp and ApexClient bridge this boundary using a bidirectional `window.postMessage` RPC contract.

---

## 2. Core Functional Modules

### A. Point-of-Sale (POS) & Retail Hardware
* **Hardware Thermal Printing:** Dispatches raw ESC/POS binary or formatted HTML directly to system spoolers (supports 58mm and 80mm paper widths).
* **Cash Drawer Solenoid Kick:** Fires standard ESC/POS pulses (`ESC p m t1 t2`) to RJ11/RJ12 ports on pin 2 (`0x00`) or pin 5 (`0x01`).
* **Digital RS-232 / USB Weighing Scales:** Reads ASCII weight strings from COM serial ports with stability status parsing.
* **Customer-Facing Pole Displays:** Sends text to 2-line VFD customer displays with screen clearing (`0x0C`) and cursor positioning.

### B. Barcode & Optical Vision Engine
* **Optical Camera Scanner:** Accesses webcams or mobile cameras with barcode detection (QR, EAN-13, EAN-8, Code-128, Code-39, UPC-A, UPC-E).
* **Handheld USB HID Barcode Wedge:** Captures rapid keyboard-buffer wedges from physical laser scanners without requiring focus on a specific input field.

### C. Filesystem & Multi-Format Exporter
* **Universal File Export:** Accepts Base64 data and writes files in formats such as `.pdf`, `.xlsx`, `.csv`, `.docx`, `.png`, `.jpg`, `.txt`, and `.json`.
* **Native Auto-Open:** Automatically launches exported files in the default OS handler (e.g., Microsoft Excel, Adobe Acrobat) without showing a browser download bar.
* **Directory Picker:** Uses native dialogs (`System.Windows.Forms` on Windows, `osascript` on macOS, `zenity`/`kdialog` on Linux).

### D. Device Ergonomics & OS Controls
* **Screen WakeLock:** Prevents system sleep or display dimming during active shifts.
* **Kiosk & Fullscreen Mode:** Pins windows to the top, removes borders, and disables window resizing.
* **Hardware Speaker Tone:** Generates frequency-based audio alerts through system hardware, avoiding browser audio gesture restrictions.
* **Mobile Haptics:** Provides vibration profiles (`light`, `medium`, `heavy`, `success`, `error`).
* **Biometric & Supervisor Authentication:** Triggers system prompts (Windows Hello, macOS Touch ID/admin dialogs, Linux polkit/zenity) for manager approvals and overrides.

### E. Telemetry & Networking
* **Battery & Power Telemetry:** Monitors battery percentage, AC adapter status, and charging states.
* **Network & Gateway Ping Diagnostics:** Checks internet connectivity and round-trip TCP gateway latency.
* **Local LAN / Wi-Fi Sharing:** Extracts network IPs, sets up `HOST=0.0.0.0`, and generates QR codes for instant mobile device connections.
* **Tunnels:** Supports Cloudflare Quick/Managed Tunnels and WebSocket-multiplexed FRP connections.

---

## 3. Client Integration Library

A dependency-free client for the bridge is published in
[app-development.md](app-development.md#4-quick-start-a-small-client). Copy that
`apexapp.js` module into your frontend and use `request`, `emit`, `on` and the
`apex` helpers; it handles host detection, response correlation and timeouts.

## 4. Bridge Message Protocol Reference

The complete and current contract — every request with its payload and response,
the fire-and-forget types, the events the host pushes and the failure shapes — is
documented in [app-development.md](app-development.md#5-message-reference).

That guide is the single source of truth for the desktop shell.
`src/modules/bridge-protocol.test.ts` fails when the documented types and the
implementation drift apart, so trust the guide over any older snippet.

Mobile note (ApexClient): the mobile shell implements the desktop contract plus
mobile-only extensions such as haptics. Anything not listed in the desktop
reference must be treated as optional and capability-gated.

---

## 5. Desktop Rust Architecture (`apexapp`)

The Rust backend is modularized to separate system utilities, hardware commands, and sidecar management:

```
apexapp/src-tauri/src/
├── lib.rs              # App builder, state injection, plugin registration
├── main.rs             # Process entrypoint & Windows 7 Fixed WebView2 loader
├── state.rs            # Mutex-wrapped CommandChild sidecar process handles
├── models.rs           # Serde structs (Telemetry, Printers, Export payloads)
├── utils.rs            # Fast Base64 decoder, directory paths, file helpers
└── commands/
    ├── mod.rs          # Command re-exports
    ├── system.rs       # Kiosk control, Biometrics, Battery, Network, Dynamic Icon
    ├── peripherals.rs  # Serial Scale reader, Customer Pole VFD, Hardware Beeper
    ├── printer.rs      # Hardware print jobs, ESC/POS Cash Drawer kick pulses
    ├── fs_export.rs    # Silent Multi-format file exporter & Directory selection
    ├── sidecar.rs      # ApexKit server, Cloudflared, & FRP WSS tunnels
    └── env.rs          # .env file variable parser and serializer
```

### Customizing the App Icon Without Recompiling

1. **At Runtime (Window Titlebar & Taskbar/Dock):**
   ApexApp includes a `set_dynamic_icon` command. You can update the live window icon at runtime by placing an image file next to the binary or downloading a tenant logo, then calling:
   ```rust
   tauri::image::Image::from_bytes(&bytes);
   window.set_icon(image);
   ```

2. **At the Executable Level (Desktop File Explorer):**
   * **Windows (`.exe`):** Update the embedded icon resource using `rcedit`:
     ```bash
     rcedit.exe "apexapp.exe" --set-icon "branding.ico"
     ```
   * **macOS (`.app`):** Replace the icon file in the app bundle and update Finder's cache:
     ```bash
     cp branding.icns "apexapp.app/Contents/Resources/icon.icns"
     touch "apexapp.app"
     ```
   * **Linux (`.desktop`):** Change the `Icon=` path in `/usr/share/applications/apexapp.desktop` or `~/.local/share/applications/`.

---

## 6. Mobile Client Architecture (`apexclient`)

ApexClient uses a mobile-first interface optimized for touch interactions, safe-area hardware notches, and adaptive light/dark theming:

```
apexclient/
├── src/
│   ├── main.ts         # Navigation hub, haptics, theme sync, workspace management
│   ├── bridge.ts       # Iframe postMessage bridge
│   ├── scanner.ts      # Optical camera reader (ZXing)
│   ├── storage.ts      # Saved workspaces (LocalStorage persistence)
│   ├── styles.css      # System theme CSS tokens, bottom sheets, safe area insets
│   └── views/viewer.ts # Auto-routing (Wi-Fi ping check with Tunnel fallback)
```

### Key Mobile UI Behaviors
1. **Adaptive System Theming:** Uses `prefers-color-scheme: dark` and `prefers-color-scheme: light` tokens without hardcoded colors. Status bar meta tags synchronize dynamically on theme changes.
2. **Safe-Area Insets:** Layouts use `env(safe-area-inset-top)` and `env(safe-area-inset-bottom)` to accommodate camera cutouts, dynamic islands, and home indicator gestures.
3. **Workspace Resolution:** Automatically pings local Wi-Fi addresses (`http://192.168.x.x:5000/app-name`) with a 1500ms timeout. If available, it connects over the local network with zero latency; otherwise, it falls back to the public tunnel.

---

## 7. Managed Tunnel Server (`apexapp/server`)

ApexApp includes a built-in reverse proxy server written in Go, powered by FRP (Fast Reverse Proxy). It multiplexes administrative traffic, WebSocket connections, and forwarded HTTP requests over a single port (`443` or PaaS-assigned `$PORT`).

### Deployment Modes

#### Option A: VPS Agency Mode (Wildcard Subdomains & Auto-TLS)
Binds to ports `80` and `443` to issue Let's Encrypt SSL certificates automatically for `*.yourdomain.com`:

```bash
docker run -d \
  --name apex-tunnel \
  --network host \
  --restart always \
  -v $(pwd)/certs:/app/certs \
  -v $(pwd)/tunnels.db:/app/tunnels.db \
  -e ADMIN_KEY="your_admin_secret_key" \
  apex-tunnel-server \
  ./apex-tunnel-server -domain yourdomain.com
```

#### Option B: PaaS Mode (Render / Koyeb / Railway)
Used for single-domain deployments behind cloud load balancers. SSL terminates at the platform edge:

* Set environment variables in the dashboard:
  * `PAAS_MODE` = `true`
  * `ADMIN_KEY` = `your_admin_secret_key`

### Generating Tunnel Tokens via API

To grant a user access to a subdomain or domain, send a request to the admin API:

```bash
curl -X POST https://yourdomain.com:9000/api/tokens \
     -H "Authorization: Bearer your_admin_secret_key" \
     -H "Content-Type: application/json" \
     -d '{"domain": "store-register-1"}'
```

**Response:**
```json
{
  "token": "e4a2b6c8d0f1e3a5c7b9d2f4",
  "domain": "store-register-1"
}
```

The user enters these credentials under **Settings -> Managed Public Tunnel** in the desktop application.

---

## 8. Build & Cross-Compilation Pipelines

The repository provides automated shell scripts to cross-compile ApexApp and ApexClient across supported platforms:

### 1. Modern Windows (Windows 10 / 11)
```bash
bash setup_and_build_win10_11.sh
```
* Compiles for `x86_64-pc-windows-msvc` using `cargo-xwin` and the Windows SDK.
* Generates an NSIS offline installer in `src-tauri/target/x86_64-pc-windows-msvc/release/bundle/nsis/`.

### 2. Legacy Windows (Windows 7 / 8 / 8.1 Offline Mode)
```bash
npm run build:win7
# Or: bash setup_and_build_win7.sh
```
* Downloads the fixed WebView2 runtime (`v109.0.1518.78`, the final release supporting Windows 7).
* Extracts cabinet archives and bundles the standalone runtime directly into the installer.

### 3. Linux (x86_64 & aarch64 ARM64)
```bash
# Standard 64-bit Intel/AMD:
bash setup_and_build_apexapp-x86_64-unknown-linux-musl.sh

# 64-bit ARM (Raspberry Pi, AWS Graviton):
bash setup_and_build_apexapp-aarch64-unknown-linux-musl.sh
```
* Builds `.deb` and `.rpm` distribution packages using static MUSL sidecar binaries.
* CI builds the ARM64 packages natively on an `ubuntu-24.04-arm` runner; the
  script falls back to cross-compiling on an amd64 host when needed.

### 4. macOS (Intel & Apple Silicon)
```bash
# Intel (x86_64):
bash setup_and_build_apexapp-x86_64-apple-darwin.sh

# Apple Silicon (M1/M2/M3/M4):
bash setup_and_build_apexapp-aarch64-apple-darwin.sh
```
* Removes quarantine flags and outputs signed `.dmg` bundles.

### 5. Mobile (Android APKs)
Run inside the `apexclient/` directory:
```bash
bash build_android.sh
```
* Configures the Android NDK and creates a release keystore.
* Builds split architecture APKs (`arm64-v8a`, `armeabi-v7a`, `x86_64`) and an aligned universal APK in `apexclient/dist-apk/`.