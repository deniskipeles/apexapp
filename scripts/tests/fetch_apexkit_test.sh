#!/usr/bin/env bash
# Tests for scripts/fetch_apexkit.sh.
#
# A stub `curl` serves fixtures from a temp directory, so these tests never
# touch the network and can assert exactly which release URLs are requested.

set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
SCRIPT="${ROOT}/scripts/fetch_apexkit.sh"

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

mkdir -p "$WORK/bin" "$WORK/fixtures"
STUB_LOG="$WORK/requests.log"
STUB_FIXTURES="$WORK/fixtures"
export STUB_LOG STUB_FIXTURES

cat > "$WORK/bin/curl" <<'STUB'
#!/usr/bin/env bash
# Minimal curl stub: resolves the requested URL to a fixture file.
url=""
out=""
while [ $# -gt 0 ]; do
    case "$1" in
        -o) out="$2"; shift 2 ;;
        -H) shift 2 ;;
        -*) shift ;;
        *) url="$1"; shift ;;
    esac
done
printf '%s\n' "$url" >> "$STUB_LOG"
case "$url" in
    */releases/latest) src="${STUB_FIXTURES}/release.json" ;;
    */checksums.txt) src="${STUB_FIXTURES}/checksums.txt" ;;
    *) src="${STUB_FIXTURES}/$(basename "$url")" ;;
esac
[ -f "$src" ] || exit 22
if [ -n "$out" ]; then cp "$src" "$out"; else cat "$src"; fi
STUB
chmod +x "$WORK/bin/curl"
export PATH="$WORK/bin:$PATH"

# shellcheck source=../fetch_apexkit.sh
source "$SCRIPT"

PASS=0
FAIL=0

ok() {
    PASS=$((PASS + 1))
    printf 'ok   - %s\n' "$1"
}

bad() {
    FAIL=$((FAIL + 1))
    printf 'FAIL - %s\n' "$1"
    [ -n "${2:-}" ] && printf '       %s\n' "$2"
}

assert_eq() { # description expected actual
    if [ "$2" = "$3" ]; then ok "$1"; else bad "$1" "expected [$2], got [$3]"; fi
}

assert_contains() { # description needle haystack
    case "$3" in
        *"$2"*) ok "$1" ;;
        *) bad "$1" "expected to find [$2] in [$3]" ;;
    esac
}

assert_file() { # description path
    if [ -f "$2" ]; then ok "$1"; else bad "$1" "missing file $2"; fi
}

assert_no_file() { # description path
    if [ ! -f "$2" ]; then ok "$1"; else bad "$1" "unexpected file $2"; fi
}

assert_executable() { # description path
    if [ -x "$2" ]; then ok "$1"; else bad "$1" "$2 is not executable"; fi
}

sha256_of() {
    if command -v sha256sum >/dev/null 2>&1; then
        sha256sum "$1" | awk '{print $1}'
    else
        shasum -a 256 "$1" | awk '{print $1}'
    fi
}

# ---------------------------------------------------------------- fixtures
# make_asset <asset-name> <payload> -> writes the archive into the fixture dir
make_asset() {
    local asset="$1" payload="$2"
    local stage="$WORK/stage"
    rm -rf "$stage"
    mkdir -p "$stage"
    case "$asset" in
        *.zip)
            printf '%s' "$payload" > "$stage/apexkit.exe"
            python3 - "$stage" "$STUB_FIXTURES/$asset" <<'PY'
import sys, zipfile, os
stage, target = sys.argv[1], sys.argv[2]
with zipfile.ZipFile(target, "w") as z:
    z.write(stage + "/apexkit.exe", "apexkit.exe")
PY
            ;;
        *)
            printf '%s' "$payload" > "$stage/apexkit"
            tar -czf "$STUB_FIXTURES/$asset" -C "$stage" apexkit
            ;;
    esac
}

write_checksums() { # asset-name -> writes checksums.txt containing the real digest
    local asset="$1"
    printf '%s  %s\n' "$(sha256_of "$STUB_FIXTURES/$asset")" "$asset" > "$STUB_FIXTURES/checksums.txt"
}

