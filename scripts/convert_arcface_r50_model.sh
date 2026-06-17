#!/usr/bin/env bash
# 将 InsightFace buffalo_l w600k_r50 转为 Core ML，供 LocalDouyin ArcFace R50 引擎使用。
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT="$ROOT/LocalDouyin/Resources/Models/ArcFaceR50.mlpackage"
META="$ROOT/LocalDouyin/Resources/Models/arcface_r50_meta.json"
VENV="${VENV:-/tmp/mlconvert}"
ONNX="${ONNX:-$HOME/.insightface/models/buffalo_l/w600k_r50.onnx}"

if [[ ! -x "$VENV/bin/python3" ]]; then
  echo "创建转换虚拟环境 $VENV ..."
  /usr/bin/python3 -m venv "$VENV"
  "$VENV/bin/pip" install -q 'numpy<2' torch onnx onnx2torch 'coremltools==7.2' insightface
fi

if [[ ! -f "$ONNX" ]]; then
  echo "下载 w600k_r50.onnx（buffalo_l 识别模型）..."
  mkdir -p "$(dirname "$ONNX")"
  HF_MIRROR="https://hf-mirror.com/public-data/insightface/resolve/main/models/buffalo_l/w600k_r50.onnx"
  HF_DIRECT="https://huggingface.co/public-data/insightface/resolve/main/models/buffalo_l/w600k_r50.onnx"
  if curl -L --retry 3 --connect-timeout 60 --fail -o "$ONNX" "$HF_MIRROR"; then
    echo "已从 hf-mirror 下载 $ONNX"
  elif curl -L --retry 3 --connect-timeout 60 --fail -o "$ONNX" "$HF_DIRECT"; then
    echo "已从 huggingface 下载 $ONNX"
  elif "$VENV/bin/python3" - <<'PY' 2>/dev/null; then
import subprocess, sys
from pathlib import Path
out = Path.home() / '.insightface/models/buffalo_l/w600k_r50.onnx'
subprocess.check_call([sys.executable, '-m', 'pip', 'install', '-q', 'gdown'])
subprocess.check_call([
    sys.executable, '-m', 'gdown',
    '1qXsQJ8ZT42_xSmWIYy85IcidpiZudOCB',
    '-O', str(out.with_suffix('.zip')),
])
import zipfile
with zipfile.ZipFile(out.with_suffix('.zip')) as zf:
    zf.extract('w600k_r50.onnx', out.parent)
print('downloaded', out)
PY
    :
  else
    echo "直连下载失败，尝试 insightface 整包 buffalo_l（较慢）..."
    "$VENV/bin/python3" - <<'PY'
from insightface.app import FaceAnalysis
FaceAnalysis(name='buffalo_l', providers=['CPUExecutionProvider']).prepare(ctx_id=0)
print('buffalo_l ready')
PY
  fi
fi

if [[ ! -f "$ONNX" ]]; then
  echo "error: 未找到 $ONNX" >&2
  exit 1
fi

"$VENV/bin/python3" - <<PY
import json
import shutil
from pathlib import Path

import coremltools as ct
import numpy as np
import onnx
import torch
from onnx2torch import convert

onnx_path = Path('$ONNX')
out_path = Path('$OUT')
meta_path = Path('$META')
out_path.parent.mkdir(parents=True, exist_ok=True)

model_onnx = onnx.load(str(onnx_path))
input_name = model_onnx.graph.input[0].name
print('R50 input name:', input_name)

torch_model = convert(str(onnx_path))
torch_model.eval()
example = torch.randn(1, 3, 112, 112)
traced = torch.jit.trace(torch_model, example)
mlmodel = ct.convert(
    traced,
    inputs=[ct.TensorType(name=input_name, shape=(1, 3, 112, 112))],
    convert_to='mlprogram',
    minimum_deployment_target=ct.target.iOS16,
)
if out_path.exists():
    shutil.rmtree(out_path)
mlmodel.save(str(out_path))

meta = {
    'inputWidth': 112,
    'inputHeight': 112,
    'mean': 127.5,
    'std': 127.5,
    'embeddingDimension': 512,
    'schemaVersion': 4,
    'sourceOnnx': 'buffalo_l/w600k_r50.onnx',
    'backbone': 'ResNet50@WebFace600K',
}
meta_path.write_text(json.dumps(meta, indent=2), encoding='utf-8')
print('Wrote', out_path)
print('Wrote', meta_path)
PY

echo "完成。请在 Xcode 中确认 ArcFaceR50.mlpackage 与 arcface_r50_meta.json 已加入 Copy Bundle Resources。"
echo "提示：若 Xcode 工程尚未引用 ArcFaceR50.mlpackage，转换完成后请手动拖入 Models 组并勾选 LocalDouyin target。"
