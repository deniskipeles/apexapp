#!/usr/bin/env bash
# ==============================================================================
# frpc sidecar fetcher
#
# Downloads the `frpc` client from the official releases of
# https://github.com/fatedier/frp and installs it into src-tauri/binaries/
# using Tauri's sidecar naming convention (frpc-<target-triple>[.exe]).
#
# The release tag is resolved from the /releases/latest redirect, which is not
# subject to the unauthenticated GitHub API rate limit that broke CI builds.
#
# Can be sourced as a library (the build scripts do this) or executed directly:
#
#   ./scripts/fetch_frpc.sh                             # host triple
#   ./scripts/fetch_frpc.sh x86_64-pc-windows-msvc
#   FRP_VERSION=0.62.1 ./scripts/fetch_frpc.sh aarch64-apple-darwin
#
# Environment:
#   FRP_VERSION         Release tag without the leading "v", or "latest"
#                       (default: latest, falling back to FRP_DEFAULT_VERSION)
#   FRP_REPO            owner/repo hosting the releases
#   FRP_BINARIES_DIR    Destination directory (default: src-tauri/binaries)
#   FRP_FORCE           Set to 1 to re-download even if the binary exists
#   FRP_REUSE           Set to 1 to keep an already present binary as-is
# ==============================================================================

FRP_DEFAULT_VERSION="0.62.1"
FRP_DEFAULT_REPO="fatedier/frp"

frp_repo() {
    printf '%s\n' "${FRP_REPO:-$FRP_DEFAULT_REPO}"
}

frp_binaries_dir() {
    printf '%s\n' "${FRP_BINARIES_DIR:-src-tauri/binaries}"
}

frp_log() {
    printf '%s\n' "$*" >&2
}

frp_err() {
    printf '❌ %s\n' "$*" >&2
}

# frp_asset_platform <target-triple> -> <os>_<arch>, matching frp asset names
frp_asset_platform() {
    case "${1:-}" in
        x86_64-pc-windows-msvc | x86_64-pc-windows-gnu) printf 'windows_amd64\n' ;;
        aarch64-pc-windows-msvc) printf 'windows_arm64\n' ;;
        x86_64-unknown-linux-gnu | x86_64-unknown-linux-musl) printf 'linux_amd64\n' ;;
        aarch64-unknown-linux-gnu | aarch64-unknown-linux-musl) printf 'linux_arm64\n' ;;
        armv7-unknown-linux-gnueabihf | armv7-unknown-linux-musleabihf) printf 'linux_arm\n' ;;
        x86_64-apple-darwin) printf 'darwin_amd64\n' ;;
        aarch64-apple-darwin) printf 'darwin_arm64\n' ;;
        *)
            frp_err "No frp release asset is published for target '${1:-<empty>}'."
            frp_err "Known targets: aarch64-apple-darwin, x86_64-apple-darwin,"
            frp_err "  x86_64-pc-windows-msvc, x86_64-pc-windows-gnu,"
            frp_err "  x86_64-unknown-linux-gnu, x86_64-unknown-linux-musl,"
            frp_err "  aarch64-unknown-linux-gnu, aarch64-unknown-linux-musl"
            return 1
            ;;
    esac
}

# frp_asset_name <version> <platform> -> frp_<version>_<platform>.<ext>
frp_asset_name() {
    local version="$1" platform="$2"
    case "$platform" in
        windows_*) printf 'frp_%s_%s.zip\n' "$version" "$platform" ;;
        *) printf 'frp_%s_%s.tar.gz\n' "$version" "$platform" ;;
    esac
}

frp_release_url() { # <tag> <asset>
    printf 'https://github.com/%s/releases/download/v%s/%s\n' "$(frp_repo)" "$1" "$2"
}

# Single curl entry point so tests can substitute a stub.
frp_curl() {
    curl -fsSL --retry 3 --retry-delay 2 "$@"
}

# Reads the tag from the /releases/latest redirect: no API, no rate limit.
frp_latest_tag() {
    local url effective
    url="https://github.com/$(frp_repo)/releases/latest"
    effective="$(curl -fsSLI -o /dev/null -w '%{url_effective}' "$url" 2>/dev/null)" || return 1
    case "$effective" in
        */releases/tag/*)
            printf '%s\n' "${effective##*/}" | sed 's/^v//'
            ;;
        *) return 1 ;;
    esac
}

# Resolves the version to download, stripping a leading "v" from FRP_VERSION.
frp_resolve_version() {
    local version="${FRP_VERSION:-latest}"
    case "$version" in
        "" | latest)
            local tag
            if tag="$(frp_latest_tag)" && [ -n "$tag" ]; then
                printf '%s\n' "$tag"
                return 0
            fi
            frp_log "⚠️  Could not resolve the latest frp release; falling back to ${FRP_DEFAULT_VERSION}."
            printf '%s\n' "$FRP_DEFAULT_VERSION"
            ;;
        *)
            printf '%s\n' "${version#v}"
            ;;
    esac
}

