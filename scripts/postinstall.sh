#!/bin/bash
set -euo pipefail

# Run patch-package first
npx patch-package --error-on-fail || exit 1

THIRD_PARTY_DIR="node_modules/llama.rn/third_party"
mkdir -p "$THIRD_PARTY_DIR"

# Clone OpenCL headers if building llama.rn from source
OPENCL_HEADERS_DIR="$THIRD_PARTY_DIR/OpenCL-Headers"
if [ ! -d "$OPENCL_HEADERS_DIR" ]; then
    echo "Cloning OpenCL headers for llama.rn build from source..."
    git clone --depth 1 https://github.com/KhronosGroup/OpenCL-Headers.git "$OPENCL_HEADERS_DIR"
    echo "OpenCL headers cloned successfully."
else
    echo "OpenCL headers already present."
fi

# Restore ggml-vulkan backend omitted from the llama.rn npm package (pinned to llama.rn's llama.cpp commit)
LLAMA_CPP_COMMIT="af6b5243d6871923dfecbe06814bd566d9dc383b"
GGML_SRC_DIR="node_modules/llama.rn/vendor/llama.cpp/ggml/src"
if [ ! -f "$GGML_SRC_DIR/ggml-vulkan/ggml-vulkan.cpp" ]; then
    echo "Fetching ggml-vulkan ($LLAMA_CPP_COMMIT) for llama.rn..."
    TMP_VK_DIR=$(mktemp -d)
    curl -fsSL "https://github.com/ggml-org/llama.cpp/archive/${LLAMA_CPP_COMMIT}.tar.gz" | \
        tar -xz -C "$TMP_VK_DIR" --strip-components=3 "llama.cpp-${LLAMA_CPP_COMMIT}/ggml/src/ggml-vulkan"
    rm -rf "$GGML_SRC_DIR/ggml-vulkan"
    mv "$TMP_VK_DIR/ggml-vulkan" "$GGML_SRC_DIR/ggml-vulkan"
    rm -rf "$TMP_VK_DIR"
    echo "ggml-vulkan restored successfully."
else
    echo "ggml-vulkan already present."
fi

# Android API 24 libvulkan.so lacks vkGetPhysicalDeviceFeatures2 (added in API 29 / Vulkan 1.1).
# Route it through VULKAN_HPP_DEFAULT_DISPATCHER so dynamic dispatch works at runtime on API 24+.
GGML_VK_CPP="$GGML_SRC_DIR/ggml-vulkan/ggml-vulkan.cpp"
if [ -f "$GGML_VK_CPP" ] && ! grep -q "ggml_vk_get_physical_device_features2" "$GGML_VK_CPP"; then
    node -e '
      const fs = require("fs");
      const p = process.argv[1];
      let src = fs.readFileSync(p, "utf8");
      const helper = `
static inline void ggml_vk_get_physical_device_features2(VkPhysicalDevice dev, VkPhysicalDeviceFeatures2 * pFeatures) {
    if (VULKAN_HPP_DEFAULT_DISPATCHER.vkGetPhysicalDeviceFeatures2) {
        VULKAN_HPP_DEFAULT_DISPATCHER.vkGetPhysicalDeviceFeatures2(dev, pFeatures);
    } else if (VULKAN_HPP_DEFAULT_DISPATCHER.vkGetPhysicalDeviceFeatures2KHR) {
        VULKAN_HPP_DEFAULT_DISPATCHER.vkGetPhysicalDeviceFeatures2KHR(dev, pFeatures);
    } else {
        vkGetPhysicalDeviceFeatures(dev, &pFeatures->features);
    }
}
`;
      src = src.replace(/(?<!\.)\bvkGetPhysicalDeviceFeatures2\(/g, "ggml_vk_get_physical_device_features2(");
      src = src.replace("#include \"ggml-vulkan-common.h\"", "#include \"ggml-vulkan-common.h\"\n" + helper);
      fs.writeFileSync(p, src, "utf8");
    ' "$GGML_VK_CPP"
    echo "Patched ggml-vulkan.cpp for Android API 24 dynamic vkGetPhysicalDeviceFeatures2 dispatch."
fi

# Stage matched Khronos Vulkan C/C++ headers and SPIR-V headers for Android NDK cross-compilation
VULKAN_HEADERS_DIR="$THIRD_PARTY_DIR/vulkan-headers"
if [ ! -f "$VULKAN_HEADERS_DIR/include/vulkan/vulkan.hpp" ] || [ ! -f "$VULKAN_HEADERS_DIR/include/spirv/unified1/spirv.hpp" ]; then
    echo "Fetching Vulkan-Headers and SPIRV-Headers (1.4.341)..."
    mkdir -p "$VULKAN_HEADERS_DIR/include"
    TMP_HDR_DIR=$(mktemp -d)
    curl -fsSL "https://github.com/KhronosGroup/Vulkan-Headers/archive/refs/tags/v1.4.341.tar.gz" | \
        tar -xz -C "$TMP_HDR_DIR" --strip-components=1 "Vulkan-Headers-1.4.341/include"
    curl -fsSL "https://github.com/KhronosGroup/SPIRV-Headers/archive/refs/tags/vulkan-sdk-1.4.341.0.tar.gz" | \
        tar -xz -C "$TMP_HDR_DIR" --strip-components=1 "SPIRV-Headers-vulkan-sdk-1.4.341.0/include"
    cp -R "$TMP_HDR_DIR/include/"* "$VULKAN_HEADERS_DIR/include/"
    rm -rf "$TMP_HDR_DIR"
    echo "Vulkan & SPIR-V headers staged successfully."
else
    echo "Vulkan & SPIR-V headers already present."
fi

# Stage Arm KleidiAI v1.32.0 sources for offline CMake builds
KLEIDIAI_DIR="$THIRD_PARTY_DIR/kleidiai"
if [ ! -f "$KLEIDIAI_DIR/CMakeLists.txt" ]; then
    echo "Fetching Arm KleidiAI v1.32.0..."
    mkdir -p "$KLEIDIAI_DIR"
    curl -fsSL "https://github.com/ARM-software/kleidiai/releases/download/v1.32.0/kleidiai-v1.32.0-src.tar.gz" | \
        tar -xz -C "$KLEIDIAI_DIR" --strip-components=1
    echo "KleidiAI v1.32.0 staged successfully."
else
    echo "KleidiAI already present."
fi
