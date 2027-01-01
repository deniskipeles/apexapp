#!/usr/bin/env bash
# ==============================================================================
# ApexKit sidecar fetcher
#
# Downloads the `apexkit` sidecar binary from the official release assets of
# https://github.com/deniskipeles/apex-kit and installs it into
# src-tauri/binaries/ using Tauri's sidecar naming convention
# (apexkit-<target-triple>[.exe]).
#
# Can be sourced as a library (the build scripts do this) or executed directly:
#
#   ./scripts/fetch_apexkit.sh                          # host triple
#   ./scripts/fetch_apexkit.sh x86_64-pc-windows-msvc
#   ./scripts/fetch_apexkit.sh aarch64-apple-darwin apexkit-aarch64-apple-darwin
#   APEXKIT_VERSION=latest ./scripts/fetch_apexkit.sh
#
# Environment:
#   APEXKIT_VERSION           Release tag to download, or "latest" (default: pinned)
#   APEXKIT_VARIANT           "perf" or "small" (default: perf)
#   APEXKIT_REPO              owner/repo hosting the releases
#   APEXKIT_BINARIES_DIR      Destination directory (default: src-tauri/binaries)
#   APEXKIT_FORCE             Set to 1 to re-download even if the binary exists
#   APEXKIT_REUSE             Set to 1 to keep an already present binary as-is
#   APEXKIT_SKIP_CHECKSUM     Set to 1 to skip sha256 verification
#   APEXKIT_CHECKSUM_REQUIRED Set to 1 to fail when checksums.txt is missing
#   GITHUB_TOKEN              Used when resolving APEXKIT_VERSION=latest
# ==============================================================================

APEXKIT_DEFAULT_VERSION="v0.1.0-beta.5"
APEXKIT_DEFAULT_VARIANT="perf"
APEXKIT_DEFAULT_REPO="deniskipeles/apex-kit"

apexkit_repo() {
    printf '%s\n' "${APEXKIT_REPO:-$APEXKIT_DEFAULT_REPO}"
}

apexkit_binaries_dir() {
    printf '%s\n' "${APEXKIT_BINARIES_DIR:-src-tauri/binaries}"
}

apexkit_log() {
    printf '%s\n' "$*" >&2
}

apexkit_err() {
    printf '❌ %s\n' "$*" >&2
}

# Validates APEXKIT_VARIANT and echoes it.
apexkit_variant() {
    local variant="${APEXKIT_VARIANT:-$APEXKIT_DEFAULT_VARIANT}"
    case "$variant" in
        perf | small)
            printf '%s\n' "$variant"
            ;;
        *)
            apexkit_err "Unsupported APEXKIT_VARIANT '${variant}' (expected 'perf' or 'small')."
            return 1
            ;;
    esac
}

# Maps a Rust build triple to the triple used in apex-kit release asset names.
apexkit_asset_target() {
    case "${1:-}" in
        aarch64-unknown-linux-gnu)
            # apex-kit only publishes a static ARM64 Linux build.
            printf '%s\n' "aarch64-unknown-linux-musl"
            ;;
        x86_64-pc-windows-gnu)
            # apex-kit only publishes the MSVC Windows build.
            printf '%s\n' "x86_64-pc-windows-msvc"
            ;;
        x86_64-unknown-linux-gnu | x86_64-unknown-linux-musl | aarch64-unknown-linux-musl | \
            x86_64-apple-darwin | aarch64-apple-darwin | x86_64-pc-windows-msvc)
            printf '%s\n' "$1"
            ;;
        *)
            apexkit_err "No ApexKit release asset is published for target '${1:-<empty>}'."
            apexkit_err "Known targets: aarch64-apple-darwin, x86_64-apple-darwin,"
            apexkit_err "  x86_64-pc-windows-msvc, x86_64-unknown-linux-gnu,"
            apexkit_err "  x86_64-unknown-linux-musl, aarch64-unknown-linux-musl"
            return 1
            ;;
    esac
}

# apexkit_asset_name <asset-target> <variant> -> apexkit-<target>-<variant>.<ext>
apexkit_asset_name() {
    local target="$1" variant="$2"
    case "$target" in
        *windows*) printf 'apexkit-%s-%s.zip\n' "$target" "$variant" ;;
        *) printf 'apexkit-%s-%s.tar.gz\n' "$target" "$variant" ;;
    esac
}

# apexkit_release_url <tag> <asset>
apexkit_release_url() {
    printf 'https://github.com/%s/releases/download/%s/%s\n' "$(apexkit_repo)" "$1" "$2"
}

