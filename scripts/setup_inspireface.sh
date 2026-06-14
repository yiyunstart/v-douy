#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
THIRD_PARTY="$ROOT/ThirdParty/InspireFace"
PACK_DIR="$THIRD_PARTY/test_res/pack"
MODEL_ARCHIVE="$PACK_DIR/Pikachu"
OUTPUT_ARCHIVE="$ROOT/LocalDouyin/Resources/InspireFacePikachu"
SDK_ZIP="$THIRD_PARTY/inspireface-ios-1.2.3.zip"
SDK_DIR="$THIRD_PARTY/inspireface-ios-1.2.3"

mkdir -p "$PACK_DIR"

if [[ ! -d "$SDK_DIR/InspireFace.framework" ]]; then
  echo "→ 下载 InspireFace iOS SDK 1.2.3…"
  curl -fsSL -o "$SDK_ZIP" \
    "https://github.com/HyperInspire/InspireFace/releases/download/v1.2.3/inspireface-ios-1.2.3.zip"
  unzip -qo "$SDK_ZIP" -d "$THIRD_PARTY"
fi

if [[ ! -f "$MODEL_ARCHIVE" ]]; then
  echo "→ 下载 Pikachu 模型包（移动端轻量 tar 包）…"
  curl -fsSL -o "$MODEL_ARCHIVE" \
    "https://github.com/HyperInspire/InspireFace/releases/download/v1.x/Pikachu"
fi

echo "→ 复制 tar 资源包到 $OUTPUT_ARCHIVE"
rm -rf "$OUTPUT_ARCHIVE"
cp "$MODEL_ARCHIVE" "$OUTPUT_ARCHIVE"

echo "✓ InspireFace 就绪"
echo "  SDK: $SDK_DIR"
echo "  资源包: $OUTPUT_ARCHIVE ($(du -sh "$OUTPUT_ARCHIVE" | awk '{print $1}'))"
echo "  说明: HFLaunchInspireFace 需要 tar 包路径，不要解压后打入 .app。"
