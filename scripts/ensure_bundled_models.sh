#!/usr/bin/env bash
# 一次性准备：将 ArcFace / InspireFace 模型下载/生成到 LocalDouyin/Resources。
# 模型随 Copy Bundle Resources 打入 .app，无需在 Xcode 编译阶段运行本脚本。
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
ARCFACE="$ROOT/LocalDouyin/Resources/Models/ArcFaceMBF.mlpackage"
INSPIRE="$ROOT/LocalDouyin/Resources/InspireFacePikachu"
WEIGHTS="$ARCFACE/Data/com.apple.CoreML/weights/weight.bin"

need_arcface=false
need_inspire=false

if [[ ! -f "$WEIGHTS" ]]; then
  need_arcface=true
fi

if [[ ! -f "$INSPIRE" ]]; then
  need_inspire=true
fi

if $need_arcface; then
  echo "→ 安装包缺少 ArcFace 模型，正在生成…"
  bash "$ROOT/scripts/convert_arcface_model.sh"
fi

if $need_inspire; then
  echo "→ 安装包缺少 InspireFace Pikachu tar 包，正在下载…"
  bash "$ROOT/scripts/setup_inspireface.sh"
fi

if [[ ! -f "$WEIGHTS" ]]; then
  echo "error: ArcFace 模型仍未就绪：$ARCFACE" >&2
  exit 1
fi

if [[ ! -f "$INSPIRE" ]]; then
  echo "error: InspireFace tar 包仍未就绪：$INSPIRE" >&2
  exit 1
fi

echo "✓ 人脸模型已就绪（将打入安装包）"
du -sh "$ARCFACE" "$INSPIRE"