apexkit_api_url() {
    printf 'https://api.github.com/repos/%s/%s\n' "$(apexkit_repo)" "$1"
}

# Single curl entry point so tests can substitute a stub and tokens stay out of URLs.
apexkit_curl() {
    if [ -n "${GITHUB_TOKEN:-}" ]; then
        curl -fsSL --retry 3 --retry-delay 2 \
            -H "Authorization: Bearer ${GITHUB_TOKEN}" \
            -H "Accept: application/vnd.github+json" "$@"
    else
        curl -fsSL --retry 3 --retry-delay 2 \
            -H "Accept: application/vnd.github+json" "$@"
    fi
}

# Resolves the release tag to download (honours APEXKIT_VERSION, including "latest").
apexkit_resolve_version() {
    local version="${APEXKIT_VERSION:-$APEXKIT_DEFAULT_VERSION}"
    if [ "$version" != "latest" ]; then
        printf '%s\n' "$version"
        return 0
    fi

    local api json tag
    api="$(apexkit_api_url releases/latest)"
    if ! json="$(apexkit_curl "$api")"; then
        apexkit_err "Could not resolve the latest ApexKit release from ${api}."
        apexkit_err "Pin a version instead, e.g. APEXKIT_VERSION=${APEXKIT_DEFAULT_VERSION}."
        return 1
    fi

    tag="$(printf '%s' "$json" | tr '{},' '\n\n\n' | grep -m1 '"tag_name"' | cut -d'"' -f4)"
    if [ -z "$tag" ]; then
        apexkit_err "GitHub did not report a tag_name for the latest release of $(apexkit_repo)."
        return 1
    fi
    printf '%s\n' "$tag"
}

# apexkit_host_target -> host triple derived from uname
apexkit_host_target() {
    local os arch
    os="$(uname -s)"
    arch="$(uname -m)"
    case "$arch" in
        x86_64 | amd64) arch="x86_64" ;;
        arm64 | aarch64) arch="aarch64" ;;
        *)
            apexkit_err "Unsupported CPU architecture '${arch}'."
            return 1
            ;;
    esac
    case "$os" in
        Darwin) printf '%s-apple-darwin\n' "$arch" ;;
        Linux) printf '%s-unknown-linux-gnu\n' "$arch" ;;
        MINGW* | MSYS* | CYGWIN*) printf 'x86_64-pc-windows-msvc\n' ;;
        *)
            apexkit_err "Unsupported operating system '${os}'."
            return 1
            ;;
    esac
}

apexkit_sha256() {
    if command -v sha256sum >/dev/null 2>&1; then
        sha256sum "$1" | awk '{print $1}'
    elif command -v shasum >/dev/null 2>&1; then
        shasum -a 256 "$1" | awk '{print $1}'
    elif command -v openssl >/dev/null 2>&1; then
        openssl dgst -sha256 "$1" | awk '{print $NF}'
    else
        return 1
    fi
}

# apexkit_expected_checksum <asset> <checksums-file>
apexkit_expected_checksum() {
    awk -v asset="$1" '$2 == asset { print $1; exit }' "$2"
}

# apexkit_verify_checksum <file> <expected-sha256>
apexkit_verify_checksum() {
    local file="$1" expected="$2" actual
    if [ -z "$expected" ]; then
        apexkit_log "⚠️  No checksum published for $(basename "$file"); skipping verification."
        return 0
    fi
    if ! actual="$(apexkit_sha256 "$file")"; then
        apexkit_log "⚠️  No sha256 tool available; skipping verification."
        return 0
    fi
    if [ "$actual" != "$expected" ]; then
        apexkit_err "Checksum mismatch for $(basename "$file")."
        apexkit_err "  expected: ${expected}"
        apexkit_err "  actual:   ${actual}"
        return 1
    fi
    apexkit_log "🔐 Checksum verified: ${actual}"
}

# apexkit_extract <archive> <destination-dir>
apexkit_extract() {
    local archive="$1" dest="$2"
    case "$archive" in
        *.zip)
            if command -v unzip >/dev/null 2>&1; then
                unzip -q -o "$archive" -d "$dest"
            elif command -v python3 >/dev/null 2>&1; then
                python3 -c 'import sys, zipfile; zipfile.ZipFile(sys.argv[1]).extractall(sys.argv[2])' "$archive" "$dest"
            else
                apexkit_err "Neither 'unzip' nor 'python3' is available to extract ${archive}."
                return 1
            fi
            ;;
        *.tar.gz | *.tgz)
            tar -xzf "$archive" -C "$dest"
            ;;
        *)
            apexkit_err "Unsupported archive type: ${archive}"
            return 1
            ;;
    esac
}

