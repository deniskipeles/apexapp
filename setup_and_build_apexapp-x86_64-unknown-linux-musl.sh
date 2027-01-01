#!/bin/bash
set -e

# ==============================================================================
# CONFIGURATION (x86_64 Linux with MUSL Sidecar)
# ==============================================================================
# ApexKit sidecar source: https://github.com/deniskipeles/apex-kit/releases
APEXKIT_VERSION="${APEXKIT_VERSION:-v0.1.0-beta.5}" # or "latest"
APEXKIT_VARIANT="${APEXKIT_VARIANT:-perf}"         # "perf" or "small"

TARGET_TRIPLE="x86_64-unknown-linux-gnu"
MUSL_NAME="x86_64-unknown-linux-musl"
CF_ARCH="amd64"
FRP_ARCH="amd64"

TARGET_DIR="src-tauri/binaries"
mkdir -p "$TARGET_DIR"

# Resolve this script's own directory so it works from any working directory.
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=scripts/fetch_apexkit.sh
source "${SCRIPT_DIR}/scripts/fetch_apexkit.sh"


echo "🚀 Starting Linux x86_64 Build (using static musl sidecar)..."

# 1. System Dependencies (Debian / Ubuntu)
if command -v apt-get &> /dev/null; then
    echo "📦 Checking and installing system dependencies..."
    if command -v sudo &> /dev/null; then
        sudo apt-get update
        sudo apt-get install -y build-essential curl wget file libssl-dev libgtk-3-dev \
            libayatana-appindicator3-dev librsvg2-dev xdg-utils unzip tar libcups2-dev
        if ! sudo apt-get install -y libwebkit2gtk-4.1-dev; then
            sudo apt-get install -y libwebkit2gtk-4.0-dev
        fi
    fi
fi

# 2. Rust Setup
if ! command -v cargo &> /dev/null; then
    echo "🦀 Installing Rust..."
    curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs | sh -s -- -y
    source "$HOME/.cargo/env"
fi

rustup target add "$TARGET_TRIPLE"
rm -f src-tauri/.cargo/config.toml

# 3. Download ApexKit sidecar (static musl build) from GitHub releases
TEMP_DIR=$(mktemp -d)
trap 'rm -rf "$TEMP_DIR"' EXIT

fetch_apexkit "$TARGET_TRIPLE" "apexkit-${MUSL_NAME}"

# 4. Download Cloudflared
CF_BIN="${TARGET_DIR}/cloudflared-${TARGET_TRIPLE}"
if [ ! -f "$CF_BIN" ]; then
    echo "📥 Downloading cloudflared (Linux amd64)..."
    curl -L "https://github.com/cloudflare/cloudflared/releases/latest/download/cloudflared-linux-${CF_ARCH}" -o "$CF_BIN"
    cp "$CF_BIN" "${TARGET_DIR}/cloudflared-${MUSL_NAME}"
    chmod +x "$CF_BIN" "${TARGET_DIR}/cloudflared-${MUSL_NAME}"
fi
echo "✅ Cloudflared sidecar ready."

# 5. Download FRPC
FRPC_BIN="${TARGET_DIR}/frpc-${TARGET_TRIPLE}"
if [ ! -f "$FRPC_BIN" ]; then
    FRP_VER=$(curl -s "https://api.github.com/repos/fatedier/frp/releases/latest" | grep '"tag_name":' | sed -E 's/.*"v([^"]+)".*/\1/')
    echo "📥 Downloading frpc v${FRP_VER} (Linux amd64)..."
    curl -L "https://github.com/fatedier/frp/releases/download/v${FRP_VER}/frp_${FRP_VER}_linux_${FRP_ARCH}.tar.gz" -o "$TEMP_DIR/frp.tar.gz"
    tar -xzf "$TEMP_DIR/frp.tar.gz" -C "$TEMP_DIR"
    cp "$TEMP_DIR/frp_${FRP_VER}_linux_${FRP_ARCH}/frpc" "$FRPC_BIN"
    cp "$FRPC_BIN" "${TARGET_DIR}/frpc-${MUSL_NAME}"
    chmod +x "$FRPC_BIN" "${TARGET_DIR}/frpc-${MUSL_NAME}"
fi
echo "✅ frpc sidecar ready."

# 6. Build
rm -f src-tauri/Cargo.lock
npm install
echo "🚀 Building Tauri application for ${TARGET_TRIPLE}..."
npm run tauri build -- --target "$TARGET_TRIPLE"

echo "🎉 Build finished! Output bundle located in src-tauri/target/${TARGET_TRIPLE}/release/bundle/"