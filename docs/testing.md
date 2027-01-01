# Testing

ApexApp has three test suites: the TypeScript frontend, the Rust backend and the
shell scripts that prepare the build. All of them run in CI on every push and
pull request (`.github/workflows/test.yml`).

| Suite | Command | Tool | Tests |
| --- | --- | --- | --- |
| Frontend | `npm test` | Vitest + jsdom | `src/**/*.test.ts` |
| Rust backend | `npm run test:rust` | `cargo test` | `#[cfg(test)]` modules in `src-tauri/src` |
| Shell scripts | `npm run test:scripts` | Bash | `scripts/tests/*_test.sh` |

`npm run test:all` runs the frontend and shell suites (the Rust suite needs the
Tauri system dependencies, see below).

## Frontend tests

```bash
npm install
npm test          # single run
npm run test:watch
```

Vitest is configured in `vitest.config.ts` and runs in a jsdom environment, so
the real DOM code paths are exercised instead of stubs.

| File | Covers |
| --- | --- |
| `src/modules/storage.test.ts` | Settings defaults, merging stored values, corrupt JSON fallback, persistence failures |
| `src/modules/server.test.ts` | Base URL resolution, dashboard path normalisation, server polling, running/stopped view state, dashboard iframe vs. separate window, branding |
| `src/modules/console.test.ts` | Log line rendering, colour classification, 250 line cap, clear button |
| `src/modules/bridge.test.ts` | Iframe message protocol: notifications, beeps, printers, cash drawer, printing, exports, biometrics, kiosk, scale, pole display, device info, notification deep links |
| `src/modules/env.test.ts` | `.env` loading, adding/removing variables, saving, upsert, backend failures |
| `src/modules/printer.test.ts` | Receipt file naming rules, HTML/PDF fallback, hardware printing paths, copy counts |
| `src/modules/bridge-protocol.test.ts` | Keeps `docs/app-development.md` and the implementation in sync: every `__apexapp_*` type is documented, no documented type is stale, and each request has a response type or is marked fire-and-forget |

Notes:

* Only the Tauri IPC boundary (`@tauri-apps/api/core`, `@tauri-apps/api/event`)
  is mocked. Everything else is the production module under test.
* Modules are re-imported per test with `vi.resetModules()` because several
  managers read the DOM and `localStorage` while the module is evaluated.
* Messages from a tenant iframe are delivered as real `MessageEvent`s on
  `window`, with a recording object as `event.source`, so the reply path is
  covered too.
* `bridge-protocol.test.ts` runs in the node environment (`@vitest-environment
  node`) because it reads the repository files. When you add a message type,
  document it in the reference table of
  [app-development.md](app-development.md) or this suite fails.

## Rust tests

```bash
npm run test:rust
# or
cargo test --manifest-path src-tauri/Cargo.toml
```

On Linux the Tauri crate needs its system libraries first:

```bash
sudo apt-get install -y libgtk-3-dev libayatana-appindicator3-dev librsvg2-dev \
  libcups2-dev libssl-dev pkg-config libwebkit2gtk-4.1-dev
```

| Module | Covers |
| --- | --- |
| `src-tauri/src/utils.rs` | Base64 decoding for print/export payloads, including data URIs and invalid input |
| `src-tauri/src/models.rs` | Serde field names and optional fields for the frontend contract |
| `src-tauri/src/envfile.rs` | `.env` parsing and serialisation rules |
| `src-tauri/src/sidecar_config.rs` | `cloudflared` arguments, generated `frpc.toml`, public tunnel URLs, tunnel log classification |

`envfile`, `sidecar_config`, `models` and `utils` deliberately depend only on the
standard library and serde. Keeping the logic free of Tauri types is what makes
it testable without an application handle — please preserve that split when
adding sidecar or tunnel behaviour.

## Shell script tests

```bash
npm run test:scripts
# or
bash scripts/tests/run_tests.sh
```

`scripts/tests/fetch_apexkit_test.sh` covers the ApexKit sidecar downloader. It
puts a stub `curl` on `PATH` that serves archives, `checksums.txt` and the
release JSON from a temp directory and records every requested URL, so the tests
are offline and deterministic.

Covered behaviour:

* asset and target-triple mapping, including the `aarch64-unknown-linux-gnu` →
  `musl` and `x86_64-pc-windows-gnu` → `msvc` fallbacks
* variant validation (`perf`, `small`, invalid)
* installed file names, `.exe` suffix and alias copies
* sha256 verification, mismatches, missing and skipped checksums
* `APEXKIT_VERSION=latest` resolution through the GitHub API
* `APEXKIT_REUSE` skipping the download
* missing assets and unsupported targets failing with a clear message

`scripts/tests/fetch_frpc_test.sh` covers the `frpc` downloader the same way:
target-triple to frp-asset mapping, `v` prefix handling, resolving `latest` from
the `releases/latest` redirect (and the pinned fallback when that fails),
archive extraction, alias copies, reuse without network access, broken archives
and unsupported targets.

Add new script tests as `scripts/tests/<name>_test.sh`; `run_tests.sh` picks
them up automatically. Use the `ok`/`bad`/`assert_*` helpers so output stays
readable.

## Verifying a real download

The shell tests never touch the network. To confirm the pinned version really
exists upstream:

```bash
APEXKIT_BINARIES_DIR=/tmp/apexkit-check ./scripts/fetch_apexkit.sh
```

The log line shows the tag, asset name and verified digest.

## Continuous integration

`.github/workflows/test.yml` runs three jobs:

* **frontend** – `npm ci`, `npx tsc --noEmit`, `npm test`
* **scripts** – `bash scripts/tests/run_tests.sh`
* **rust** – installs the Tauri system libraries, then
  `cargo test --manifest-path src-tauri/Cargo.toml`

The release builds in `.github/workflows/build.yml` run separately and are not
required for a test-only change.
