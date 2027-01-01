#!/usr/bin/env bash
# Tests for scripts/fetch_frpc.sh.
#
# A stub `curl` serves fixtures from a temp directory, so these tests never
# touch the network and can assert exactly which release URLs are requested.

set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
SCRIPT="${ROOT}/scripts/fetch_frpc.sh"

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

mkdir -p "$WORK/bin" "$WORK/fixtures"
STUB_LOG="$WORK/requests.log"
STUB_FIXTURES="$WORK/fixtures"
export STUB_LOG STUB_FIXTURES

cat > "$WORK/bin/curl" <<'STUB'
#!/usr/bin/env bash
# Minimal curl stub: /releases/latest answers with the effective tag URL,
# everything else resolves to a fixture file.
url=""
out=""
while [ $# -gt 0 ]; do
    case "$1" in
        -o) out="$2"; shift 2 ;;
        -H) shift 2 ;;
        -w) shift 2 ;;
        -*) shift ;;
        *) url="$1"; shift ;;
    esac
done
printf '%s\n' "$url" >> "$STUB_LOG"
case "$url" in
    */releases/latest)
        cat "${STUB_FIXTURES}/latest_url.txt"
        exit 0
        ;;
esac
src="${STUB_FIXTURES}/$(basename "$url")"
[ -f "$src" ] || exit 22
if [ -n "$out" ]; then cp "$src" "$out"; else cat "$src"; fi
STUB
chmod +x "$WORK/bin/curl"
export PATH="$WORK/bin:$PATH"

# shellcheck source=../fetch_frpc.sh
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

# ---------------------------------------------------------------- fixtures
make_asset() { # <asset-name> <payload>
    local asset="$1" payload="$2"
    local stage="$WORK/stage"
    rm -rf "$stage"
    mkdir -p "$stage/frp"
    case "$asset" in
        *.zip)
            printf '%s' "$payload" > "$stage/frp/frpc.exe"
            python3 - "$stage/frp" "$STUB_FIXTURES/$asset" <<'PY'
import sys, zipfile, os
stage, target = sys.argv[1], sys.argv[2]
with zipfile.ZipFile(target, "w") as z:
    z.write(stage + "/frpc.exe", "frpc.exe")
PY
            ;;
        *)
            printf '%s' "$payload" > "$stage/frp/frpc"
            tar -czf "$STUB_FIXTURES/$asset" -C "$stage/frp" frpc
            ;;
    esac
}

reset_fixtures() {
    rm -rf "${STUB_FIXTURES:?}"
    mkdir -p "$STUB_FIXTURES"
    printf 'https://github.com/fatedier/frp/releases/tag/v0.62.1\n' > "$STUB_FIXTURES/latest_url.txt"
    : > "$STUB_LOG"
}

# ---------------------------------------------------------------- unit tests
assert_eq "linux amd64 maps to frp linux_amd64" "linux_amd64" \
    "$(frp_asset_platform x86_64-unknown-linux-gnu)"

assert_eq "linux arm64 maps to frp linux_arm64" "linux_arm64" \
    "$(frp_asset_platform aarch64-unknown-linux-musl)"

assert_eq "windows maps to frp windows_amd64" "windows_amd64" \
    "$(frp_asset_platform x86_64-pc-windows-msvc)"

assert_eq "macos arm64 maps to frp darwin_arm64" "darwin_arm64" \
    "$(frp_asset_platform aarch64-apple-darwin)"

frp_asset_platform spare-unknown-none >/dev/null 2>&1
assert_eq "unknown targets are rejected" "1" "$?"

assert_eq "linux assets are tar.gz" "frp_0.62.1_linux_amd64.tar.gz" \
    "$(frp_asset_name 0.62.1 linux_amd64)"

assert_eq "windows assets are zip" "frp_0.62.1_windows_amd64.zip" \
    "$(frp_asset_name 0.62.1 windows_amd64)"

