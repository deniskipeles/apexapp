#!/bin/bash
set -e

# ==============================================================================
# CONFIGURATION (macOS Apple Silicon aarch64)
# ==============================================================================
TARGET_TRIPLE="aarch64-apple-darwin"
# ApexKit sidecar source: https://github.com/deniskipeles/apex-kit/releases
APEXKIT_VERSION="${APEXKIT_VERSION:-v0.1.0-beta.5}" # or "latest"
APEXKIT_VARIANT="${APEXKIT_VARIANT:-perf}"         # "perf" or "small"
FRP_VER="0.71.0" # Pinned to bypass GitHub API rate limits in CI

TARGET_DIR="src-tauri/binaries"
mkdir -p "$TARGET_DIR"

# Resolve this script's own directory so it works from any working directory.
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=scripts/fetch_apexkit.sh
source "${SCRIPT_DIR}/scripts/fetch_apexkit.sh"


echo "🚀 Starting macOS Apple Silicon (${TARGET_TRIPLE}) Build..."

# 1. Rust Target
if ! command -v cargo &> /dev/null; then
    echo "🦀 Installing Rust..."
    curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs | sh -s -- -y
    source "$HOME/.cargo/env"
fi

echo "🦀 Adding Rust target: ${TARGET_TRIPLE}..."
rustup target add "$TARGET_TRIPLE"
rm -f src-tauri/.cargo/config.toml

# 2. Download ApexKit sidecar (aarch64 Apple) from GitHub releases
TEMP_DIR=$(mktemp -d)
trap 'rm -rf "$TEMP_DIR"' EXIT

fetch_apexkit "$TARGET_TRIPLE"

# 3. Download Cloudflared (macOS arm64)
CF_TARGET_FILE="${TARGET_DIR}/cloudflared-${TARGET_TRIPLE}"
if [ ! -f "$CF_TARGET_FILE" ]; then
    echo "📥 Downloading cloudflared (macOS arm64)..."
    curl -L "https://github.com/cloudflare/cloudflared/releases/latest/download/cloudflared-darwin-arm64.tgz" -o "$TEMP_DIR/cloudflared.tgz"
    tar -xzf "$TEMP_DIR/cloudflared.tgz" -C "$TEMP_DIR"
    mv "$TEMP_DIR/cloudflared" "$CF_TARGET_FILE"
    chmod +x "$CF_TARGET_FILE"
fi
echo "✅ Cloudflared sidecar ready."

# 4. Download FRPC (macOS arm64) - Direct static download (No API rate limits)
FRPC_TARGET_FILE="${TARGET_DIR}/frpc-${TARGET_TRIPLE}"
if [ ! -f "$FRPC_TARGET_FILE" ]; then
    echo "📥 Downloading frpc v${FRP_VER} (macOS arm64)..."
    curl -L "https://github.com/fatedier/frp/releases/download/v${FRP_VER}/frp_${FRP_VER}_darwin_arm64.tar.gz" -o "$TEMP_DIR/frp.tar.gz"
    tar -xzf "$TEMP_DIR/frp.tar.gz" -C "$TEMP_DIR"
    mv "$TEMP_DIR/frp_${FRP_VER}_darwin_arm64/frpc" "$FRPC_TARGET_FILE"
    chmod +x "$FRPC_TARGET_FILE"
fi
echo "✅ frpc sidecar ready."

# 5. Clear quarantine flags on macOS
if command -v xattr &> /dev/null; then
    xattr -cr "$TARGET_DIR" 2>/dev/null || true
fi

# 6. Build
rm -f src-tauri/Cargo.lock
npm install

echo "🚀 Building Tauri bundle for ${TARGET_TRIPLE}..."
npm run tauri build -- --target "$TARGET_TRIPLE"

echo ""
echo "🎉 Build complete!"
ls -lh "src-tauri/target/${TARGET_TRIPLE}/release/bundle/dmg/"*.dmg 2>/dev/null || true