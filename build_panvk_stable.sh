#!/usr/bin/env bash
# build_panvk_stable.sh
# Cross-compile Mesa PanVK (Mali) for Android aarch64 and package as an
# AdrenoTools-style driver ZIP. Meant to run from the repo root in GitHub Actions.
set -Eeuo pipefail

# ----------------------------- Config ---------------------------------------
BUILD_VERSION="${BUILD_VERSION:-1.0}"
BUILD_PROFILE="${BUILD_PROFILE:-g610-v10-csf}"

# PALITAN kung gumagamit ka ng kbase fork (halimbawa: URL ng fork mo).
# Pwede ring i-set bilang env sa workflow: MESA_REPO / MESA_REF
MESA_REPO="${MESA_REPO:-https://gitlab.freedesktop.org/mesa/mesa.git}"
# Mas stable kung naka-pin sa tag/branch (halimbawa: mesa-25.2.0) kaysa "main"
MESA_REF="${MESA_REF:-main}"

NDK_VERSION="r27c"
NDK_URL="https://dl.google.com/android/repository/android-ndk-${NDK_VERSION}-linux.zip"
API_LEVEL="29"          # target API para sa clang
SDK_VERSION="34"        # -Dplatform-sdk-version

ROOT="$(pwd)"
WORKDIR="${ROOT}/panvk_stable_workdir"
SRC="${WORKDIR}/panvk-kbase-android"
BUILD="${SRC}/build/android-bionic"
HOST_BUILD="${WORKDIR}/host-build"
HOST_PREFIX="${WORKDIR}/host-tools"
NDK_DIR="${WORKDIR}/android-ndk-${NDK_VERSION}"
OUT="${ROOT}/out"
PKG="${WORKDIR}/pkg"

mkdir -p "$WORKDIR" "$OUT"
rm -f "${WORKDIR}/host-ninja.log" "${WORKDIR}/cross-ninja.log"

# ----------------------- Error handler (print logs) -------------------------
on_error() {
  local code=$?
  echo
  echo "############ BUILD FAILED (exit ${code}) ############"
  for LOG in "${HOST_BUILD}/meson-logs/meson-log.txt" "${BUILD}/meson-logs/meson-log.txt"; do
    if [ -f "$LOG" ]; then
      echo
      echo "=== meson errors: $LOG ==="
      grep -n -E "ERROR|Unknown option|not found or not executable" "$LOG" | tail -n 8 || true
    fi
  done
  # Pinaka-mahalaga: ninja failure, sa pinakadulo para madaling makita
  for NLOG in "${WORKDIR}/host-ninja.log" "${WORKDIR}/cross-ninja.log"; do
    if [ -f "$NLOG" ]; then
      echo
      echo "=================== NINJA FAILURE: $NLOG ==================="
      if grep -q "FAILED:" "$NLOG"; then
        echo "--- failed target / command (pinaikli) ---"
        grep -m1 -A1 "FAILED:" "$NLOG" | cut -c1-220 || true
        echo "--- -I flags ng failing command ---"
        grep -m1 -A1 "FAILED:" "$NLOG" | tail -n1 | grep -o ' -I[^ ]*' | grep -E 'drm|include' | head -n 8 || echo "(walang drm -I flag)"
        echo "--- compiler output (ang totoong error) ---"
        awk '/FAILED:/{f=1;n=0} f{n++; if(n>2) print} /^\[[0-9]+\/[0-9]+\]/{if(f&&n>2) exit}' "$NLOG" \
          | grep -v "^\[" | cut -c1-200 | head -n 30 || true
      else
        tail -n 25 "$NLOG" | cut -c1-300 || true
      fi
    fi
  done
  exit "$code"
}
trap on_error ERR

# Diagnostic: kung biglang huminto nang walang mensahe, ipapakita kung anong command ang huli
PREV_CMD=""; LAST_CMD=""
trap 'PREV_CMD="$LAST_CMD"; LAST_CMD="$BASH_COMMAND"' DEBUG
trap 'echo "[script exit rc=$?] huling command: ${PREV_CMD}"' EXIT