reset_fixtures() {
    rm -rf "${STUB_FIXTURES:?}"
    mkdir -p "$STUB_FIXTURES"
    : > "$STUB_LOG"
}

# ---------------------------------------------------------------- unit tests
assert_eq "linux assets are tar.gz" \
    "apexkit-x86_64-unknown-linux-gnu-perf.tar.gz" \
    "$(apexkit_asset_name x86_64-unknown-linux-gnu perf)"

assert_eq "windows assets are zip" \
    "apexkit-x86_64-pc-windows-msvc-perf.zip" \
    "$(apexkit_asset_name x86_64-pc-windows-msvc perf)"

assert_eq "arm64 gnu builds use the static musl asset" \
    "aarch64-unknown-linux-musl" \
    "$(apexkit_asset_target aarch64-unknown-linux-gnu)"

assert_eq "windows gnu builds use the msvc asset" \
    "x86_64-pc-windows-msvc" \
    "$(apexkit_asset_target x86_64-pc-windows-gnu)"

apexkit_asset_target sparc-unknown-none >/dev/null 2>&1
assert_eq "unknown targets are rejected" "1" "$?"

assert_eq "variant defaults to perf" "perf" "$(unset APEXKIT_VARIANT; apexkit_variant)"
assert_eq "small variant is allowed" "small" "$(APEXKIT_VARIANT=small apexkit_variant)"
APEXKIT_VARIANT=bogus apexkit_variant >/dev/null 2>&1
assert_eq "unknown variants are rejected" "1" "$?"

assert_eq "release urls point at apex-kit" \
    "https://github.com/deniskipeles/apex-kit/releases/download/v0.1.0-beta.5/apexkit-x86_64-apple-darwin-perf.tar.gz" \
    "$(APEXKIT_VERSION=v0.1.0-beta.5 apexkit_release_url v0.1.0-beta.5 apexkit-x86_64-apple-darwin-perf.tar.gz)"

# ---------------------------------------------------------------- fetch tests
reset_fixtures
make_asset "apexkit-x86_64-unknown-linux-gnu-perf.tar.gz" '#!/bin/sh
echo fake-apexkit-perf
'
write_checksums "apexkit-x86_64-unknown-linux-gnu-perf.tar.gz"

BIN="$WORK/bins"
out=$(APEXKIT_BINARIES_DIR="$BIN" fetch_apexkit x86_64-unknown-linux-gnu apexkit-x86_64-unknown-linux-musl 2>"$WORK/err.log")
err=$(cat "$WORK/err.log")

assert_eq "fetch prints the installed path" "$BIN/apexkit-x86_64-unknown-linux-gnu" "$out"
assert_file "sidecar is installed" "$BIN/apexkit-x86_64-unknown-linux-gnu"
assert_file "alias is installed" "$BIN/apexkit-x86_64-unknown-linux-musl"
assert_executable "sidecar is executable" "$BIN/apexkit-x86_64-unknown-linux-gnu"
assert_eq "installed payload comes from the asset" "fake-apexkit-perf" "$("$BIN/apexkit-x86_64-unknown-linux-gnu")"
assert_contains "checksum is verified" "Checksum verified" "$err"
assert_contains "asset URL is requested" \
    "https://github.com/deniskipeles/apex-kit/releases/download/v0.1.0-beta.5/apexkit-x86_64-unknown-linux-gnu-perf.tar.gz" \
    "$(cat "$STUB_LOG")"
assert_contains "checksums.txt is requested" "checksums.txt" "$(cat "$STUB_LOG")"

# checksum mismatch
reset_fixtures
make_asset "apexkit-x86_64-apple-darwin-small.tar.gz" '#!/bin/sh
echo tampered
'
printf '%s  %s\n' "0000000000000000000000000000000000000000000000000000000000000000" \
    "apexkit-x86_64-apple-darwin-small.tar.gz" > "$STUB_FIXTURES/checksums.txt"
rm -rf "$BIN"
err=$(APEXKIT_VARIANT=small APEXKIT_BINARIES_DIR="$BIN" fetch_apexkit x86_64-apple-darwin 2>&1 >/dev/null)
status=$?
assert_eq "checksum mismatch fails the fetch" "1" "$status"
assert_contains "checksum mismatch is reported" "Checksum mismatch" "$err"
assert_no_file "nothing is installed on mismatch" "$BIN/apexkit-x86_64-apple-darwin"

