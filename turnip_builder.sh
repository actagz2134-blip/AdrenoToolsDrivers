#!/bin/bash -e

green='\033[0;32m'
red='\033[0;31m'
nocolor='\033[0m'
deps="git meson ninja patchelf unzip curl pip flex bison zip glslang glslangValidator"
workdir="$(pwd)/turnip_workdir"
base_workdir="$(pwd)"
ndk="$ANDROID_NDK_LATEST_HOME/toolchains/llvm/prebuilt/linux-x86_64/bin"
sdkver="35"
gh_host="https://github.com"
gh_repo="whitebelyash/mesa-unified"
mesasrc="$gh_host/$gh_repo"
srcfolder="mesa"

run_all(){
	echo "====== Begin building GTA V APK Explosion & City Fix V$BUILD_VERSION! ======"
	check_deps
	prepare_workdir
	build_lib_for_android turnip/gen8 turnip "" ""
	build_lib_for_android turnip/gen8 turnip-sync "apply" "noconform"
	# 1. APK EXPLOSION + CITY FIX: Gamit ang dating filename para ma-upload sa Release
	build_lib_for_android turnip/gen8 turnip-8elite-perf "apply" "sysmem,noconform,nomultisample,noearlyz"
	# 2. BACKUP (City + noubwc):
	build_lib_for_android turnip/gen8 turnip-8elite-safe "apply" "sysmem,noconform,noubwc"
}


check_deps(){
	for deps_chk in $deps; do
		if ! command -v "$deps_chk" >/dev/null 2>&1; then
			echo -e "$red - $deps_chk not found $nocolor" && exit 1
		fi
	done
	pip install mako
}

prepare_workdir(){
	mkdir -p "$workdir" && cd "$_"
	git clone "$mesasrc" --depth=1 --no-single-branch "$srcfolder"
	cd "$srcfolder"
}

apply_patch() {
	echo "Applying patch $1"
	git apply --check "$1" && git apply "$1"
}

build_lib_for_android(){
	echo "==== Building Mesa on $1 branch ($2) ===="
	git reset --hard
	git checkout --force "origin/$1"
	rm -rf build-android-aarch64

	if [[ "$3" == "apply" ]]; then
		for patch in "$base_workdir"/patches/*; do
			if [ -f "$patch" ]; then
				apply_patch "$patch"
			fi
		done
	fi

	if [[ -n "$4" ]]; then
		echo "Forcing TU_DEBUG=$4..."
		sed -i "s/os_get_option(\"TU_DEBUG\")/\"$4\"/g" src/freedreno/vulkan/tu_device.cc || true
		sed -i "s/debug_get_option(\"TU_DEBUG\"/\"$4\"/g" src/freedreno/vulkan/tu_device.cc || true
	fi

	# Pabilisin ang shader cache at bawasan ang precision overhead sa fragment shaders
	sed -i "s/ir3_shader_debug = 0/ir3_shader_debug = IR3_DBG_OPTMSGS/g" src/freedreno/ir3/ir3_compiler.c || true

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
		--prefix "/tmp/turnip-$2" \
		-Dbuildtype=release \
		-Db_ndebug=true \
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
		-Dc_args="-O3 -march=armv8.6-a+dotprod+fp16+rcpc -ffast-math -funsafe-math-optimizations -ffinite-math-only -fno-math-errno" \
		-Dcpp_args="-O3 -march=armv8.6-a+dotprod+fp16+rcpc -ffast-math -funsafe-math-optimizations -ffinite-math-only -fno-math-errno"

	ninja -C build-android-aarch64 install

	if ! [ -a "/tmp/turnip-$2/lib/libvulkan_freedreno.so" ]; then
		echo -e "$red Build failed! $nocolor" && exit 1
	fi

	cd "/tmp/turnip-$2/lib"
	cat <<EOF >"meta.json"
{
  "schemaVersion": 1,
  "name": "GTA-V APK $2 v$BUILD_VERSION",
  "description": "Turnip Gen8 ($2) Explosion & City Fix",
  "author": "actagz2134-blip",
  "packageVersion": "1",
  "vendor": "Mesa",
  "driverVersion": "Vulkan 1.4.335",
  "minApi": 28,
  "libraryName": "libvulkan_freedreno.so"
}
EOF
	zip "/tmp/mainline-$2-V$BUILD_VERSION.zip" libvulkan_freedreno.so meta.json
	cd -
}

run_all