frp_host_target() {
    local os arch
    os="$(uname -s)"
    arch="$(uname -m)"
    case "$arch" in
        x86_64 | amd64) arch="x86_64" ;;
        arm64 | aarch64) arch="aarch64" ;;
        *)
            frp_err "Unsupported CPU architecture '${arch}'."
            return 1
            ;;
    esac
    case "$os" in
        Darwin) printf '%s-apple-darwin\n' "$arch" ;;
        Linux) printf '%s-unknown-linux-gnu\n' "$arch" ;;
        MINGW* | MSYS* | CYGWIN*) printf 'x86_64-pc-windows-msvc\n' ;;
        *)
            frp_err "Unsupported operating system '${os}'."
            return 1
            ;;
    esac
}

frp_extract() { # <archive> <destination-dir>
    local archive="$1" dest="$2"
    case "$archive" in
        *.zip)
            if command -v unzip >/dev/null 2>&1; then
                unzip -q -o "$archive" -d "$dest"
            elif command -v python3 >/dev/null 2>&1; then
                python3 -c 'import sys, zipfile; zipfile.ZipFile(sys.argv[1]).extractall(sys.argv[2])' "$archive" "$dest"
            else
                frp_err "Neither 'unzip' nor 'python3' is available to extract ${archive}."
                return 1
            fi
            ;;
        *.tar.gz | *.tgz) tar -xzf "$archive" -C "$dest" ;;
        *)
            frp_err "Unsupported archive type: ${archive}"
            return 1
            ;;
    esac
}

frp_find_binary() { # <dir>
    find "$1" -type f \( -name "frpc" -o -name "frpc.exe" \) -print -quit
}

# fetch_frpc <target-triple> [alias-name ...]
#
# Extra arguments are additional sidecar file names (without extension) that
# receive the same binary, e.g. "frpc-x86_64-unknown-linux-musl".
fetch_frpc() {
    local target="${1:-}"
    if [ -z "$target" ]; then
        frp_err "fetch_frpc requires a target triple, e.g. x86_64-unknown-linux-gnu."
        return 1
    fi
    shift

    local platform binaries_dir suffix dest
    platform="$(frp_asset_platform "$target")" || return 1
    binaries_dir="$(frp_binaries_dir)"
    suffix=""
    case "$target" in *windows*) suffix=".exe" ;; esac
    dest="${binaries_dir}/frpc-${target}${suffix}"

    mkdir -p "$binaries_dir"

    # Resolved after the reuse check so an existing binary needs no network.
    if [ -f "$dest" ] && [ "${FRP_REUSE:-0}" = "1" ] && [ "${FRP_FORCE:-0}" != "1" ]; then
        frp_log "♻️  Reusing existing frpc sidecar: ${dest}"
        local alias_name
        for alias_name in "$@"; do
            [ "$alias_name" = "frpc-${target}" ] && continue
            cp "$dest" "${binaries_dir}/${alias_name}${suffix}"
        done
        printf '%s\n' "$dest"
        return 0
    fi

    local version asset url
    version="$(frp_resolve_version)" || return 1
    asset="$(frp_asset_name "$version" "$platform")"
    url="$(frp_release_url "$version" "$asset")"

    frp_log "📥 Downloading frpc v${version} (${asset})"
    frp_log "    ${url}"

    local tmp status=0
    tmp="$(mktemp -d)"
    _frp_install "$tmp" "$url" "$asset" "$dest" "$binaries_dir" "$suffix" "$@" || status=$?
    rm -rf "$tmp"

    [ "$status" -ne 0 ] && return "$status"
    printf '%s\n' "$dest"
}

_frp_install() {
    local tmp="$1" url="$2" asset="$3" dest="$4" binaries_dir="$5" suffix="$6"
    shift 6

    if ! frp_curl -o "${tmp}/${asset}" "$url"; then
        frp_err "Failed to download ${url}"
        return 1
    fi

    mkdir -p "${tmp}/extract"
    if ! frp_extract "${tmp}/${asset}" "${tmp}/extract"; then
        frp_err "The archive ${asset} could not be extracted (is it a GitHub 404 page?)."
        return 1
    fi

    local found
    found="$(frp_find_binary "${tmp}/extract")"
    if [ -z "$found" ]; then
        frp_err "The archive ${asset} did not contain an frpc binary."
        return 1
    fi

    mv "$found" "$dest"
    chmod +x "$dest"

    local alias_name
    for alias_name in "$@"; do
        [ "${binaries_dir}/${alias_name}${suffix}" != "$dest" ] || continue
        cp "$dest" "${binaries_dir}/${alias_name}${suffix}"
        chmod +x "${binaries_dir}/${alias_name}${suffix}"
    done

    frp_log "✅ frpc sidecar ready: ${dest}"
    return 0
}

if [ "${BASH_SOURCE[0]}" = "${0}" ]; then
    set -euo pipefail
    target="${1:-}"
    if [ -n "$target" ]; then
        shift
    else
        target="$(frp_host_target)"
    fi
    fetch_frpc "$target" "$@"
fi
