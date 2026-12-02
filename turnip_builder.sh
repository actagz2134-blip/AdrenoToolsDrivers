#!/bin/bash -e

green='\033[0;32m'
red='\033[0;31m'
nocolor='\033[0m'

: "${BUILD_VERSION:=8elite-r3}"
: "${ANDROID_NDK_LATEST_HOME:?ANDROID_NDK_LATEST_HOME is not set}"

deps="git meson ninja patchelf unzip curl pip flex bison zip glslangValidator python3"
workdir="$(pwd)/turnip_workdir"
ndk="$ANDROID_NDK_LATEST_HOME/toolchains/llvm/prebuilt/linux-x86_64/bin"
sdkver="35"
gh_host="https://github.com"
gh_repo="whitebelyash/mesa-unified"
mesasrc="$gh_host/$gh_repo"
srcfolder="mesa"
branch="turnip/gen8"

# Oryon CPU (Snapdragon 8 Elite) full instruction set + fast vectorization
arch_march="armv8.6-a+dotprod+fp16+rcpc+i8mm+bf16"
opt_flags="-O3 -march=$arch_march -fno-semantic-interposition -fomit-frame-pointer"
link_flags="-fuse-ld=lld -Wl,--gc-sections -Wl,--icf=safe -Wl,-O3"

run_all(){
	echo "====== Building Snapdragon 8 Elite Turnip Drivers [$BUILD_VERSION] ======"
	check_deps
	prepare_workdir

	build_lib_for_android "8elite-clean" ""
	build_lib_for_android "8elite-noconform" "noconform"
	build_lib_for_android "8elite-compat" "sysmem,noconform,noubwc"

	echo -e "${green}====== Completed all Snapdragon 8 Elite builds! ======${nocolor}"
	ls -lh /tmp/mainline-turnip-8elite-*-V"$BUILD_VERSION".zip
}

check_deps(){
	for deps_chk in $deps; do
		if ! command -v "$deps_chk" >/dev/null 2>&1; then
			echo -e "${red} - $deps_chk not found ${nocolor}" && exit 1
		fi
	done

	if [ ! -d "$ndk" ] || [ ! -x "$ndk/aarch64-linux-android$sdkver-clang" ]; then
		echo -e "${red} - NDK clang for API $sdkver not found at: $ndk ${nocolor}" && exit 1
	fi

	if ! python3 -c "import mako" >/dev/null 2>&1; then
		pip install --break-system-packages mako 2>/dev/null || pip install mako
	fi
}

prepare_workdir(){
	mkdir -p "$workdir" && cd "$workdir"
	if [ ! -d "$workdir/$srcfolder/.git" ]; then
		git init "$srcfolder"
		cd "$workdir/$srcfolder"
		git remote add origin "$mesasrc"
	else
		cd "$workdir/$srcfolder"
	fi
}

inject_tu_debug(){
	local flags="$1"

	python3 - "$flags" <<'PY'
import pathlib, sys

flags = sys.argv[1]
candidates = [
    pathlib.Path("src/freedreno/vulkan/tu_util.cc"),
    pathlib.Path("src/freedreno/vulkan/tu_util.c"),
]
target_file = next((p for p in candidates if p.exists()), None)
if target_file is None:
    sys.exit("tu_util source file not found")

content = target_file.read_text()
anchor = "tu_debug_flags = parse_debug_string"
if anchor not in content:
    sys.exit(f"Anchor '{anchor}' not found in {target_file}")

if "#include <stdlib.h>" not in content:
    content = "#include <stdlib.h>\n" + content

# Palakihin ang shader cache limit sa 2GB para iwas shader stutter sa open-world games
env_lines = ['setenv("MESA_SHADER_CACHE_MAX_SIZE", "2G", 0);']
if flags:
    env_lines.append(f'setenv("TU_DEBUG", "{flags}", 0);')

injection = "\n\t".join(env_lines) + f"\n\t{anchor}"
content = content.replace(anchor, injection, 1)
target_file.write_text(content)
print(f"Injected env settings (TU_DEBUG='{flags or 'default'}') into {target_file}")
PY
}

build_lib_for_android(){
	local variant="$1"
	local debug_flags="$2"
	local out_prefix="/tmp/turnip-$variant"
	local out_zip="/tmp/mainline-turnip-$variant-V$BUILD_VERSION.zip"

	echo "==== Building $variant on branch '$branch' ===="
	cd "$workdir/$srcfolder"
	git fetch --depth=1 origin "$branch"
	git checkout --force FETCH_HEAD
	git clean -fd
	rm -rf build-android-aarch64 "$out_prefix" "$out_zip"

	inject_tu_debug "$debug_flags"

	if [ -f "./src/freedreno/vulkan/tu_version.h" ]; then
		echo "#define TUGEN8_DRV_VERSION \"v$BUILD_VERSION\"" > ./src/freedreno/vulkan/tu_version.h
	fi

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
	export LDFLAGS="$link_flags"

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
		--prefix "$out_prefix" \
		-Dbuildtype=release \
		-Db_ndebug=true \
		-Db_lto=true \
		-Db_lto_mode=thin \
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
		-Dc_args="$opt_flags" \
		-Dcpp_args="$opt_flags" \
		-Dc_link_args="$link_flags" \
		-Dcpp_link_args="$link_flags"

	ninja -C build-android-aarch64 install

	if [ ! -f "$out_prefix/lib/libvulkan_freedreno.so" ]; then
		echo -e "${red} Build failed for $variant! ${nocolor}" && exit 1
	fi

	# Extra strip para mas maliit at mas mabilis ma-load sa memory
	"$ndk/llvm-strip" --strip-unneeded "$out_prefix/lib/libvulkan_freedreno.so"

	(
		cd "$out_prefix/lib"
		cat <<EOF >"meta.json"
{
  "schemaVersion": 1,
  "name": "Turnip $variant (V$BUILD_VERSION)",
  "description": "Snapdragon 8 Elite Turnip Driver ($variant)",
  "author": "actagz2134-blip",
  "packageVersion": "1",
  "vendor": "Mesa",
  "driverVersion": "Vulkan 1.4.335",
  "minApi": 28,
  "libraryName": "libvulkan_freedreno.so"
}
EOF
		zip -j "$out_zip" libvulkan_freedreno.so meta.json
	)

	rm -rf build-android-aarch64
}

run_all
