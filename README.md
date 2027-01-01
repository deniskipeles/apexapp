# ApexApp

[![ApexKit](https://img.shields.io/badge/Powered%20By-ApexKit-orange)](https://github.com/deniskipeles/apex-kit)
[![Tauri](https://img.shields.io/badge/Built%20With-Tauri-blue)](https://tauri.app/)

**ApexApp** is the official desktop management suite for **ApexKit**. It provides a powerful, cross-platform interface to run, manage, and expose your AI-native backend.

<p align="center">
  <img src="app-icon.png" width="128" alt="ApexApp Logo">
</p>

## 🚀 Overview

ApexApp wraps the [ApexKit](https://github.com/deniskipeles/apex-kit) server into a convenient desktop application, adding essential development tools like integrated Cloudflare Tunnels, `.env` management, and real-time log monitoring.

### Key Features

- **One-Click Backend**: Automatically starts the ApexKit sidecar server.
- **Instant Public Access**: Integrated Cloudflare Tunnels (Quick & Managed).
- **QR Code Sharing**: Share your local dev server to mobile devices instantly.
- **Environment Editor**: GUI for managing your `.env` configuration.
- **Live Logs**: Real-time console for monitoring server activity.
- **Dual View**: Seamlessly switch between your App and the ApexKit Dashboard.

## 📚 Documentation

For more detailed information, please refer to the documentation in the `docs/` directory:

- [**Building an app for ApexApp**](docs/app-development.md) - The complete `postMessage` bridge contract for frontend developers and AI agents.
- [**Introduction**](docs/introduction.md) - What is ApexApp and ApexKit?
- [**Features**](docs/features.md) - Detailed breakdown of what ApexApp can do.
- [**Sidecars**](docs/sidecars.md) - How the ApexKit binary is downloaded, pinned and verified.
- [**Testing**](docs/testing.md) - Test suites, how to run them and what they cover.
- [**Development**](docs/development.md) - How to build and contribute to ApexApp.

Feeding an AI agent? Start with [`llms.txt`](llms.txt), or hand it
[docs/app-development.md](docs/app-development.md) directly — it is the
self-contained contract for apps hosted by ApexApp.

## 🧩 Building an App on ApexApp

ApexApp hosts your web frontend in an iframe and lends it access to the POS
hardware on the machine — thermal printers, cash drawers, barcode scanners,
serial scales, pole displays, biometrics and kiosk mode — over a `postMessage`
bridge.

The full contract, a copy-paste client and a shipping checklist live in
[docs/app-development.md](docs/app-development.md). A minimal call looks like
this:

```js
if (window.parent !== window) {
  window.parent.postMessage({ type: '__apexapp_get_device_info' }, '*');
}

window.addEventListener('message', (event) => {
  if (event.data?.type === '__apexapp_device_info') {
    console.log(event.data.info.capabilities); // what this station can do
  }
});
```

Backend questions (schema, auth, RLS, APIs) belong to ApexKit, which exposes a
documentation search API for coding agents:

```bash
curl -s -X POST https://apexkit.pages.dev/api/official-docs \
  -H 'Content-Type: application/json' \
  -d '{"query":"how do I create an RLS policy","limit":3}'
```

## 🛠️ Getting Started

### Prerequisites

You will need the `apexkit` and `cloudflared` binaries for your platform placed in `src-tauri/binaries/`.

`apexkit` is published as a release asset of
[ApexKit](https://github.com/deniskipeles/apex-kit/releases) and can be fetched
with the bundled helper, which verifies the release checksum and applies Tauri's
naming convention automatically:

```bash
./scripts/fetch_apexkit.sh                       # host platform, pinned version
APEXKIT_VERSION=latest ./scripts/fetch_apexkit.sh   # newest release
```

See [docs/sidecars.md](docs/sidecars.md) for all supported targets, variants
(`perf`/`small`) and environment variables.

### Installation

1. Clone the repository:
   ```bash
   git clone https://github.com/deniskipeles/apexapp.git
   cd apexapp
   ```

2. Install dependencies:
   ```bash
   npm install
   ```

3. Run the app:
   ```bash
   npm run tauri dev
   ```

## 🧪 Testing

```bash
npm test              # frontend (Vitest + jsdom)
npm run test:scripts  # sidecar download and build scripts (Bash)
npm run test:rust     # Rust backend (cargo test)
```

CI runs all three suites on every push and pull request. Details and coverage
are documented in [docs/testing.md](docs/testing.md).

## 🤝 Contributing

Contributions are welcome! Please see the [Development Guide](docs/development.md) for more information on how to get started.

## 📄 License

This project is licensed under the MIT License.
