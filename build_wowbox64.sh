#!/bin/bash
set -e

# --- Configuration ---
BOX64_REPO="https://github.com/ptitSeb/box64.git"
BOX64_DIR="box64"
BUILD_DIR="build"
OUTPUT_DIR="/tmp"
PACKAGE_NAME="WOWBox64-${BOX64_REF}-${CUSTOM_LABEL}.wcp"
TOOLCHAIN_FILE="aarch64-toolchain.cmake"

echo "🚀 Starting WOWBox64 build for ARM64 (Snapdragon 8 Elite)..."
echo "   - Box64 Ref: ${BOX64_REF}"
echo "   - Custom Label: ${CUSTOM_LABEL}"

# --- Create Cross-Compilation Toolchain File ---
cat > "${TOOLCHAIN_FILE}" << 'EOF'
set(CMAKE_SYSTEM_NAME Linux)
set(CMAKE_SYSTEM_PROCESSOR aarch64)
set(CMAKE_C_COMPILER aarch64-linux-gnu-gcc)
set(CMAKE_CXX_COMPILER aarch64-linux-gnu-g++)
set(CMAKE_FIND_ROOT_PATH_MODE_PROGRAM NEVER)
set(CMAKE_FIND_ROOT_PATH_MODE_LIBRARY ONLY)
set(CMAKE_FIND_ROOT_PATH_MODE_INCLUDE ONLY)
EOF

# --- Clone Repository ---
rm -rf "${BOX64_DIR}"
git clone --depth 1 --branch "${BOX64_REF}" "${BOX64_REPO}" "${BOX64_DIR}"

# --- Configure & Build ---
cd "${BOX64_DIR}"
rm -rf "${BUILD_DIR}"
mkdir -p "${BUILD_DIR}"

echo "⚙️ Configuring CMake with ARM64 toolchain..."
cmake -S . -B "${BUILD_DIR}" -G Ninja \
  -DCMAKE_TOOLCHAIN_FILE="../${TOOLCHAIN_FILE}" \
  -DCMAKE_BUILD_TYPE=Release \
  -DARM_DYNAREC=ON \
  -DWOW64=ON \
  -DNOOX64=ON \
  -DSD8EG5=1 \
  -DCMAKE_C_FLAGS="-O3 -march=armv8.4-a+dotprod" \
  -DCMAKE_CXX_FLAGS="-O3 -march=armv8.4-a+dotprod"

echo "🔨 Building with Ninja..."
cmake --build "${BUILD_DIR}" -j 1

# --- Package Output ---
echo "📦 Packaging .wcp file..."
# Ayon sa dokumentasyon, ang wowbox64.dll ay nasa build/wowbox64-prefix/src/wowbox64-build/
WOWBOX64_DLL=$(find "${BUILD_DIR}" -name "wowbox64.dll" -o -name "libwowbox64.dll" | head -n 1)

if [ -z "${WOWBOX64_DLL}" ]; then
    echo "❌ Error: wowbox64.dll not found!"
    echo "Naghahanap sa: ${BUILD_DIR}"
    find "${BUILD_DIR}" -name "*.dll"
    exit 1
fi

echo "✅ Nakita ang DLL: ${WOWBOX64_DLL}"
rm -rf /tmp/wcp_stage
mkdir -p /tmp/wcp_stage
cp "${WOWBOX64_DLL}" /tmp/wcp_stage/

cd /tmp/wcp_stage
tar --zstd -cf "${OUTPUT_DIR}/${PACKAGE_NAME}" .
echo "✅ Build successful! Package created at: ${OUTPUT_DIR}/${PACKAGE_NAME}"
