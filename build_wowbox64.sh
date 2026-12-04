#!/bin/bash
set -euo pipefail

# ============================================================
# WOWBox64 (wowbox64.dll) — SNAPDRAGON 8 ELITE OPTIMIZED WCP
# Tugma sa Turnip Gen8 & VKD3D ARM64EC build architecture
# ============================================================

green='\033[0;32m'
yellow='\033[1;33m'
red='\033[0;31m'
nocolor='\033[0m'

deps="git cmake ninja python3 zstd tar curl"
base_workdir="$(pwd)"
workdir="$base_workdir/wowbox64_workdir"
box64src="https://github.com"
srcfolder="box64"

# Variables (Pwede i-override sa GitHub Actions env)
BOX64_REF="${BOX64_REF:-v0.4.4}"
CUSTOM_LABEL="${CUSTOM_LABEL:-8elite}"

# Safe Snapdragon 8 Elite (ARMv8.2+ FP16/DotProd) flags para sa Windows PE DLL
# Walang LTO, walang -ffast-math para zero Dynarec floating-point bugs
COMMON_FLAGS="-march=armv8.2-a+dotprod+fp16 -O3 -DNDEBUG -fno-math-errno -fno-strict-aliasing -fomit-frame-pointer -pipe"
COMMON_LDFLAGS="-Wl,-O3,--gc-sections"

run_all() {
    echo -e "${green}====== Begin building Optimized WOWBox64 ($BOX64_REF-$CUSTOM_LABEL) ======${nocolor}"
    check_deps
    setup_llvm_mingw
    prepare_workdir

    build_wowbox64_wcp

    echo -e "${green}====== Done! Output WCP: /tmp/WOWBox64-*.wcp ======${nocolor}"
}

check_deps() {
    for dep in $deps; do
        if ! command -v "$dep" >/dev/null 2>&1; then
            echo -e "${red} - $dep not found ${nocolor}"
            exit 1
        fi
    done
}

setup_llvm_mingw() {
    mkdir -p "$workdir/llvm-mingw"
    if [[ ! -f "$workdir/llvm-mingw/bin/aarch64-w64-mingw32-gcc" ]]; then
        echo -e "${yellow}Downloading latest LLVM-MinGW for WOW64 Windows DLL...${nocolor}"
        gh release download --repo mstorsjo/llvm-mingw --pattern "*ucrt-ubuntu-*-x86_64.tar.xz" -D "$workdir"
        tar -xf "$workdir"/*ucrt-ubuntu-*-x86_64.tar.xz -C "$workdir/llvm-mingw" --strip-components=1
        rm -f "$workdir"/*.tar.xz
    fi
    export PATH="$workdir/llvm-mingw/bin:$PATH"
}

prepare_workdir() {
    mkdir -p "$workdir"
    cd "$workdir"
    if [[ ! -d "$srcfolder" ]]; then
        gh repo clone ptitSeb/box64 "$srcfolder"
    fi
    cd "$srcfolder"
    git fetch --all --tags
}

build_wowbox64_wcp() {
    local pkgdir="/tmp/wowbox64-pkg"

    cd "$workdir/$srcfolder"
    git reset --hard
    git clean -fd
    git checkout --force "$BOX64_REF"

    local commit
    commit="$(git rev-parse --short HEAD)"
    local base_ver="${BOX64_REF#v}"
    local build_version

    if [[ "$BOX64_REF" == "main" ]]; then
        build_version="nightly-${commit}-${CUSTOM_LABEL}"
    else
        build_version="${base_ver}-${CUSTOM_LABEL}"
    fi

    echo -e "${green}==== Building WOWBox64 ($build_version / commit: $commit) ====${nocolor}"
    rm -rf build "$pkgdir"

    # CMake Toolchain para sa Windows ARM64 (wowbox64.dll)
    cat <<EOF >"toolchain-wowbox64.cmake"
set(CMAKE_SYSTEM_NAME Windows)
set(CMAKE_SYSTEM_PROCESSOR aarch64)
set(CMAKE_C_COMPILER aarch64-w64-mingw32-gcc)
set(CMAKE_CXX_COMPILER aarch64-w64-mingw32-g++)
set(CMAKE_AR aarch64-w64-mingw32-ar)
set(CMAKE_RANLIB aarch64-w64-mingw32-ranlib)
set(CMAKE_C_FLAGS_INIT "${COMMON_FLAGS}")
set(CMAKE_CXX_FLAGS_INIT "${COMMON_FLAGS}")
set(CMAKE_SHARED_LINKER_FLAGS_INIT "${COMMON_LDFLAGS}")
EOF

    cmake -B build -G Ninja \
        -DCMAKE_TOOLCHAIN_FILE="$PWD/toolchain-wowbox64.cmake" \
        -DCMAKE_BUILD_TYPE=Release \
        -DARM_DYNAREC=ON \
        -DWOW64=ON \
        -DBAD_SIGNAL=ON \
        -DSAVE_MEM=OFF \
        -DNOALIGN=ON

    ninja -C build -j"$(nproc)"

    local dll_path
    dll_path="$(find build -name "wowbox64.dll" | head -n 1)"
    if [[ -z "$dll_path" || ! -f "$dll_path" ]]; then
        echo -e "${red} Build failed! wowbox64.dll not found. ${nocolor}"
        exit 1
    fi

    echo "--- Stripping wowbox64.dll for minimal size & fast load ---"
    mkdir -p "$pkgdir/system32"
    cp "$dll_path" "$pkgdir/system32/wowbox64.dll"
    aarch64-w64-mingw32-strip --strip-unneeded "$pkgdir/system32/wowbox64.dll"

    local dll_size
    dll_size="$(stat -c%s "$pkgdir/system32/wowbox64.dll")"
    echo "Built wowbox64.dll size: $((dll_size / 1024)) KiB"

    echo "--- Packaging into .wcp ---"
    cat <<EOF >"$pkgdir/profile.json"
{
  "type": "WOWBox64",
  "versionName": "${build_version}",
  "versionCode": 1,
  "description": "WOWBox64 ${build_version} Snapdragon 8 Elite Optimized (${commit})",
  "files": []
}
EOF

    pushd "$pkgdir" >/dev/null
    tar -cf - system32 profile.json | zstd -19 -o "/tmp/WOWBox64-${build_version}.wcp"
    popd >/dev/null

    local wcp_size
    wcp_size="$(stat -c%s "/tmp/WOWBox64-${build_version}.wcp")"
    echo -e "${green}Built .wcp size: $((wcp_size / 1024)) KiB -> /tmp/WOWBox64-${build_version}.wcp${nocolor}"
}

run_all
