#!/bin/bash
set -e

# --- Configuration ---
BOX64_REPO="https://github.com/ptitSeb/box64.git"
BOX64_DIR="box64"
BUILD_DIR="build"
OUTPUT_DIR="/tmp"
PACKAGE_NAME="WOWBox64-${BOX64_REF}-${CUSTOM_LABEL}.wcp"

echo "🚀 Starting WOWBox64 build..."
echo "   - Box64 Ref: ${BOX64_REF}"
echo "   - Custom Label: ${CUSTOM_LABEL}"

# --- Clone Repository ---
rm -rf "${BOX64_DIR}"
git clone --depth 1 --branch "${BOX64_REF}" "${BOX64_REPO}" "${BOX64_DIR}"

# --- Configure & Build ---
cd "${BOX64_DIR}"
rm -rf "${BUILD_DIR}"
mkdir -p "${BUILD_DIR}"

echo "⚙️ Configuring CMake..."
cmake -S . -B "${BUILD_DIR}" -G Ninja \
  -DCMAKE_BUILD_TYPE=Release \
  -DARM_DYNAREC=ON \
  -DWOW64=ON \
  -DNOOX64=ON \
  -DSD8EG5=1 \
  -DCMAKE_C_COMPILER=gcc \
  -DCMAKE_CXX_COMPILER=g++ \
  -DCMAKE_C_FLAGS="-O3 -march=armv8.4-a+dotprod" \
  -DCMAKE_CXX_FLAGS="-O3 -march=armv8.4-a+dotprod"

echo "🔨 Building with Ninja..."
# Dinirekta ang build sa build directory at nilimitahan ang jobs sa 1
cmake --build "${BUILD_DIR}" -j 1

# --- Package Output ---
echo "📦 Packaging .wcp file..."
WOWBOX64_DLL=$(find "${BUILD_DIR}" -name "wowbox64.dll" | head -n 1)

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
