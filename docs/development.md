# Development and Contribution

ApexApp is built using the **Tauri** framework, combining a **Rust** backend with a **Vite/TypeScript** frontend.

## Prerequisites

- [Rust](https://www.rust-lang.org/tools/install) (latest stable)
- [Node.js](https://nodejs.org/) v24 — the version in [`.nvmrc`](../.nvmrc); `@zxing/library` requires Node 24+
- [npm](https://www.npmjs.com/)
- [Tauri Dependencies](https://tauri.app/start/prerequisites/) (platform specific)

## Project Structure

- `src/`: Frontend source code (TypeScript, HTML, CSS).
- `src-tauri/`: Rust backend code and Tauri configuration.
- `src-tauri/binaries/`: Where the sidecar binaries are expected to live.
- `scripts/`: Helper scripts for fetching sidecars, plus their tests.
- `docs/`: Documentation (see [app development](app-development.md), [sidecars](sidecars.md) and [testing](testing.md)).

## Setting Up Sidecars

ApexApp relies on three external binaries placed in `src-tauri/binaries/`:

1. `apexkit` – the ApexKit backend, downloaded from the
   [apex-kit releases](https://github.com/deniskipeles/apex-kit/releases)
2. `cloudflared` – Cloudflare tunnels
3. `frpc` – ApexKit managed tunnels

The build scripts fetch all three. For local development you only need the
ApexKit binary; the helper script handles the naming Tauri expects
(`apexkit-<target-triple>`, plus `.exe` on Windows):

```bash
# Host machine, pinned version and perf variant
./scripts/fetch_apexkit.sh

# Pin a different release, or track the newest one
APEXKIT_VERSION=v0.1.0-beta.5 ./scripts/fetch_apexkit.sh
APEXKIT_VERSION=latest ./scripts/fetch_apexkit.sh
```

The download is verified against the release's `checksums.txt` before it is
installed. See [docs/sidecars.md](sidecars.md) for the full list of supported
targets, environment variables and troubleshooting steps.

## Development Commands

```bash
# Install dependencies
npm install

# Run in development mode
npm run tauri dev

# Frontend unit tests
npm test

# Rust unit tests
npm run test:rust

# Shell script tests
npm run test:scripts
```

See [docs/testing.md](testing.md) for what each suite covers and how to add
tests.

## Building for Production

```bash
# Build the application for modern Windows (10+)
npm run tauri build

# Build the application for Windows 7 (Offline WebView2)
npm run build:win7
```

The cross-platform build scripts (`setup_and_build_*.sh`) install the Rust
targets, download the sidecars and produce installers. All of them accept
`APEXKIT_VERSION` and `APEXKIT_VARIANT` as environment variables.

The resulting installers will be located in `src-tauri/target/release/bundle/` (standard) or `src-tauri/target/x86_64-pc-windows-msvc/release/bundle/nsis/` (Windows 7).

## Code Layout

| Path | Responsibility |
| --- | --- |
| `src-tauri/src/commands/` | Tauri commands exposed to the frontend |
| `src-tauri/src/sidecar_config.rs` | Pure helpers for cloudflared/FRP arguments, config and log parsing |
| `src-tauri/src/envfile.rs` | `.env` parsing and serialisation |
| `src/modules/bridge.ts` | `postMessage` bridge contract with hosted apps — see [app-development.md](app-development.md) |
| `src/modules/` | Frontend managers (server, tunnels, printer, scanner, …) |

Tauri-free logic lives in `envfile`, `sidecar_config`, `models` and `utils` so it
can be unit tested without an application handle. Put new pure logic there
rather than inside a command.

## Contributing

1. Fork the repository.
2. Create a feature branch.
3. Ensure your code follows the existing style (Tauri + Vanilla TS).
4. Run `npm test`, `npm run test:scripts` and `npm run test:rust`.
5. Submit a Pull Request with a clear description of your changes.
