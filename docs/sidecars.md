# Sidecars

ApexApp ships three external binaries next to the desktop app. Tauri calls them
*sidecars*: they are bundled into the installer and started as child processes at
runtime.

| Sidecar | Purpose | Source |
| --- | --- | --- |
| `apexkit` | The ApexKit backend server | [deniskipeles/apex-kit releases](https://github.com/deniskipeles/apex-kit/releases) |
| `cloudflared` | Cloudflare quick and managed tunnels | [cloudflare/cloudflared releases](https://github.com/cloudflare/cloudflared/releases) |
| `frpc` | ApexKit managed FRP tunnels (WSS) | [fatedier/frp releases](https://github.com/fatedier/frp/releases) |

This page documents how the ApexKit sidecar is downloaded, pinned and verified.

## Where the ApexKit binary comes from

The binary is taken from the GitHub release assets of
[`deniskipeles/apex-kit`](https://github.com/deniskipeles/apex-kit). Each release
publishes one archive per target triple and build variant, plus a
`checksums.txt` file:

```
https://github.com/deniskipeles/apex-kit/releases/download/<tag>/apexkit-<target>-<variant>.<ext>
```

| Target triple | Archive | Notes |
| --- | --- | --- |
| `aarch64-apple-darwin` | `apexkit-aarch64-apple-darwin-<variant>.tar.gz` | Apple Silicon |
| `x86_64-apple-darwin` | `apexkit-x86_64-apple-darwin-<variant>.tar.gz` | Intel Mac |
| `x86_64-pc-windows-msvc` | `apexkit-x86_64-pc-windows-msvc-<variant>.zip` | Windows 10/11 and Windows 7 |
| `x86_64-unknown-linux-gnu` | `apexkit-x86_64-unknown-linux-gnu-<variant>.tar.gz` | Linux x86_64 |
| `x86_64-unknown-linux-musl` | `apexkit-x86_64-unknown-linux-musl-<variant>.tar.gz` | Static Linux x86_64 |
| `aarch64-unknown-linux-musl` | `apexkit-aarch64-unknown-linux-musl-<variant>.tar.gz` | Linux ARM64 |

`<variant>` is `perf` (default) or `small`.

Two build triples have no matching asset and are mapped automatically:

* `aarch64-unknown-linux-gnu` uses the static `aarch64-unknown-linux-musl` build.
* `x86_64-pc-windows-gnu` uses the `x86_64-pc-windows-msvc` build.

Every archive contains a single binary (`apexkit` or `apexkit.exe`).

## Using the fetch script

`scripts/fetch_apexkit.sh` implements the download, checksum verification,
extraction and installation. The build scripts source it and call
`fetch_apexkit <target-triple> [alias ...]`.

```bash
# Host machine, default version and variant
./scripts/fetch_apexkit.sh

# Specific target, plus an extra alias file for the static Linux name
./scripts/fetch_apexkit.sh x86_64-unknown-linux-gnu apexkit-x86_64-unknown-linux-musl

# Newest published release instead of the pinned one
APEXKIT_VERSION=latest ./scripts/fetch_apexkit.sh aarch64-apple-darwin

# Smaller build
APEXKIT_VARIANT=small ./scripts/fetch_apexkit.sh x86_64-pc-windows-msvc
```

Installed files follow Tauri's naming convention, so
`src-tauri/tauri.conf.json` (`bundle.externalBin`) picks them up without any
further configuration:

```
src-tauri/binaries/apexkit-x86_64-unknown-linux-gnu
src-tauri/binaries/apexkit-x86_64-unknown-linux-gnu.exe   # Windows targets
```

The script prints the installed path on stdout; all progress and warnings go to
stderr.

### Environment variables

| Variable | Default | Meaning |
| --- | --- | --- |
| `APEXKIT_VERSION` | `v0.1.0-beta.5` | Release tag to download, or `latest` |
| `APEXKIT_VARIANT` | `perf` | `perf` or `small` |
| `APEXKIT_REPO` | `deniskipeles/apex-kit` | Repository hosting the releases |
| `APEXKIT_BINARIES_DIR` | `src-tauri/binaries` | Destination directory |
| `APEXKIT_FORCE` | unset | `1` re-downloads even when the binary exists |
| `APEXKIT_REUSE` | unset | `1` keeps an existing binary and skips the download |
| `APEXKIT_SKIP_CHECKSUM` | unset | `1` skips sha256 verification |
| `APEXKIT_CHECKSUM_REQUIRED` | unset | `1` fails when `checksums.txt` is unavailable |
| `GITHUB_TOKEN` | unset | Used when resolving `APEXKIT_VERSION=latest` |

`APEXKIT_REUSE` only makes sense for repeated local builds. CI always downloads
fresh binaries so a stale sidecar can never be bundled by accident.

### Checksums

`checksums.txt` is published next to every release asset. The script downloads
it, looks up the digest of the archive it just fetched and aborts on a mismatch:

```
🔐 Checksum verified: 17e6bdb7b1beacf1e80fa343d6a351a95b496408a5f5e3379d79b752fc625b48
```

If the file is missing, the download continues with a warning unless
`APEXKIT_CHECKSUM_REQUIRED=1` is set.

## Which script uses what

| Build script | Target triple | Alias written | ApexKit asset used |
| --- | --- | --- | --- |
| `setup_and_build_apexapp-aarch64-apple-darwin.sh` | `aarch64-apple-darwin` | – | `apexkit-aarch64-apple-darwin-<variant>.tar.gz` |
| `setup_and_build_apexapp-x86_64-apple-darwin.sh` | `x86_64-apple-darwin` | – | `apexkit-x86_64-apple-darwin-<variant>.tar.gz` |
| `setup_and_build_win10_11.sh` | `x86_64-pc-windows-msvc` | – | `apexkit-x86_64-pc-windows-msvc-<variant>.zip` |
| `setup_and_build_win7.sh` | `x86_64-pc-windows-msvc` | – | `apexkit-x86_64-pc-windows-msvc-<variant>.zip` |
| `setup_and_build_apexapp-x86_64-unknown-linux-musl.sh` | `x86_64-unknown-linux-gnu` | `apexkit-x86_64-unknown-linux-musl` | `apexkit-x86_64-unknown-linux-gnu-<variant>.tar.gz` |
| `setup_and_build_apexapp-aarch64-unknown-linux-musl.sh` | `aarch64-unknown-linux-gnu` | `apexkit-aarch64-unknown-linux-musl` | `apexkit-aarch64-unknown-linux-musl-<variant>.tar.gz` |

The Linux builds keep the static musl copy next to the gnu-named binary so the
`.deb`/`.rpm` packages work on older distributions without glibc.

## The other two sidecars

`cloudflared` and `frpc` are downloaded by the build scripts too. `frpc` goes
through `scripts/fetch_frpc.sh`, which exists because the previous inline
`curl https://api.github.com/repos/fatedier/frp/releases/latest` call hit the
unauthenticated GitHub API rate limit on CI runners, produced an empty version
and then tried to unzip a nine-byte `Not Found` page.

```bash
./scripts/fetch_frpc.sh                              # host triple
./scripts/fetch_frpc.sh x86_64-pc-windows-msvc
./scripts/fetch_frpc.sh aarch64-unknown-linux-gnu frpc-aarch64-unknown-linux-musl
FRP_VERSION=0.62.1 ./scripts/fetch_frpc.sh           # pin instead of latest
```

| Variable | Default | Meaning |
| --- | --- | --- |
| `FRP_VERSION` | `latest` | Tag without the leading `v`, or `latest` |
| `FRP_REPO` | `fatedier/frp` | Releases repository |
| `FRP_BINARIES_DIR` | `src-tauri/binaries` | Destination directory |
| `FRP_REUSE` | `0` | Keep an existing binary and skip the network |
| `FRP_FORCE` | `0` | Re-download even when the binary exists |

The tag is resolved from the `releases/latest` redirect, which is not rate
limited; if that fails the script falls back to `FRP_DEFAULT_VERSION`
(`0.62.1`) and says so. Asset mapping: `x86_64-pc-windows-*` → `windows_amd64`,
`x86_64-unknown-linux-*` → `linux_amd64`, `aarch64-unknown-linux-*` →
`linux_arm64`, `*-apple-darwin` → `darwin_amd64` / `darwin_arm64`. Installed as
`frpc-<target-triple>[.exe]`, with aliases for the Linux musl builds.

`cloudflared` is still fetched inline from
`github.com/cloudflare/cloudflared/releases/latest/download/...`, which is a
plain asset redirect and needs no version resolution.

## Manual installation

If you prefer not to run the script, download the archive for your target and
place the binary in `src-tauri/binaries/` using the Tauri name:

```bash
TAG=v0.1.0-beta.5
TARGET=aarch64-apple-darwin
curl -L -o apexkit.tar.gz \
  "https://github.com/deniskipeles/apex-kit/releases/download/$TAG/apexkit-$TARGET-perf.tar.gz"
tar -xzf apexkit.tar.gz -C /tmp
install -m 755 /tmp/apexkit "src-tauri/binaries/apexkit-$TARGET"
```

Then run `npm run tauri dev` as usual.

## Bumping the pinned ApexKit version

1. Pick the new tag from the [releases page](https://github.com/deniskipeles/apex-kit/releases).
2. Update `APEXKIT_DEFAULT_VERSION` in `scripts/fetch_apexkit.sh`.
3. Update the `APEXKIT_VERSION` default in each `setup_and_build_*.sh` script.
4. Run `bash scripts/tests/run_tests.sh` and `npm run tauri dev`.

The CI build accepts an override without a commit: run the
**Build Cross-Platform Bundles** workflow from the Actions tab and fill in
`apexkit_version` (tag or `latest`) and `apexkit_variant`.

## Troubleshooting

| Symptom | Cause | Fix |
| --- | --- | --- |
| `No ApexKit release asset is published for target ...` | Target triple not published | Use one of the supported triples above |
| `Checksum mismatch for apexkit-...` | Corrupted or partially cached download | Re-run with `APEXKIT_FORCE=1` |
| `Failed to download ...` | Missing tag, missing asset, or GitHub outage | Check the tag on the releases page, or retry later |
| `Could not resolve the latest ApexKit release` | GitHub API rate limit | Set `GITHUB_TOKEN`, or pin `APEXKIT_VERSION` |
| App starts but the server never answers | Sidecar missing or not executable | Check `src-tauri/binaries/`, then `ls -l` and `chmod +x` |
| macOS blocks the binary | Quarantine flag | The build scripts run `xattr -cr src-tauri/binaries` |

Console output from the sidecar is streamed to the app's Console tab, which is
the fastest way to see why ApexKit refused to start.