# ----------------------------- Helpers --------------------------------------
# Tingnan kung may option ang meson sa Mesa na ito (iwas "Unknown option")
has_opt() {
  grep -qE "^[[:space:]]*(option\([[:space:]]*)?'$1'[[:space:]]*," \
    "${SRC}/meson.options" "${SRC}/meson_options.txt" 2>/dev/null
}
add_opt() { # add_opt <array-name> <option> <value>
  local -n arr="$1"
  if has_opt "$2"; then
    arr+=("-D$2=$3")
  else
    echo "[skip] option '$2' wala sa Mesa na ito"
  fi
}

# ------------------------------ 1. NDK --------------------------------------
echo "==== [1/6] Android NDK ${NDK_VERSION} ===="
if [ ! -d "$NDK_DIR" ]; then
  wget -q --show-progress -O "${WORKDIR}/ndk.zip" "$NDK_URL"
  unzip -q "${WORKDIR}/ndk.zip" -d "$WORKDIR"
  rm -f "${WORKDIR}/ndk.zip"
fi
TC="${NDK_DIR}/toolchains/llvm/prebuilt/linux-x86_64"
[ -x "${TC}/bin/aarch64-linux-android${API_LEVEL}-clang" ] || { echo "NDK toolchain missing"; exit 1; }

# ------------------------------ 1b. Rust ------------------------------------
# Bagong Mesa ay humihingi ng rustc + bindgen (cross: aarch64-linux-android)
echo "==== [1b/6] Rust toolchain ===="
export RUSTUP_HOME="${WORKDIR}/rustup"
export CARGO_HOME="${WORKDIR}/cargo"
export PATH="${CARGO_HOME}/bin:${PATH}"
if [ ! -x "${CARGO_HOME}/bin/rustc" ]; then
  curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs | \
    sh -s -- -y --profile minimal --default-toolchain stable --no-modify-path
fi
rustup target add aarch64-linux-android
if ! command -v bindgen >/dev/null 2>&1; then
  cargo install --locked bindgen-cli
fi
export LIBCLANG_PATH="/usr/lib/llvm-20/lib"
rustc --version
bindgen --version

# ------------------------------ 2. Mesa source ------------------------------
echo "==== [2/6] Mesa source (${MESA_REPO} @ ${MESA_REF}) ===="
if [ -d "${SRC}/.git" ]; then
  git -C "$SRC" fetch --depth 1 origin "$MESA_REF"
  git -C "$SRC" reset --hard FETCH_HEAD
else
  rm -rf "$SRC"
  git clone --depth 1 --branch "$MESA_REF" "$MESA_REPO" "$SRC"
fi
echo "Mesa commit: $(git -C "$SRC" rev-parse --short HEAD)"
MESA_VER="$(cat "${SRC}/VERSION" 2>/dev/null || echo unknown)"
echo "Mesa version: ${MESA_VER}"

# ------------------------------ 3. Host tools -------------------------------
# mesa_clc / precomp compiler ay tumatakbo sa host habang nagko-cross-compile.
echo "==== [3/6] Host tools (mesa_clc) ===="
HOST_OPTS=(--prefix "$HOST_PREFIX" -Dbuildtype=release)
add_opt HOST_OPTS platforms ""
add_opt HOST_OPTS glx disabled
add_opt HOST_OPTS egl disabled
add_opt HOST_OPTS gbm disabled
add_opt HOST_OPTS opengl false
add_opt HOST_OPTS gles1 disabled
add_opt HOST_OPTS gles2 disabled
add_opt HOST_OPTS gallium-drivers ""
# panfrost_compile (host tool): sa bagong Mesa ay galing sa -Dtools=panfrost;
# kung walang ganoong choice, i-enable ang panfrost vulkan sa host.
if grep -A12 "'tools'" "${SRC}/meson.options" "${SRC}/meson_options.txt" 2>/dev/null | grep -q "'panfrost'"; then
  add_opt HOST_OPTS tools panfrost
  add_opt HOST_OPTS vulkan-drivers ""
else
  add_opt HOST_OPTS vulkan-drivers panfrost
fi
add_opt HOST_OPTS vulkan-layers ""
add_opt HOST_OPTS llvm enabled
add_opt HOST_OPTS valgrind disabled
add_opt HOST_OPTS libunwind disabled
add_opt HOST_OPTS lmsensors disabled
add_opt HOST_OPTS build-tests false
add_opt HOST_OPTS mesa-clc enabled
add_opt HOST_OPTS install-mesa-clc true
add_opt HOST_OPTS precomp-compiler enabled
add_opt HOST_OPTS install-precomp-compiler true

