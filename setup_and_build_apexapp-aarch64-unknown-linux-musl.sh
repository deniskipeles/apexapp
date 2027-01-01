#!/bin/bash
set -e

# ==============================================================================
# CONFIGURATION (ARM64 / aarch64 Linux Build)
# ==============================================================================
# ApexKit sidecar source: https://github.com/deniskipeles/apex-kit/releases
APEXKIT_VERSION="${APEXKIT_VERSION:-v0.1.0-beta.5}" # or "latest"
APEXKIT_VARIANT="${APEXKIT_VARIANT:-perf}"         # "perf" or "small"

TARGET_TRIPLE="aarch64-unknown-linux-gnu"
MUSL_NAME="aarch64-unknown-linux-musl"
CF_ARCH="arm64"
FRP_ARCH="arm64"

TARGET_DIR="src-tauri/binaries"
mkdir -p "$TARGET_DIR"

# Resolve this script's own directory so it works from any working directory.
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=scripts/fetch_apexkit.sh
source "${SCRIPT_DIR}/scripts/fetch_apexkit.sh"


echo "🚀 Starting Automated Linux ARM64 (aarch64) Build Pipeline..."

# ==============================================================================
# 1. AUTOMATED ENVIRONMENT SETUP (MULTIARCH + CROSS-COMPILER)
# ==============================================================================
HOST_ARCH=$(uname -m)

if [ "$HOST_ARCH" != "aarch64" ]; then
    echo "⚙️ Host is $HOST_ARCH. Setting up automated ARM64 cross-compilation environment..."

    if command -v apt-get &> /dev/null; then
        # 1. Enable arm64 multiarch architecture in dpkg
        sudo dpkg --add-architecture arm64

        # 2. Restrict existing studio/host sources to amd64 so local proxy never throws 404s
        sudo sed -i '/Architectures:/d' /etc/apt/sources.list.d/ubuntu.sources 2>/dev/null || true
        sudo sed -i '/^Types: deb/a Architectures: amd64' /etc/apt/sources.list.d/ubuntu.sources 2>/dev/null || true
        sudo sed -i 's/^deb http/deb [arch=amd64] http/g' /etc/apt/sources.list 2>/dev/null || true

        # 3. Add official Ubuntu Ports for arm64 packages. The suite must match
        # the host release: mixing releases makes libssl-dev:amd64 and
        # libssl-dev:arm64 Breaks each other and the install aborts.
        write_arm64_sources() {
            sudo rm -f /etc/apt/sources.list.d/arm64.list
            sudo tee /etc/apt/sources.list.d/arm64.sources > /dev/null << EOF
Types: deb
URIs: http://ports.ubuntu.com/ubuntu-ports
Suites: $1 $1-updates $1-security
Components: main restricted universe multiverse
Architectures: arm64
Signed-By: /usr/share/keyrings/ubuntu-archive-keyring.gpg
EOF
        }

        CODENAME="$(. /etc/os-release 2>/dev/null && printf '%s' "${VERSION_CODENAME:-}")"
        [ -n "$CODENAME" ] || CODENAME="noble"
        write_arm64_sources "$CODENAME"

        # 4. Refresh package lists
        echo "📦 Updating package indexes (routing amd64 to local cache and arm64 to ports)..."
        sudo apt-get update

        # ports.ubuntu.com may lag behind a brand new release; fall back to the
        # previous LTS rather than failing the whole build.
        if ! apt-cache show libgtk-3-dev:arm64 > /dev/null 2>&1; then
            echo "⚠️  No arm64 packages for '${CODENAME}'; falling back to noble."
            write_arm64_sources noble
            sudo apt-get update
        fi

        # 5. Fix any broken dpkg states before proceeding
        sudo dpkg --configure -a || true
        sudo apt-get -o Dpkg::Options::="--force-overwrite" -f install -y

        # 6. Install cross-compilers and target arm64 libraries with force-overwrite (prevents pango conflicts)
        echo "📦 Installing ARM64 cross-toolchain and development libraries..."
        sudo apt-get install -y -o Dpkg::Options::="--force-overwrite" \
            gcc-aarch64-linux-gnu g++-aarch64-linux-gnu pkg-config \
            build-essential curl wget file libssl-dev xdg-utils unzip tar \
            libssl-dev:arm64 \
            libgtk-3-dev:arm64 \
            libayatana-appindicator3-dev:arm64 \
            librsvg2-dev:arm64 \
            libcups2-dev:arm64 \
            libwebkit2gtk-4.1-dev:arm64 || sudo apt-get install -y -o Dpkg::Options::="--force-overwrite" libwebkit2gtk-4.0-dev:arm64
    fi
