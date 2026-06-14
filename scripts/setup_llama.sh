#!/usr/bin/env bash
# 下载 llama.cpp XCFramework 与 Qwen3-4B GGUF，供 LocalDouyin 打包进 App。
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
LLAMA_DIR="$ROOT/ThirdParty/llama"
XCFRAMEWORK="$LLAMA_DIR/llama.xcframework"
MODEL_DIR="$ROOT/LocalDouyin/Resources/Models"
MODEL_FILE="$MODEL_DIR/Qwen3-4B-Instruct-2507-Q4_K_M.gguf"
LLAMA_ZIP="$LLAMA_DIR/llama-b9590-xcframework.zip"
LLAMA_RELEASE="https://github.com/ggml-org/llama.cpp/releases/download/b9590/llama-b9590-xcframework.zip"
HF_ENDPOINT="${HF_ENDPOINT:-https://hf-mirror.com}"
MODEL_URL="$HF_ENDPOINT/unsloth/Qwen3-4B-Instruct-2507-GGUF/resolve/main/Qwen3-4B-Instruct-2507-Q4_K_M.gguf"

mkdir -p "$LLAMA_DIR" "$MODEL_DIR"

if [[ ! -d "$XCFRAMEWORK" ]]; then
  echo "→ 下载 llama.cpp XCFramework…"
  curl -L --fail -o "$LLAMA_ZIP" "$LLAMA_RELEASE"
  unzip -q -o "$LLAMA_ZIP" -d "$LLAMA_DIR"
  ln -sfn build-apple/llama.xcframework "$XCFRAMEWORK"
  rm -f "$LLAMA_ZIP"
fi

if [[ ! -f "$MODEL_FILE" ]]; then
  echo "→ 下载 Qwen3-4B GGUF（约 2.5 GB，请耐心等待）…"
  curl -L --continue-at - --fail -o "$MODEL_FILE" "$MODEL_URL"
fi

echo "✓ llama.cpp 与 Qwen3-4B 模型已就绪"
du -sh "$XCFRAMEWORK" "$MODEL_FILE"
