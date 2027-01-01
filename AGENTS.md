# AGENTS.md

Repository notes for automated agents. Human-facing docs live in `docs/`.

## Commands

```bash
npm install                                  # frontend deps
npm run tauri dev                            # run the desktop app
npm test                                     # Vitest + jsdom (src/**/*.test.ts)
npm run test:scripts                         # bash scripts/tests/run_tests.sh
npm run test:rust                            # cargo test --manifest-path src-tauri/Cargo.toml
npx tsc --noEmit                             # type check (strict, noUnusedLocals)
```

`npm run test:rust` needs the Tauri system libraries on Linux
(`libwebkit2gtk-4.1-dev`, `libgtk-3-dev`, `libcups2-dev`, `librsvg2-dev`,
`libayatana-appindicator3-dev`, `pkg-config`). CI installs them in
`.github/workflows/test.yml`.

## Layout

- `src/modules/`: frontend managers, one static class per concern (server,
  tunnels, printer, bridge, console, env, wifi, storage). Most read the DOM and
  `localStorage` at module evaluation time, so tests must build the DOM before
  importing and call `vi.resetModules()` between cases.
- `src-tauri/src/commands/`: thin Tauri command wrappers. Keep them thin.
- `src-tauri/src/envfile.rs`, `sidecar_config.rs`, `models.rs`, `utils.rs`:
  Tauri-free logic with unit tests. New pure logic belongs here, not in a
  command, so it stays testable without an `AppHandle`.
- `scripts/fetch_apexkit.sh`: the single place that downloads the ApexKit
  sidecar. Every `setup_and_build_*.sh` sources it and calls
  `fetch_apexkit <target-triple> [alias ...]`.
- `scripts/fetch_frpc.sh`: the same for the `frpc` tunnel client. It resolves the
  tag from the `releases/latest` redirect because the unauthenticated GitHub API
  is rate limited on CI runners. Do not reintroduce API-based version lookups in
  build scripts.

## Sidecar rules

- ApexKit binaries come from the GitHub releases of
  `deniskipeles/apex-kit`, never from other hosts.
- Downloads must be verified against the release `checksums.txt`.
- Installed files must follow Tauri's `name-<target-triple>[.exe]` convention in
  `src-tauri/binaries/`.
- Bumping the pinned version means updating `APEXKIT_DEFAULT_VERSION` in
  `scripts/fetch_apexkit.sh` and the defaults in the `setup_and_build_*.sh`
  scripts. `docs/sidecars.md` documents the variables and asset matrix.

## Documentation rules

- `docs/app-development.md` is the single source of truth for the app-facing
  `__apexapp_*` bridge protocol. Any new message type must be documented there in
  the message reference table and covered by a test.
- `src/modules/bridge-protocol.test.ts` fails when the documented types and the
  implementation drift apart. Run `npm test` after touching the bridge.
- Do not restate ApexKit backend documentation; query its docs API instead
  (`https://apexkit.pages.dev/api/official-docs`).
- `llms.txt` indexes the docs for AI agents; update it when adding a doc page.

## Testing conventions

- Mock only the Tauri IPC boundary (`@tauri-apps/api/core`,
  `@tauri-apps/api/event`). Exercise real module code otherwise.
- Iframe-to-app messages are tested by dispatching a real `MessageEvent` on
  `window` with a recording object as `event.source`; jsdom does not deliver
  messages posted back to `event.source`.
- Shell tests run `scripts/tests/*_test.sh`; they put a stub `curl` on `PATH` so
  they stay offline. `run_tests.sh` picks up new files automatically.

## CI rules

- Node comes from `.nvmrc` (24) in both workflows; the dependency tree needs it.
- `Tests` runs `cargo test`, which triggers `tauri-build`, which fails when any
  `bundle.externalBin` entry is missing. The job stubs every declared binary
  from `tauri.conf.json` instead of downloading them.
- The Linux ARM64 bundle is built on `ubuntu-24.04-arm`. Cross-compiling forces
  apt to mix arm64 dev packages with a newer amd64 host and downgrade the
  runner's own libraries.