# apexkit_find_binary <dir> -> path of the extracted apexkit binary
apexkit_find_binary() {
    find "$1" -type f \( -name "apexkit" -o -name "apexkit.exe" \) -print -quit
}

# fetch_apexkit <target-triple> [alias-name ...]
#
# Downloads, verifies and installs the sidecar for <target-triple>. Extra
# arguments are additional sidecar file names (without extension) that receive
# the same binary, e.g. "apexkit-x86_64-unknown-linux-musl".
fetch_apexkit() {
    local target="${1:-}"
    if [ -z "$target" ]; then
        apexkit_err "fetch_apexkit requires a target triple, e.g. x86_64-unknown-linux-gnu."
        return 1
    fi
    shift

    local variant asset_target asset version url
    variant="$(apexkit_variant)" || return 1
    asset_target="$(apexkit_asset_target "$target")" || return 1
    asset="$(apexkit_asset_name "$asset_target" "$variant")"
    version="$(apexkit_resolve_version)" || return 1
    url="$(apexkit_release_url "$version" "$asset")"

    local binaries_dir suffix dest alias_name
    binaries_dir="$(apexkit_binaries_dir)"
    suffix=""
    case "$target" in *windows*) suffix=".exe" ;; esac
    dest="${binaries_dir}/apexkit-${target}${suffix}"

    mkdir -p "$binaries_dir"

    if [ -f "$dest" ] && [ "${APEXKIT_REUSE:-0}" = "1" ] && [ "${APEXKIT_FORCE:-0}" != "1" ]; then
        apexkit_log "♻️  Reusing existing ApexKit sidecar: ${dest}"
        for alias_name in "$@"; do
            [ "$alias_name" = "apexkit-${target}" ] && continue
            cp "$dest" "${binaries_dir}/${alias_name}${suffix}"
        done
        printf '%s\n' "$dest"
        return 0
    fi

    apexkit_log "📥 Downloading ApexKit ${version} (${asset})"
    apexkit_log "    ${url}"

    local tmp status=0
    tmp="$(mktemp -d)"
    _apexkit_install "$tmp" "$version" "$url" "$asset" "$dest" "$binaries_dir" "$suffix" "$@" || status=$?
    rm -rf "$tmp"

    if [ "$status" -ne 0 ]; then
        return "$status"
    fi
    printf '%s\n' "$dest"
}

# Internal: download + verify + extract + install into a scratch directory.
_apexkit_install() {
    local tmp="$1" version="$2" url="$3" asset="$4" dest="$5"
    local binaries_dir="$6" suffix="$7"
    shift 7

    if ! apexkit_curl -o "${tmp}/${asset}" "$url"; then
        apexkit_err "Failed to download ${url}"
        return 1
    fi

    if [ "${APEXKIT_SKIP_CHECKSUM:-0}" != "1" ]; then
        local sums_url expected=""
        sums_url="$(apexkit_release_url "$version" checksums.txt)"
        if apexkit_curl -o "${tmp}/checksums.txt" "$sums_url"; then
            expected="$(apexkit_expected_checksum "$asset" "${tmp}/checksums.txt")"
        elif [ "${APEXKIT_CHECKSUM_REQUIRED:-0}" = "1" ]; then
            apexkit_err "checksums.txt is not available for ${version}; refusing to continue."
            return 1
        fi
        if ! apexkit_verify_checksum "${tmp}/${asset}" "$expected"; then
            return 1
        fi
    fi

    mkdir -p "${tmp}/extract"
    if ! apexkit_extract "${tmp}/${asset}" "${tmp}/extract"; then
        return 1
    fi

    local found
    found="$(apexkit_find_binary "${tmp}/extract")"
    if [ -z "$found" ]; then
        apexkit_err "The archive ${asset} did not contain an apexkit binary."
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

    apexkit_log "✅ ApexKit sidecar ready: ${dest}"
    return 0
}

if [ "${BASH_SOURCE[0]}" = "${0}" ]; then
    set -euo pipefail
    target="${1:-}"
    if [ -n "$target" ]; then
        shift
    else
        target="$(apexkit_host_target)"
    fi
    fetch_apexkit "$target" "$@"
fi
