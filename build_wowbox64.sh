#!/bin/bash
set -e

BOX64_REPO="https://github.com/ptitSeb/box64.git"
BOX64_DIR="box64"
BUILD_DIR="build"
OUTPUT_DIR="/tmp"
PACKAGE_NAME="WOWBox64-${BOX64_REF}-${CUSTOM_LABEL}.wcp"

echo "🚀 Starting WOWBox64 build..."
echo "   - Box64 Ref: ${BOX64_REF}"
echo "   - Custom Label: ${CUSTOM_LABEL}"

rm -rf "${BOX64_DIR}"
git clone --depth 1 --branch "${BOX64_REF}" "${BOX64_REPO}" "${BOX64_DIR}"

cd "${BOX64_DIR}"
rm -rf "${BUILD_DIR}"
mkdir -p "${BUILD_DIR}"
cd "${BUILD_DIR}"

echo "⚙️ Configuring CMake..."
cmake .. \
  -DCMAKE_BUILD_TYPE=Release \
  -DARM_DYNAREC=ON \
  -DWOW64=ON \
  -DNOOX64=ON \
  -DCI=ON \
  -DCMAKE_C_COMPILER=clang \
  -DCMAKE_CXX_COMPILER=clang++ \
  -DCMAKE_EXE_LINKER_FLAGS="-fuse-ld=lld"

echo "🔨 Building with Ninja..."
ninja -j1

echo "📦 Packaging .wcp file..."
cd ../..
WOWBOX64_DLL=$(find "${BOX64_DIR}/${BUILD_DIR}" -name "wowbox64.dll" | head -n 1)
if [ -z "${WOWBOX64_DLL}" ]; then
    echo "❌ Error: wowbox64.dll not found!"
    exit 1
fi

rm -rf /tmp/wcp_stage
mkdir -p /tmp/wcp_stage
cp "${WOWBOX64_DLL}" /tmp/wcp_stage/

cd /tmp/wcp_stage
tar --zstd -cf "${OUTPUT_DIR}/${PACKAGE_NAME}" .

echo "✅ Build successful! Package created at: ${OUTPUT_DIR}/${PACKAGE_NAME}"
