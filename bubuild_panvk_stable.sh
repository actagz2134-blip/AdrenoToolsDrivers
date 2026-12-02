#!/bin/bash
set -euo pipefail

# =========================================================
# PanVK Kbase Stable Builder (Mali GPU v6-v14)
# Batay sa zenithblue-oss/panvk-kbase-android workflow
# =========================================================

BUILD_VERSION="${BUILD_VERSION:-1.0}"
NDK_VER="r29" # Inirerekomenda ang NDK 29 base sa kanilang build config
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

# --- 2. Pag-clone ng Stable Source ---
echo ">>> [2/6] Kinukuha ang pinaka-stable na source (zenithblue-oss)..."
if [ ! -d "panvk-kbase-android" ]; then
    git clone --depth 1 https://github.com/zenithblue-oss/panvk-kbase-android.git
fi
cd panvk-kbase-android

# --- 3. Pag-fetch at pag-patch ng Mesa ---
echo ">>> [3/6] Inihahanda ang Mesa source at patches..."
./scripts/fetch-mesa.sh
# Gagamitin natin ang generic na profile dahil universal ang release nila
# Para sa specific na tuning, maaaring palitan ng 'g710-v10-csf' kung mayroon
./scripts/apply-patches.sh --profile generic 

# --- 4. Pag-build gamit ang optimized flags ---
echo ">>> [4/6] Kinokompile ang driver (Release mode with LTO)..."
# Idinagdag ang optimization flags sa environment para sa mas stable na performance
export CFLAGS="-O3 -pipe -flto -funroll-loops -fomit-frame-pointer"
export CXXFLAGS="$CFLAGS"
./scripts/build-android.sh --profile generic

# --- 5. Pag-validate at pag-package ---
echo ">>> [5/6] Vine-validate at pine-package ang driver..."
./scripts/validate-binary.sh --abi android dist/android-generic/libvulkan_panfrost.so
./scripts/package-android-adpkg.sh --profile generic

# --- 6. Pag-save ng final ZIP ---
echo ">>> [6/6] Sinasave ang final ZIP sa $OUT_DIR..."
# Hahanapin ang generated na .zip file at ililipat sa out folder
find dist -name "*.zip" -exec cp {} "$OUT_DIR/PanVK-Mali-v${BUILD_VERSION}.zip" \;
echo ">>> TAPOS NA! File saved sa: $OUT_DIR/PanVK-Mali-v${BUILD_VERSION}.zip"