# Pilitin ang LLVM/clang 20 (default sa Ubuntu 24.04 ay 18 -> header mismatch)
SHIM="${WORKDIR}/llvm20-shim"
rm -rf "$SHIM"; mkdir -p "$SHIM"
for T in clang clang++ clang-cpp llvm-config llvm-spirv llvm-as llvm-dis opt llc \
         llvm-link llvm-ar llvm-nm llvm-strip llvm-objcopy; do
  if   [ -x "/usr/lib/llvm-20/bin/${T}" ]; then ln -sf "/usr/lib/llvm-20/bin/${T}" "${SHIM}/${T}"
  elif command -v "${T}-20" >/dev/null 2>&1; then ln -sf "$(command -v "${T}-20")" "${SHIM}/${T}"
  fi
done
export PATH="${SHIM}:${PATH}"
echo "clang  : $(clang --version | head -n1)"
echo "resdir : $(clang -print-resource-dir)"
echo "llvm   : $(llvm-config --version)"
case "$(clang -print-resource-dir)" in
  *llvm-20*|*/clang/20*) ;;
  *) echo "WARNING: clang resource dir hindi 20!";;
esac

NATIVE_FILE="${WORKDIR}/native.ini"
cat > "$NATIVE_FILE" <<EOF
[binaries]
llvm-config = '${SHIM}/llvm-config'
clang = '${SHIM}/clang'
llvm-spirv = '${SHIM}/llvm-spirv'
EOF

NEED_HOST=0
has_opt mesa-clc && NEED_HOST=1
if [ "$NEED_HOST" = "1" ]; then
  rm -rf "$HOST_BUILD" "$HOST_PREFIX"
  (
    cd "$SRC"
    CC=clang-20 CXX=clang++-20 \
      meson setup "$HOST_BUILD" "${HOST_OPTS[@]}" --native-file "$NATIVE_FILE"
    ninja -C "$HOST_BUILD" install 2>&1 | tee "${WORKDIR}/host-ninja.log"
  )
  mkdir -p "${HOST_PREFIX}/bin"
  # Kung hindi na-install ang mga host tool, kunin mula sa build dir
  for T in mesa_clc panfrost_compile vtn_bindgen2 mesa_clc_precomp; do
    if [ ! -x "${HOST_PREFIX}/bin/${T}" ]; then
      F="$(find "$HOST_BUILD" -type f -name "$T" -perm -u+x 2>/dev/null | head -n 1 || true)"
      if [ -n "$F" ]; then
        cp -v "$F" "${HOST_PREFIX}/bin/${T}"
      else
        echo "[info] ${T} hindi nahanap (okay lang kung hindi kailangan)"
      fi
    fi
  done
  echo "[host build done]"
  export PATH="${HOST_PREFIX}/bin:${PATH}"
  echo "Host tools:"; ls -l "${HOST_PREFIX}/bin" || true
  which mesa_clc || true
  which panfrost_compile || echo "WARNING: panfrost_compile wala pa rin"
  echo "--- src/panfrost/clc/meson.build (head) ---"
  sed -n '1,40p' "${SRC}/src/panfrost/clc/meson.build" || true
fi