else
    echo "💻 Running natively on aarch64."
    if command -v apt-get &> /dev/null; then
        sudo apt-get update
        sudo apt-get install -y build-essential curl wget file libssl-dev libgtk-3-dev \
            libayatana-appindicator3-dev librsvg2-dev xdg-utils unzip tar libcups2-dev \
            libwebkit2gtk-4.1-dev || sudo apt-get install -y libwebkit2gtk-4.0-dev
    fi
fi

# ==============================================================================
# 2. RUST TOOLCHAIN SETUP
# ==============================================================================
if ! command -v cargo &> /dev/null; then
    echo "🦀 Installing Rust..."
    curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs | sh -s -- -y
    source "$HOME/.cargo/env"
fi

echo "🦀 Adding Rust target: ${TARGET_TRIPLE}..."
rustup target add "$TARGET_TRIPLE"
rm -f src-tauri/.cargo/config.toml

# ==============================================================================
# 3. DOWNLOAD APEXKIT SIDECAR (static ARM64 MUSL build from GitHub releases)
# ==============================================================================
TEMP_DIR=$(mktemp -d)
trap 'rm -rf "$TEMP_DIR"' EXIT

fetch_apexkit "$TARGET_TRIPLE" "apexkit-${MUSL_NAME}"

# ==============================================================================
# 4. DOWNLOAD CLOUDFLARED (ARM64)
# ==============================================================================
CF_BIN="${TARGET_DIR}/cloudflared-${TARGET_TRIPLE}"
if [ ! -f "$CF_BIN" ]; then
    echo "📥 Downloading cloudflared (Linux arm64)..."
    curl -L "https://github.com/cloudflare/cloudflared/releases/latest/download/cloudflared-linux-${CF_ARCH}" -o "$CF_BIN"
    cp "$CF_BIN" "${TARGET_DIR}/cloudflared-${MUSL_NAME}"
    chmod +x "$CF_BIN" "${TARGET_DIR}/cloudflared-${MUSL_NAME}"
fi
echo "✅ Cloudflared sidecar ready."

# ==============================================================================
# 5. DOWNLOAD FRPC (ARM64)
# ==============================================================================
# FRPC - shared fetcher; the musl alias mirrors the apexkit alias
source "${SCRIPT_DIR}/scripts/fetch_frpc.sh"
fetch_frpc "$TARGET_TRIPLE" "frpc-${MUSL_NAME}"
echo "✅ frpc sidecar ready."

# ==============================================================================
# 6. EXPORT CROSS-COMPILATION FLAGS
# ==============================================================================
export PKG_CONFIG_ALLOW_CROSS=1
export PKG_CONFIG_SYSROOT_DIR=/
export PKG_CONFIG_LIBDIR=/usr/lib/aarch64-linux-gnu/pkgconfig:/usr/share/pkgconfig
export CARGO_TARGET_AARCH64_UNKNOWN_LINUX_GNU_LINKER=aarch64-linux-gnu-gcc
export APPIMAGE_EXTRACT_AND_RUN=1

# ==============================================================================
# 7. BUILD APP
# ==============================================================================
rm -f src-tauri/Cargo.lock
npm install

echo "🚀 Compiling Tauri application for ${TARGET_TRIPLE}..."
# npm run tauri build -- --target "$TARGET_TRIPLE"
npm run tauri build -- --target "$TARGET_TRIPLE" --bundles deb,rpm

echo ""
echo "🎉 Build finished successfully!"
echo "📁 Output bundles located in:"
ls -lh "src-tauri/target/${TARGET_TRIPLE}/release/bundle/deb/"*.deb 2>/dev/null || true
ls -lh "src-tauri/target/${TARGET_TRIPLE}/release/bundle/appimage/"*.AppImage 2>/dev/null || true
ls -lh "src-tauri/target/${TARGET_TRIPLE}/release/bundle/rpm/"*.rpm 2>/dev/null || true