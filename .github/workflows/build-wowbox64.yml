name: Build WOWBox64 8 Elite (WCP)

on:
  workflow_dispatch:
    inputs:
      box64_tag:
        description: 'Official Box64 Tag or Branch (e.g., v0.4.4 or main)'
        required: true
        default: 'v0.4.4'
      custom_label:
        description: 'Custom Label para sa pangalan ng WCP'
        required: true
        default: '8elite'

permissions:
  contents: write

jobs:
  build-wowbox64:
    runs-on: ubuntu-latest
    steps:
      - name: Checkout Repository
        uses: actions/checkout@v4

      - name: Install Dependencies
        run: |
          sudo apt-get update
          sudo apt-get install -y git cmake ninja-build python3 zstd tar curl lld clang

      - name: Run Optimized WOWBox64 Build Script
        env:
          GH_TOKEN: ${{ github.token }}
          BOX64_REF: ${{ github.event.inputs.box64_tag }}
          CUSTOM_LABEL: ${{ github.event.inputs.custom_label }}
        run: |
          chmod +x build_wowbox64.sh
          # Limitahan ang parallel jobs para sa RAM safety
          export CMAKE_BUILD_PARALLEL_LEVEL=2
          ./build_wowbox64.sh

      - name: Upload WCP Artifact
        uses: actions/upload-artifact@v4
        with:
          name: WOWBox64-${{ github.event.inputs.box64_tag }}-${{ github.event.inputs.custom_label }}
          path: /tmp/WOWBox64-*.wcp
          if-no-files-found: error

      - name: Publish Direct Download Release
        uses: softprops/action-gh-release@v2
        with:
          tag_name: wowbox64-${{ github.event.inputs.box64_tag }}-${{ github.event.inputs.custom_label }}-${{ github.run_number }}
          name: WOWBox64 ${{ github.event.inputs.box64_tag }} (${{ github.event.inputs.custom_label }})
          files: /tmp/WOWBox64-*.wcp