# ------------------------------ 3b. SPIRV-Tools (Android aarch64) -----------
# Ang host (x86) SPIRV-Tools ay hindi magagamit sa cross build, kaya i-build para sa Android.
echo "==== [3b/6] SPIRV-Tools para sa Android ===="
SPV_TAG="${SPV_TAG:-vulkan-sdk-1.3.296.0}"
SPV_PREFIX="${WORKDIR}/spirv-android-prefix"
if [ ! -f "${SPV_PREFIX}/lib/pkgconfig/SPIRV-Tools.pc" ]; then
  SPV_SRC="${WORKDIR}/spirv-tools-src"
  rm -rf "$SPV_SRC" "${WORKDIR}/spirv-tools-build" "$SPV_PREFIX"
  git clone --depth 1 --branch "$SPV_TAG" https://github.com/KhronosGroup/SPIRV-Tools.git "$SPV_SRC" \
    || git clone --depth 1 https://github.com/KhronosGroup/SPIRV-Tools.git "$SPV_SRC"
  git clone --depth 1 --branch "$SPV_TAG" https://github.com/KhronosGroup/SPIRV-Headers.git "${SPV_SRC}/external/spirv-headers" \
    || git clone --depth 1 https://github.com/KhronosGroup/SPIRV-Headers.git "${SPV_SRC}/external/spirv-headers"
  cmake -S "$SPV_SRC" -B "${WORKDIR}/spirv-tools-build" -G Ninja \
    -DCMAKE_TOOLCHAIN_FILE="${NDK_DIR}/build/cmake/android.toolchain.cmake" \
    -DANDROID_ABI=arm64-v8a -DANDROID_PLATFORM="android-${API_LEVEL}" \
    -DCMAKE_BUILD_TYPE=Release -DCMAKE_INSTALL_PREFIX="$SPV_PREFIX" \
    -DSPIRV_SKIP_EXECUTABLES=ON -DSPIRV_SKIP_TESTS=ON -DSPIRV_WERROR=OFF \
    -DSPIRV_TOOLS_BUILD_STATIC=ON -DBUILD_SHARED_LIBS=OFF
  cmake --build "${WORKDIR}/spirv-tools-build" -j"$(nproc)"
  cmake --install "${WORKDIR}/spirv-tools-build"
fi
ls "${SPV_PREFIX}/lib/pkgconfig" || true

# ------------------------------ 4. Cross file -------------------------------
echo "==== [4/6] Cross file ===="
CCACHE_PREFIX=""
if command -v ccache >/dev/null 2>&1; then CCACHE_PREFIX="'ccache', "; fi

CROSS_FILE="${WORKDIR}/android-aarch64.ini"
cat > "$CROSS_FILE" <<EOF
[binaries]
c = [${CCACHE_PREFIX}'${TC}/bin/aarch64-linux-android${API_LEVEL}-clang']
cpp = [${CCACHE_PREFIX}'${TC}/bin/aarch64-linux-android${API_LEVEL}-clang++']
ar = '${TC}/bin/llvm-ar'
strip = '${TC}/bin/llvm-strip'
ranlib = '${TC}/bin/llvm-ranlib'
nm = '${TC}/bin/llvm-nm'
objcopy = '${TC}/bin/llvm-objcopy'
c_ld = 'lld'
cpp_ld = 'lld'
rust = ['${CARGO_HOME}/bin/rustc', '--target', 'aarch64-linux-android']
rust_ld = '${TC}/bin/aarch64-linux-android${API_LEVEL}-clang'
bindgen = '${CARGO_HOME}/bin/bindgen'
pkg-config = '/usr/bin/pkg-config'

[host_machine]
system = 'android'
cpu_family = 'aarch64'
cpu = 'armv8'
endian = 'little'

[built-in options]
c_args = ['-O2', '-fno-semantic-interposition']
cpp_args = ['-O2', '-fno-semantic-interposition']
cpp_link_args = ['-static-libstdc++']
pkg_config_libdir = ['${SPV_PREFIX}/lib/pkgconfig']

[properties]
needs_exe_wrapper = true
EOF

# ------------------------------ 5. Build ------------------------------------
echo "==== [5/6] Meson setup + ninja (PanVK, profile: ${BUILD_PROFILE}) ===="
OPTS=(--cross-file "$CROSS_FILE" --native-file "$NATIVE_FILE" -Dbuildtype=release -Db_ndebug=true)
add_opt OPTS platforms android
add_opt OPTS platform-sdk-version "$SDK_VERSION"
add_opt OPTS android-stub true
add_opt OPTS android-libbacktrace disabled
add_opt OPTS vulkan-drivers panfrost
add_opt OPTS gallium-drivers ""
add_opt OPTS vulkan-layers ""
add_opt OPTS glx disabled
add_opt OPTS egl disabled
add_opt OPTS gbm disabled
add_opt OPTS opengl false
add_opt OPTS gles1 disabled
add_opt OPTS gles2 disabled
add_opt OPTS xlib-lease disabled
add_opt OPTS llvm disabled
add_opt OPTS valgrind disabled
add_opt OPTS libunwind disabled
add_opt OPTS lmsensors disabled
add_opt OPTS zstd disabled
add_opt OPTS build-tests false
add_opt OPTS tools ""
if [ "$NEED_HOST" = "1" ]; then
  add_opt OPTS mesa-clc system
  add_opt OPTS precomp-compiler system