# missing checksums.txt
reset_fixtures
make_asset "apexkit-x86_64-apple-darwin-perf.tar.gz" '#!/bin/sh
echo unverified
'
rm -rf "$BIN"
err=$(APEXKIT_BINARIES_DIR="$BIN" fetch_apexkit x86_64-apple-darwin 2>&1 >/dev/null)
assert_eq "missing checksums.txt is tolerated" "0" "$?"
assert_file "sidecar installs without checksums" "$BIN/apexkit-x86_64-apple-darwin"

rm -rf "$BIN"
APEXKIT_CHECKSUM_REQUIRED=1 APEXKIT_BINARIES_DIR="$BIN" fetch_apexkit x86_64-apple-darwin >/dev/null 2>&1
assert_eq "APEXKIT_CHECKSUM_REQUIRED makes checksums mandatory" "1" "$?"
assert_no_file "nothing installs when checksums are required but missing" \
    "$BIN/apexkit-x86_64-apple-darwin"

# APEXKIT_SKIP_CHECKSUM
reset_fixtures
make_asset "apexkit-x86_64-apple-darwin-perf.tar.gz" '#!/bin/sh
echo skip
'
rm -rf "$BIN"
APEXKIT_SKIP_CHECKSUM=1 APEXKIT_BINARIES_DIR="$BIN" fetch_apexkit x86_64-apple-darwin >/dev/null 2>&1
assert_eq "APEXKIT_SKIP_CHECKSUM bypasses verification" "0" "$?"
assert_file "sidecar installs when verification is skipped" "$BIN/apexkit-x86_64-apple-darwin"

# latest tag resolution
reset_fixtures
printf '%s\n' '{"tag_name": "v9.9.9", "assets": []}' > "$STUB_FIXTURES/release.json"
make_asset "apexkit-aarch64-apple-darwin-perf.tar.gz" '#!/bin/sh
echo latest
'
write_checksums "apexkit-aarch64-apple-darwin-perf.tar.gz"
rm -rf "$BIN"
APEXKIT_VERSION=latest APEXKIT_BINARIES_DIR="$BIN" fetch_apexkit aarch64-apple-darwin >/dev/null 2>&1
assert_eq "latest resolves through the GitHub API" "0" "$?"
assert_contains "latest requests the resolved tag" \
    "releases/download/v9.9.9/apexkit-aarch64-apple-darwin-perf.tar.gz" "$(cat "$STUB_LOG")"

# reuse
: > "$STUB_LOG"
APEXKIT_REUSE=1 APEXKIT_BINARIES_DIR="$BIN" fetch_apexkit aarch64-apple-darwin >/dev/null 2>&1
assert_eq "APEXKIT_REUSE keeps the existing binary" "0" "$(wc -l < "$STUB_LOG" | tr -d ' ')"

# windows target
reset_fixtures
make_asset "apexkit-x86_64-pc-windows-msvc-perf.zip" "fake windows build"
write_checksums "apexkit-x86_64-pc-windows-msvc-perf.zip"
rm -rf "$BIN"
APEXKIT_BINARIES_DIR="$BIN" fetch_apexkit x86_64-pc-windows-msvc >/dev/null 2>&1
assert_eq "windows sidecar installs" "0" "$?"
assert_file "windows sidecar keeps the .exe suffix" "$BIN/apexkit-x86_64-pc-windows-msvc.exe"

# missing asset
reset_fixtures
rm -rf "$BIN"
err=$(APEXKIT_BINARIES_DIR="$BIN" fetch_apexkit aarch64-unknown-linux-gnu 2>&1 >/dev/null)
assert_eq "a missing asset fails the fetch" "1" "$?"
assert_contains "missing asset is reported" "Failed to download" "$err"

# unsupported target
APEXKIT_BINARIES_DIR="$BIN" fetch_apexkit sparc-unknown-none >/dev/null 2>&1
assert_eq "unsupported targets fail fast" "1" "$?"

printf '\n%s passed, %s failed\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
