#!/usr/bin/env bash
# 下载 Felldude YOLO11 NSFW 并导出 Core ML（含 NMS），供 ContentSafety 使用。
#
# 用法:
#   ./scripts/download_and_convert_nsfw_yolo.sh              # 默认 small
#   NSFW_YOLO_VARIANT=nano ./scripts/download_and_convert_nsfw_yolo.sh
#
# 变体: nano | small
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
VARIANT="${NSFW_YOLO_VARIANT:-small}"
VENV="${VENV:-/tmp/yolo-nsfw-convert}"

case "$VARIANT" in
    nano)
        REPO='Felldude/Yolo11_NSFW_Nano'
        HF_DIR="$ROOT/ThirdParty/Yolo11_NSFW_Nano"
        OUT="$ROOT/LocalDouyin/Resources/Models/Yolo11NSFWSmall.mlpackage"
        BUNDLE_NAME='Yolo11NSFWSmall'
        ;;
    small)
        REPO='Felldude/Yolo11_NSFW_Small'
        HF_DIR="$ROOT/ThirdParty/Yolo11_NSFW_Small"
        OUT="$ROOT/LocalDouyin/Resources/Models/Yolo11NSFWSmall.mlpackage"
        BUNDLE_NAME='Yolo11NSFWSmall'
        ;;
    *)
        echo "未知变体: $VARIANT（可选 nano | small）" >&2
        exit 1
        ;;
esac

if [[ ! -x "$VENV/bin/python3" ]]; then
  echo "创建转换虚拟环境 $VENV ..."
  /usr/bin/python3 -m venv "$VENV"
  "$VENV/bin/pip" install -q --upgrade pip
  "$VENV/bin/pip" install -q 'numpy<2' huggingface_hub 'ultralytics>=8.3' 'coremltools>=7.2,<9'
fi

mkdir -p "$HF_DIR"
echo "下载 Hugging Face 模型 $REPO ..."
"$VENV/bin/python3" - <<PY
from huggingface_hub import snapshot_download
snapshot_download(
    repo_id='${REPO}',
    local_dir='${HF_DIR}',
    local_dir_use_symlinks=False,
)
print('download ok')
PY

echo "导出 Core ML → $OUT ..."
"$VENV/bin/python3" - <<PY
import shutil
from pathlib import Path
from ultralytics import YOLO

hf_dir = Path('${HF_DIR}')
weights = sorted(hf_dir.rglob('*.pt'))
if not weights:
    raise SystemExit('未找到 .pt 权重，请检查 Hugging Face 仓库内容')
pt = weights[0]
print('Using weights:', pt)

out_path = Path('${OUT}')
if out_path.exists():
    shutil.rmtree(out_path)

model = YOLO(str(pt))
export_path = model.export(format='coreml', nms=True, imgsz=640)
export_path = Path(export_path)
print('Exported to', export_path)

if export_path.suffix == '.mlpackage':
    shutil.move(str(export_path), str(out_path))
elif export_path.is_dir():
    shutil.move(str(export_path), str(out_path))
else:
    raise SystemExit(f'未知导出格式: {export_path}')

print('Wrote', out_path)
PY

# 清理旧 Nano 包名（若存在）
legacy="$ROOT/LocalDouyin/Resources/Models/Yolo11NSFWNano.mlpackage"
if [[ -f "$legacy" || -d "$legacy" ]] && [[ "$OUT" != "$legacy" ]]; then
  rm -rf "$legacy"
fi

echo "完成。Bundle 资源名: ${BUNDLE_NAME}.mlpackage"
