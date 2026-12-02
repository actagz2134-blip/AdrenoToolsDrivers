#!/bin/bash
set -euo pipefail

# ============================================================
# Turnip Gen8 (Adreno 830 / Snapdragon 8 Elite) - STABLE build
# Priority: stable fps, hindi risky na optimizations.
#
# Usage:
#   BUILD_VERSION=1.0 ./build_turnip_stable.sh
#
# Optional env vars:
#   MESA_REF=<commit/tag>   i-pin ang source para reproducible
#   BUILD_NOCONFORM=1       gumawa rin ng noconform variant (default: 1)
#   BUILD_COMPAT=1          gumawa rin ng compat variant (default: 0, pang-debug lang)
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
BUILD_NOCONFORM="${BUILD_NOCONFORM:-1}"
BUILD_COMPAT="${BUILD_COMPAT:-0}"

# Safe flags lang. Walang -ffast-math, walang aggressive -march.
COMMON_FLAGS="-O2 -fno-math-errno"

if [[ -z "${ANDROID_NDK_LATEST_HOME:-}" ]]; then
	echo -e "${red} - ANDROID_NDK_LATEST_HOME is not set ${nocolor}"
	exit 1
fi
ndk="$ANDROID_NDK_LATEST_HOME/toolchains/llvm/prebuilt/linux-x86_64/bin"

run_all() {
	echo "====== Begin building Stable Turnip Gen8 V$BUILD_VERSION ======"
	check_deps
	prepare_workdir

	# 1. Default / pinaka-stable
	build_lib_for_android 8elite-clean ""

	# 2. Optional: noconform (pwedeng dagdag fps, may risk ng artifacts)
	if [[ "$BUILD_NOCONFORM" == "1" ]]; then
		build_lib_for_android 8elite-noconform "noconform"
	fi

	# 3. Optional: compat (mabagal, pang-debug lang)
	if [[ "$BUILD_COMPAT" == "1" ]]; then
		build_lib_for_android 8elite-compat "sysmem,noconform,noubwc"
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
	pip install mako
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

	# Patches
	if [[ -d "$base_workdir/patches" ]]; then
		for patch in "$base_workdir"/patches/*; do
			[[ -e "$patch" ]] && apply_patch "$patch"
		done
	fi

	# Force TU_DEBUG (may verification na talagang na-apply)
	if [[ -n "$forced_debug" ]]; then
		echo "Forcing TU_DEBUG=$forced_debug ..."
		echo "--- Where TU_DEBUG is read in this source: ---"
		grep -rn "TU_DEBUG" src/freedreno/vulkan || true
		echo "----------------------------------------------"
		local files
		files="$(grep -rlE '(os_get_option|getenv)\("TU_DEBUG"\)' src/freedreno/vulkan || true)"
		if [[ -z "$files" ]]; then
			echo -e "${red} TU_DEBUG override pattern not found in this source. Skipping variant '$name'. ${nocolor}"
			echo "Check the grep output above, and share it if you want the script adjusted."
			return 0
		fi
		for f in $files; do
			sed -i -E "s/(os_get_option|getenv)\(\"TU_DEBUG\"\)/\"$forced_debug\"/g" "$f"
		done
		if grep -rqE '(os_get_option|getenv)\("TU_DEBUG"\)' src/freedreno/vulkan; then
			echo -e "${red} Some TU_DEBUG reads were not replaced. Skipping variant '$name'. ${nocolor}"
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
		-Dvideo-codecs= \
		-Dplatform-sdk-version="$sdkver" \
		-Dandroid-stub=true \
		-Dgallium-drivers= \
		-Dvulkan-drivers=freedreno \
		-Dvulkan-beta=true \
		-Dfreedreno-kmds=kgsl \
		-Degl=disabled \
		-Dandroid-libbacktrace=disabled \
		-Dc_args="$COMMON_FLAGS" \
		-Dcpp_args="$COMMON_FLAGS"

	ninja -C build-android-aarch64 install

	if [[ ! -f "$outdir/lib/libvulkan_freedreno.so" ]]; then
		echo -e "${red} Build failed! ${nocolor}"
		exit 1
	fi

	# Kunin ang totoong Mesa version imbes na hardcoded
	local mesa_ver
	mesa_ver="$(tr -d '\n' < VERSION 2>/dev/null || echo unknown)"
	local commit
	commit="$(git rev-parse --short HEAD)"

	pushd "$outdir/lib" >/dev/null
	cat <<EOF >"meta.json"
{
  "schemaVersion": 1,
  "name": "Turnip Gen8 $name v$BUILD_VERSION",
  "description": "Turnip Gen8 ($name) stable build. Mesa $mesa_ver, commit $commit",
  "author": "actagz2134-blip",
  "packageVersion": "1",
  "vendor": "Mesa",
  "driverVersion": "Mesa $mesa_ver",
  "minApi": 28,
  "libraryName": "libvulkan_freedreno.so"
}
EOF
	zip -j "/tmp/mainline-turnip-$name-V$BUILD_VERSION.zip" libvulkan_freedreno.so meta.json
	popd >/dev/null
}

run_all
