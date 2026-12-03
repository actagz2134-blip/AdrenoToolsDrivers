#!/bin/bash
set -euo pipefail

# =========================================================
# PanVK Kbase Stable Builder (Mali GPU v6-v14)
# =========================================================

BUILD_VERSION="${BUILD_VERSION:-1.0}"
NDK_VER="r29" # Kung magka-problema, subukang palitan ng "r26d"
SDK_VER="34"
BASE_WORKDIR="$(pwd)"
WORKDIR="$BASE_WORKDIR/panvk_stable_workdir"
OUT_DIR="$BASE_WORKDIR/out"

mkdir -p "$WORKDIR" "$OUT_DIR"
cd "$WORKDIR"

# --- 1. Pag-download ng Android NDK ---
echo ">>> [1/6] Dini-download ang Android NDK $NDK_VER..."
if [ ! -d "android-ndk-$NDK_VER" ]; then
    wget -q "https://dl.google.com/android/repository/android-ndk-${NDK_VER}-linux.zip"
    unzip -q "android-ndk-${NDK_VER}-linux.zip"
    rm "android-ndk-${NDK_VER}-linux.zip"
fi
export ANDROID_NDK_HOME="$WORKDIR/android-ndk-$NDK_VER"
TOOLCHAIN="$ANDROID_NDK_HOME/toolchains/llvm/prebuilt/linux-x86_64"

# --- 2. Pag-clone ng Stable Source (may retry logic) ---
echo ">>> [2/6] Kinukuha ang pinaka-stable na source (zenithblue-oss)..."
if [ ! -d "panvk-kbase-android" ]; then
    git config --global http.version HTTP/1.1
    git config --global http.postBuffer 524288000

    max_retries=3
    for i in $(seq 1 $max_retries); do
        echo "Attempt $i of $max_retries..."
        if git clone --depth 1 https://github.com/zenithblue-oss/panvk-kbase-android.git; then
            break
        else
            echo "Clone failed. Retrying in 10 seconds..."
            rm -rf panvk-kbase-android
            sleep 10
        fi
        if [ $i -eq $max_retries ]; then
            echo "ERROR: Hindi ma-clone ang repository pagkatapos ng $max_retries attempts."
            exit 1
        fi
    done
fi
cd panvk-kbase-android

# --- 3. Pag-fetch at pag-patch ng Mesa ---
echo ">>> [3/6] Inihahanda ang Mesa source at patches..."
./scripts/fetch-mesa.sh
./scripts/apply-patches.sh --profile g610-v10-csf

# --- 4. Pag-clean ng lumang build at pag-set ng tamang flags ---
echo ">>> [4/6] Nililinis ang lumang build at sine-set ang PanVK flags..."
# Burahin ang lumang build folder para maiwasan ang cache corruption
rm -rf build/android-bionic

# Ito ang tamang paraan para i-disable ang X11 at i-enable ang PanVK tools
export MESON_ARGS="-Dx11=disabled -Dglx=disabled -Dtools=panfrost -Dinstall-precomp-compiler=true -Dc_ld=lld -Dcpp_ld=lld"

# --- 5. Pag-build gamit ang optimized flags ---
echo ">>> [5/6] Kinokompile ang driver (Release mode with LTO)..."
export CFLAGS="-O3 -pipe -flto -funroll-loops -fomit-frame-pointer"
export CXXFLAGS="$CFLAGS"
./scripts/build-android.sh --profile g610-v10-csf

# --- 6. Pag-validate at pag-package ---
echo ">>> [6/6] Vine-validate at pine-package ang driver..."
./scripts/validate-binary.sh --abi android dist/android-g610-v10-csf/libvulkan_panfrost.so || true
./scripts/package-android-adpkg.sh --profile g610-v10-csf

# --- 7. Pag-save ng final ZIP ---
echo ">>> [7/7] Sinasave ang final ZIP sa $OUT_DIR..."
find dist -name "*.zip" -exec cp {} "$OUT_DIR/PanVK-Mali-v${BUILD_VERSION}.zip" \;
echo ">>> TAPOS NA! File saved sa: $OUT_DIR/PanVK-Mali-v${BUILD_VERSION}.zip"
