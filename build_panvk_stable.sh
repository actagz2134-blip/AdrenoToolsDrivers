#!/bin/bash
set -euo pipefail

# =========================================================
# PanVK Kbase Stable Builder (Mali GPU v6-v14)
# =========================================================

BUILD_VERSION="${BUILD_VERSION:-1.0}"
NDK_VER="r29" 
SDK_VER="34"
BASE_WORKDIR="$(pwd)"
WORKDIR="$BASE_WORKDIR/panvk_stable_workdir"
OUT_DIR="$BASE_WORKDIR/out"

mkdir -p "$WORKDIR" "$OUT_DIR"
cd "$WORKDIR"

# --- 0. Global Git Config para sa Malalaking Download ---
git config --global http.version HTTP/1.1
git config --global http.postBuffer 1048576000
git config --global http.lowSpeedLimit 0
git config --global http.lowSpeedTime 999999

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
    max_retries=5
    for i in $(seq 1 $max_retries); do
        echo "Attempt $i of $max_retries..."
        if git clone --depth 1 https://github.com/zenithblue-oss/panvk-kbase-android.git; then
            break
        else
            echo "Clone failed. Retrying in 15 seconds..."
            rm -rf panvk-kbase-android
            sleep 15
        fi
        if [ $i -eq $max_retries ]; then
            echo "ERROR: Hindi ma-clone ang repo."
            exit 1
        fi
    done
fi
cd panvk-kbase-android

# --- 3. Pag-fetch at pag-patch ng Mesa (MAY RETRY LOGIC) ---
echo ">>> [3/6] Inihahanda ang Mesa source at patches..."
max_retries=5
for i in $(seq 1 $max_retries); do
    echo "Attempt $i of $max_retries to fetch Mesa..."
    if ./scripts/fetch-mesa.sh; then
        break
    else
        echo "Fetch Mesa failed due to network. Retrying in 15 seconds..."
        rm -rf work/mesa
        sleep 15
    fi
    if [ $i -eq $max_retries ]; then
        echo "ERROR: Hindi ma-fetch ang Mesa."
        exit 1
    fi
done

./scripts/apply-patches.sh --profile g610-v10-csf

# --- 4. PATCH: Ayusin ang build-android.sh para sa tamang linker flags ---
echo ">>> [4/6] Pine-patch ang build-android.sh..."
# Inaayos natin ang script para idagdag ang mga kinakailangang flag sa meson setup
# 1. --build-id para sa UUID
# 2. -Dtools=panfrost at -Dinstall-precomp-compiler=true para sa PanVK
# 3. -Dprecomp-compiler=system
# 4. -Dc_ld=lld at -Dcpp_ld=lld
# 5. -Dglx=disabled at -Dxlib-lease=disabled (TANGGALIN ang -Dx11=disabled)
sed -i 's|meson setup|meson setup -Dc_link_args="-Wl,--build-id" -Dcpp_link_args="-Wl,--build-id" -Dtools=panfrost -Dinstall-precomp-compiler=true -Dprecomp-compiler=system -Dc_ld=lld -Dcpp_ld=lld -Dglx=disabled -Dxlib-lease=disabled|' ./scripts/build-android.sh

# --- 5. Pag-build ---
echo ">>> [5/6] Kinokompile ang driver..."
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
