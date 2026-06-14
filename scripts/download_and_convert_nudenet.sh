#!/usr/bin/env bash
# 下载 deepghs/nudenet_onnx ONNX 模型，供 ContentSafety NudeNet 后端使用。
# Core ML 转换目前不可用，App 侧通过 ONNX Runtime 直接加载 .onnx。
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
MODELS="$ROOT/LocalDouyin/Resources/Models"
VENV="${VENV:-/tmp/nudenet-convert}"

if [[ ! -x "$VENV/bin/python3" ]]; then
  echo "创建虚拟环境 $VENV ..."
  /usr/bin/python3 -m venv "$VENV"
  "$VENV/bin/pip" install -q --upgrade pip
  "$VENV/bin/pip" install -q huggingface_hub
fi

mkdir -p "$MODELS"

echo "下载 NudeNet 320n + NMS ..."
HF_ENDPOINT="${HF_ENDPOINT:-https://huggingface.co}" "$VENV/bin/python3" - <<PY
from huggingface_hub import hf_hub_download
from pathlib import Path
import shutil

models = Path('${MODELS}')
for filename, dest in [
    ('320n.onnx', models / 'NudeNet320n.onnx'),
    ('nms-yolov8.onnx', models / 'NudeNetNMS.onnx'),
]:
    src = Path(hf_hub_download(
        'deepghs/nudenet_onnx',
        filename,
        local_dir='${ROOT}/ThirdParty/NudeNet',
    ))
    shutil.copy2(src, dest)
    print('Wrote', dest, f'({dest.stat().st_size / 1e6:.1f} MB)')
PY

echo "完成。Bundle 资源: NudeNet320n.onnx, NudeNetNMS.onnx"
