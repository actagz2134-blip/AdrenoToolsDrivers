#!/bin/bash
set -euo pipefail

# ============================================================
# Turnip Gen8 (Adreno 830 / Snapdragon 8 Elite) — OPTIMIZED
# LTO is DISABLED (Mesa requirement).
#
# Mga variant (i-set sa 1 para i-build):
#   BUILD_NOLRZ=1        -> TU_DEBUG=nolrz           (unahin ito para sa shadow box)
#   BUILD_NOLRZ_FC=1     -> TU_DEBUG=nolrz,nolrzfc
#   BUILD_NOUBWC=1       -> TU_DEBUG=noubwc
#   BUILD_SYSMEM=1       -> TU_DEBUG=sysmem
#   BUILD_NOCONFORM=1    -> TU_DEBUG=noconform
#   BUILD_COMPAT=1       -> TU_DEBUG=sysmem,noconform,noubwc
#   BUILD_CUSTOM="a,b"   -> sarili mong TU_DEBUG flags
#
# Ang 8elite-clean ay laging nabubuo at gumagana pa rin ang
# TU_DEBUG env var. Sa mga variant, naka-bake na ang flags.
# ============================================================

green='\033[0;32m'
red='\033[0;31m'
nocolor='\033[0m'

deps="git meson ninja patchelf unzip curl pip flex bison zip glslang glslangValidator"
base_workdir="$(pwd)"
workdir="$base_workdir/turnip_workdir"
sdkver="35"
mesasrc="https://github.com/whitebelyash/mesa-unified"
srcfolder="mesa"
branch="turnip/gen8"

BUILD_VERSION="${BUILD_VERSION:-dev}"
MESA_REF="${MESA_REF:-}"
BUILD_NOLRZ="${BUILD_NOLRZ:-0}"
BUILD_NOLRZ_FC="${BUILD_NOLRZ_FC:-0}"
BUILD_NOUBWC="${BUILD_NOUBWC:-0}"
BUILD_SYSMEM="${BUILD_SYSMEM:-0}"
BUILD_NOCONFORM="${BUILD_NOCONFORM:-0}"
BUILD_COMPAT="${BUILD_COMPAT:-0}"
BUILD_CUSTOM="${BUILD_CUSTOM:-}"

# Safe flags. Walang LTO, walang -ffast-math.
COMMON_FLAGS="-O3 -fno-math-errno -fno-semantic-interposition -fno-strict-aliasing -fno-delete-null-pointer-checks -fomit-frame-pointer -pipe"

if [[ -z "${ANDROID_NDK_LATEST_HOME:-}" ]]; then
    echo -e "${red} - ANDROID_NDK_LATEST_HOME is not set ${nocolor}"
    exit 1
fi
ndk="$ANDROID_NDK_LATEST_HOME/toolchains/llvm/prebuilt/linux-x86_64/bin"

run_all() {
    echo "====== Begin building Optimized Turnip Gen8 V$BUILD_VERSION ======"
    check_deps
    prepare_workdir

    # Clean build: walang forced flags, gumagana ang TU_DEBUG env var
    build_lib_for_android 8elite-clean ""

    [[ "$BUILD_NOLRZ" == "1" ]]      && build_lib_for_android 8elite-nolrz "nolrz"
    [[ "$BUILD_NOLRZ_FC" == "1" ]]   && build_lib_for_android 8elite-nolrzfc "nolrz,nolrzfc"
    [[ "$BUILD_NOUBWC" == "1" ]]     && build_lib_for_android 8elite-noubwc "noubwc"
    [[ "$BUILD_SYSMEM" == "1" ]]     && build_lib_for_android 8elite-sysmem "sysmem"
    [[ "$BUILD_NOCONFORM" == "1" ]]  && build_lib_for_android 8elite-noconform "noconform"
    [[ "$BUILD_COMPAT" == "1" ]]     && build_lib_for_android 8elite-compat "sysmem,noconform,noubwc"
    if [[ -n "$BUILD_CUSTOM" ]]; then
        build_lib_for_android "8elite-custom" "$BUILD_CUSTOM"
    fi

    echo -e "${green}====== Done! Output zips: /tmp/mainline-turnip-*-V$BUILD_VERSION.zip ======${nocolor}"
}

check_deps() {
    for dep in $deps; do
        if ! command -v "$dep" >/dev/null 2>&1; then
            echo -e "${red} - $dep not found ${nocolor}"
            exit 1
        fi
    done
    pip install mako || pip install --break-system-packages mako
}

prepare_workdir() {
    mkdir -p "$workdir"
    cd "$workdir"
    if [[ ! -d "$srcfolder" ]]; then
        git clone "$mesasrc" --no-single-branch "$srcfolder"
    fi
    cd "$srcfolder"
    git fetch --all --tags
}

apply_patch() {
    echo "Applying patch $1"
    git apply --check "$1"
    git apply "$1"
}