assert_eq "release urls add the v prefix once" \
    "https://github.com/fatedier/frp/releases/download/v0.62.1/frp_0.62.1_linux_amd64.tar.gz" \
    "$(frp_release_url 0.62.1 frp_0.62.1_linux_amd64.tar.gz)"

reset_fixtures
assert_eq "pinned versions are used as-is" "0.62.1" "$(FRP_VERSION=0.62.1 frp_resolve_version)"
assert_eq "leading v is stripped from pinned versions" "0.62.1" "$(FRP_VERSION=v0.62.1 frp_resolve_version)"
assert_eq "latest is resolved from the redirect" "0.62.1" "$(FRP_VERSION=latest frp_resolve_version)"

reset_fixtures
: > "$STUB_FIXTURES/latest_url.txt"
err="$(FRP_VERSION=latest frp_resolve_version 2>&1)"
assert_eq "unresolvable latest falls back to the pinned default" "$FRP_DEFAULT_VERSION" "$(printf '%s\n' "$err" | tail -n1)"
assert_contains "the fallback is announced" "falling back" "$err"

# ---------------------------------------------------------------- fetch tests
reset_fixtures
make_asset "frp_0.62.1_linux_amd64.tar.gz" '#!/usr/bin/env bash
echo fake-frpc
'
BIN="$WORK/bins"
out="$(FRP_VERSION=0.62.1 FRP_BINARIES_DIR="$BIN" fetch_frpc x86_64-unknown-linux-gnu frpc-x86_64-unknown-linux-musl 2>"$WORK/err.log")"
err="$(cat "$WORK/err.log")"

assert_eq "fetch prints the installed path" "$BIN/frpc-x86_64-unknown-linux-gnu" "$out"
assert_file "sidecar is installed" "$BIN/frpc-x86_64-unknown-linux-gnu"
assert_file "alias is installed" "$BIN/frpc-x86_64-unknown-linux-musl"
assert_executable "sidecar is executable" "$BIN/frpc-x86_64-unknown-linux-gnu"
assert_eq "installed payload comes from the asset" "fake-frpc" "$("$BIN/frpc-x86_64-unknown-linux-gnu")"
assert_contains "download is reported" "Downloading frpc v0.62.1" "$err"
assert_contains "sidecar readiness is reported" "frpc sidecar ready" "$err"
assert_contains "the release asset is requested" \
    "https://github.com/fatedier/frp/releases/download/v0.62.1/frp_0.62.1_linux_amd64.tar.gz" \
    "$(cat "$STUB_LOG")"

# reuse
printf '#!/usr/bin/env bash\necho preserved\n' > "$BIN/frpc-x86_64-unknown-linux-gnu"
chmod +x "$BIN/frpc-x86_64-unknown-linux-gnu"
: > "$STUB_LOG"
FRP_REUSE=1 FRP_BINARIES_DIR="$BIN" fetch_frpc x86_64-unknown-linux-gnu >/dev/null 2>&1
assert_eq "reuse keeps the existing binary" "preserved" "$("$BIN/frpc-x86_64-unknown-linux-gnu")"
assert_eq "reuse does not hit the network" "" "$(cat "$STUB_LOG")"

# archive without frpc
reset_fixtures
printf 'not-a-real-archive' > "$STUB_FIXTURES/frp_0.62.1_linux_amd64.tar.gz"
FRP_VERSION=0.62.1 FRP_BINARIES_DIR="$WORK/bad" fetch_frpc x86_64-unknown-linux-gnu >/dev/null 2>"$WORK/err2.log"
assert_eq "a broken archive fails" "1" "$?"
assert_no_file "nothing is installed from a broken archive" "$WORK/bad/frpc-x86_64-unknown-linux-gnu"

# unsupported target never downloads
: > "$STUB_LOG"
FRP_BINARIES_DIR="$WORK/none" fetch_frpc spare-unknown-none >/dev/null 2>&1
assert_eq "unsupported targets fail" "1" "$?"
assert_eq "unsupported targets do not download" "" "$(cat "$STUB_LOG")"

printf '\n%s passed, %s failed\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