fi

# bindgen (libclang) ay dapat gumamit ng Android sysroot, hindi ng host glibc headers
export BINDGEN_EXTRA_CLANG_ARGS="--target=aarch64-linux-android${API_LEVEL} --sysroot=${TC}/sysroot"
export BINDGEN_EXTRA_CLANG_ARGS_aarch64_linux_android="$BINDGEN_EXTRA_CLANG_ARGS"
echo "BINDGEN_EXTRA_CLANG_ARGS=${BINDGEN_EXTRA_CLANG_ARGS}"

rm -rf "$BUILD"
(
  cd "$SRC"
  meson setup "$BUILD" "${OPTS[@]}" \
    --force-fallback-for=expat,libdrm,zlib \
    --wrap-mode=default

  # Workaround: hindi naipapasa ng src/util ang include path ng libdrm subproject
  # Mga header ng libdrm (arch-independent) mula sa host libdrm-dev
  DRMINC="${WORKDIR}/drm-include"
  rm -rf "$DRMINC"; mkdir -p "$DRMINC"
  cp -f /usr/include/xf86drm.h /usr/include/xf86drmMode.h "$DRMINC"/ 2>/dev/null || true
  cp -f /usr/include/libdrm/*.h "$DRMINC"/ 2>/dev/null || true
  echo "drm headers sa ${DRMINC}: $(ls "$DRMINC" | wc -l) files"
  [ -f "${DRMINC}/xf86drm.h" ] || { echo "ERROR: xf86drm.h wala sa host (install libdrm-dev)"; exit 1; }

  # Tandaan: sa meson CLI, ang c_args ay hinihiwalay ng ESPASYO (hindi kuwit)
  EXTRA="-I${DRMINC}"
  LIBDRM_DIR="$(find "${SRC}/subprojects" -maxdepth 1 -type d -name 'libdrm-*' 2>/dev/null | head -n 1)"
  if [ -n "$LIBDRM_DIR" ]; then
    echo "libdrm subproject: $LIBDRM_DIR"
    EXTRA="${EXTRA} -I${LIBDRM_DIR}"
  fi
  meson configure "$BUILD" \
    "-Dc_args=-O2 -fno-semantic-interposition ${EXTRA}" \
    "-Dcpp_args=-O2 -fno-semantic-interposition ${EXTRA}"
  echo "c_args ngayon:"; meson configure "$BUILD" 2>/dev/null | grep -E "^ *c_args" || true

  ninja -C "$BUILD" -j"$(nproc)" 2>&1 | tee "${WORKDIR}/cross-ninja.log"
)

# ------------------------------ 6. Package ----------------------------------
echo "==== [6/6] Package ===="
SO="$(find "$BUILD" -type f -name 'libvulkan_panfrost.so' | head -n 1)"
[ -n "$SO" ] || { echo "libvulkan_panfrost.so hindi nahanap"; find "$BUILD" -name '*.so' | head; exit 1; }

LIB_NAME="vulkan.panvk.so"
rm -rf "$PKG"
mkdir -p "$PKG"
cp "$SO" "${PKG}/${LIB_NAME}"
"${TC}/bin/llvm-strip" --strip-unneeded "${PKG}/${LIB_NAME}"
patchelf --set-soname "$LIB_NAME" "${PKG}/${LIB_NAME}"

cat > "${PKG}/meta.json" <<EOF
{
  "schemaVersion": 1,
  "name": "Mali PanVK ${BUILD_VERSION} (${BUILD_PROFILE})",
  "description": "Mesa PanVK ${MESA_VER} @ $(git -C "$SRC" rev-parse --short HEAD), profile ${BUILD_PROFILE}",
  "author": "github-actions",
  "packageVersion": "1",
  "vendor": "Mesa",
  "driverVersion": "${BUILD_VERSION}",
  "minApi": ${API_LEVEL},
  "libraryName": "${LIB_NAME}"
}
EOF

ZIP="${OUT}/PanVK-v${BUILD_VERSION}-${BUILD_PROFILE}.zip"
rm -f "$ZIP"
(cd "$PKG" && zip -9 -r "$ZIP" .)
ls -lh "$OUT"
echo "DONE: $ZIP"