build_lib_for_android() {
    local name="$1"
    local forced_debug="$2"
    local outdir="/tmp/turnip-$name"

    echo "==== Building Mesa ($name) ===="
    git reset --hard
    git clean -fd
    if [[ -n "$MESA_REF" ]]; then
        git checkout --force "$MESA_REF"
    else
        git checkout --force "origin/$branch"
    fi
    echo "Source commit: $(git rev-parse --short HEAD)"
    rm -rf build-android-aarch64 "$outdir"

    if [[ -d "$base_workdir/patches" ]]; then
        for patch in "$base_workdir"/patches/*; do
            if [[ -e "$patch" ]]; then
                apply_patch "$patch"
            fi
        done
    fi

    if [[ -n "$forced_debug" ]]; then
        echo "Forcing TU_DEBUG=$forced_debug ..."
        local files
        files="$(grep -rlE '(os_get_option|getenv)\("TU_DEBUG"\)' src/freedreno/vulkan || true)"
        if [[ -z "$files" ]]; then
            echo -e "${red} TU_DEBUG override pattern not found. Skipping '$name'. ${nocolor}"
            return 0
        fi
        for f in $files; do
            sed -i -E "s/(os_get_option|getenv)\(\"TU_DEBUG\"\)/\"$forced_debug\"/g" "$f"
        done
        if grep -rqE '(os_get_option|getenv)\("TU_DEBUG"\)' src/freedreno/vulkan; then
            echo -e "${red} Some TU_DEBUG reads were not replaced. Skipping '$name'. ${nocolor}"
            return 0
        fi
    fi

    echo "#define TUGEN8_DRV_VERSION \"v$BUILD_VERSION\"" > ./src/freedreno/vulkan/tu_version.h

    mkdir -p "$workdir/bin"
    ln -sf "$ndk/clang" "$workdir/bin/cc"
    ln -sf "$ndk/clang++" "$workdir/bin/c++"
    export PATH="$workdir/bin:$ndk:$PATH"
    export CC=clang
    export CXX=clang++
    export AR=llvm-ar
    export RANLIB=llvm-ranlib
    export STRIP=llvm-strip
    export OBJDUMP=llvm-objdump
    export OBJCOPY=llvm-objcopy
    export LDFLAGS="-fuse-ld=lld"

    cat <<EOF >"android-aarch64.txt"
[binaries]
ar = '$ndk/llvm-ar'
c = ['$ndk/aarch64-linux-android$sdkver-clang']
cpp = ['$ndk/aarch64-linux-android$sdkver-clang++', '-fno-exceptions', '-fno-unwind-tables', '-fno-asynchronous-unwind-tables', '--start-no-unused-arguments', '-static-libstdc++', '--end-no-unused-arguments']
c_ld = '$ndk/ld.lld'
cpp_ld = '$ndk/ld.lld'
strip = '$ndk/llvm-strip'
pkg-config = ['env', 'PKG_CONFIG_LIBDIR=$ndk/pkg-config', '/usr/bin/pkg-config']

[host_machine]
system = 'android'
cpu_family = 'aarch64'
cpu = 'armv8'
endian = 'little'
EOF

    cat <<EOF >"native.txt"
[build_machine]
c = ['clang']
cpp = ['clang++']
ar = 'llvm-ar'
strip = 'llvm-strip'
c_ld = 'ld.lld'
cpp_ld = 'ld.lld'
system = 'linux'
cpu_family = 'x86_64'
cpu = 'x86_64'
endian = 'little'
EOF

    meson setup build-android-aarch64 \
        --cross-file "android-aarch64.txt" \
        --native-file "native.txt" \
        --prefix "$outdir" \
        -Dbuildtype=release \
        -Db_ndebug=true \
        -Db_lto=false \
        -Dstrip=true \
        -Dplatforms=android \
        -Dplatform-sdk-version="$sdkver" \
        -Dandroid-stub=true \
        -Dvideo-codecs= \
        -Dgallium-drivers= \
        -Dvulkan-drivers=freedreno \
        -Dvulkan-beta=true \
        -Dfreedreno-kmds=kgsl \
        -Dglx=disabled \
        -Degl=disabled \
        -Dgbm=disabled \
        -Dopengl=false \
        -Dgles1=disabled \
        -Dgles2=disabled \
        -Dvulkan-layers= \
        -Dandroid-libbacktrace=disabled \
        -Dlmsensors=disabled \
        -Dlibunwind=disabled \
        -Dbuild-tests=false \
        -Dtools= \
        -Dc_args="$COMMON_FLAGS" \
        -Dcpp_args="$COMMON_FLAGS"

    ninja -C build-android-aarch64 install

    if [[ ! -f "$outdir/lib/libvulkan_freedreno.so" ]]; then
        echo -e "${red} Build failed! ${nocolor}"
        exit 1
    fi

    echo "--- Extra strip for minimal size ---"
    "$ndk/llvm-strip" --strip-unneeded "$outdir/lib/libvulkan_freedreno.so"

    local so_size
    so_size="$(stat -c%s "$outdir/lib/libvulkan_freedreno.so")"
    echo "Built .so size: $((so_size / 1024)) KiB"

    local mesa_ver
    mesa_ver="$(tr -d '\n' < VERSION 2>/dev/null || echo unknown)"
    local commit
    commit="$(git rev-parse --short HEAD)"

    local flags_note="env TU_DEBUG works"
    if [[ -n "$forced_debug" ]]; then
        flags_note="baked TU_DEBUG=$forced_debug"
    fi

    pushd "$outdir/lib" >/dev/null
    cat <<EOF >"meta.json"
{
  "schemaVersion": 1,
  "name": "Turnip Gen8 $name v$BUILD_VERSION",
  "description": "Turnip Gen8 ($name) optimized stable, $flags_note. Mesa $mesa_ver, commit $commit",
  "author": "actagz2134-blip",
  "packageVersion": "1",
  "vendor": "Mesa",
  "driverVersion": "Mesa $mesa_ver",
  "minApi": 28,
  "libraryName": "libvulkan_freedreno.so"
}
EOF
    rm -f "/tmp/mainline-turnip-$name-V$BUILD_VERSION.zip"
    zip -j "/tmp/mainline-turnip-$name-V$BUILD_VERSION.zip" libvulkan_freedreno.so meta.json
    popd >/dev/null
}

run_all
