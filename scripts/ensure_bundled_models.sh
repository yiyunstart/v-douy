#!/usr/bin/env bash
# 一次性准备：将 ArcFace / InspireFace / SCRFD 模型下载/生成到 LocalDouyin/Resources。
# 模型随 Copy Bundle Resources 打入 .app，无需在 Xcode 编译阶段运行本脚本。
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
ARCFACE_MBF="$ROOT/LocalDouyin/Resources/Models/ArcFaceMBF.mlpackage"
ARCFACE_R50="$ROOT/LocalDouyin/Resources/Models/ArcFaceR50.mlpackage"
ARCFACE_R50_META="$ROOT/LocalDouyin/Resources/Models/arcface_r50_meta.json"
SCRFD="$ROOT/LocalDouyin/Resources/Models/SCRFD500m.mlpackage"
SCRFD_META="$ROOT/LocalDouyin/Resources/Models/scrfd500m_meta.json"
INSPIRE="$ROOT/LocalDouyin/Resources/InspireFacePikachu"
MBF_WEIGHTS="$ARCFACE_MBF/Data/com.apple.CoreML/weights/weight.bin"
R50_MANIFEST="$ARCFACE_R50/Manifest.json"
SCRFD_MANIFEST="$SCRFD/Manifest.json"

need_arcface_mbf=false
need_arcface_r50=false
need_inspire=false
need_scrfd=false

if [[ ! -f "$MBF_WEIGHTS" ]]; then
  need_arcface_mbf=true
fi

if [[ ! -f "$R50_MANIFEST" ]] || [[ ! -f "$ARCFACE_R50_META" ]]; then
  need_arcface_r50=true
fi

if [[ ! -f "$INSPIRE" ]]; then
  need_inspire=true
fi

if [[ ! -f "$SCRFD_MANIFEST" ]] || [[ ! -f "$SCRFD_META" ]]; then
  need_scrfd=true
fi

if $need_arcface_r50; then
  echo "→ 安装包缺少 ArcFace R50 模型，正在转换（buffalo_l · w600k_r50）…"
  bash "$ROOT/scripts/convert_arcface_r50_model.sh"
fi

if $need_arcface_mbf; then
  echo "→ 安装包缺少 ArcFace MBF 回退模型，正在生成…"
  bash "$ROOT/scripts/convert_arcface_model.sh"
fi

if $need_inspire; then
  echo "→ 安装包缺少 InspireFace Pikachu tar 包，正在下载…"
  bash "$ROOT/scripts/setup_inspireface.sh"
fi

if $need_scrfd; then
  echo "→ 安装包缺少 SCRFD 检测模型，正在转换…"
  bash "$ROOT/scripts/convert_scrfd_model.sh"
fi

if [[ ! -f "$R50_MANIFEST" ]] && [[ ! -f "$MBF_WEIGHTS" ]]; then
  echo "error: ArcFace 模型仍未就绪（R50 或 MBF 至少其一）" >&2
  exit 1
fi

if [[ ! -f "$INSPIRE" ]]; then
  echo "error: InspireFace tar 包仍未就绪：$INSPIRE" >&2
  exit 1
fi

if [[ ! -f "$SCRFD_MANIFEST" ]] || [[ ! -f "$SCRFD_META" ]]; then
  echo "error: SCRFD 模型仍未就绪：$SCRFD" >&2
  exit 1
fi

BUFFALO_L_SCRIPT="$ROOT/scripts/convert_buffalo_l_experimental_models.sh"
SCRFD10G="$ROOT/LocalDouyin/Resources/Models/SCRFD10G.mlpackage"
LANDMARK106="$ROOT/LocalDouyin/Resources/Models/Landmark106.mlpackage"
GENDERAGE="$ROOT/LocalDouyin/Resources/Models/GenderAge.mlpackage"

if [[ ! -f "$SCRFD10G/Manifest.json" ]] || [[ ! -f "$LANDMARK106/Manifest.json" ]] || [[ ! -f "$GENDERAGE/Manifest.json" ]]; then
  echo "→ 可选：安装包缺少 buffalo_l 实验模型，正在转换…"
  bash "$BUFFALO_L_SCRIPT" || echo "warn: buffalo_l 实验模型转换失败（可稍后重试）"
fi

echo "✓ 人脸模型已就绪（将打入安装包）"
if [[ -d "$ARCFACE_R50" ]]; then
  du -sh "$ARCFACE_R50"
fi
if [[ -d "$ARCFACE_MBF" ]]; then
  du -sh "$ARCFACE_MBF"
fi
du -sh "$INSPIRE" "$SCRFD"
