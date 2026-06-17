#!/usr/bin/env bash
# 将 InsightFace buffalo_sc det_500m (SCRFD-500m) 转为 Core ML，供人员库小脸检测。
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT="$ROOT/LocalDouyin/Resources/Models/SCRFD500m.mlpackage"
META="$ROOT/LocalDouyin/Resources/Models/scrfd500m_meta.json"
VENV="${VENV:-/tmp/mlconvert}"

if [[ ! -x "$VENV/bin/python3" ]]; then
  echo "创建转换虚拟环境 $VENV ..."
  /usr/bin/python3 -m venv "$VENV"
  "$VENV/bin/pip" install -q 'numpy<2' onnx onnx2torch 'coremltools==7.2' insightface
fi

echo "下载 InsightFace buffalo_sc（含 det_500m.onnx）..."
"$VENV/bin/python3" - <<'PY'
from insightface.app import FaceAnalysis
FaceAnalysis(name='buffalo_sc', providers=['CPUExecutionProvider']).prepare(ctx_id=0)
print('buffalo_sc ready')
PY

"$VENV/bin/python3" - <<PY
import json
import shutil
from pathlib import Path

import coremltools as ct
import numpy as np
import onnx
import torch
from onnx2torch import convert

onnx_path = Path.home() / '.insightface/models/buffalo_sc/det_500m.onnx'
out_path = Path('$OUT')
meta_path = Path('$META')
out_path.parent.mkdir(parents=True, exist_ok=True)

model_onnx = onnx.load(str(onnx_path))
input_shape = model_onnx.graph.input[0].type.tensor_type.shape.dim
input_h = input_shape[2].dim_value or 640
input_w = input_shape[3].dim_value or 640
output_names = [o.name for o in model_onnx.graph.output]
print('SCRFD input:', input_h, input_w, 'outputs:', output_names)

torch_model = convert(str(onnx_path))
torch_model.eval()
example = torch.randn(1, 3, input_h, input_w)
traced = torch.jit.trace(torch_model, example)
mlmodel = ct.convert(
    traced,
    inputs=[ct.TensorType(name='input.1', shape=(1, 3, input_h, input_w))],
    convert_to='mlprogram',
    minimum_deployment_target=ct.target.iOS16,
)
if out_path.exists():
    shutil.rmtree(out_path)
mlmodel.save(str(out_path))

meta = {
    'inputWidth': int(input_w),
    'inputHeight': int(input_h),
    'mean': 127.5,
    'std': 128.0,
    'scoreThreshold': 0.45,
    'nmsThreshold': 0.4,
    'maxDetections': 32,
    'strides': [8, 16, 32],
    'outputNames': output_names,
    'sourceOnnx': 'buffalo_sc/det_500m.onnx',
}
meta_path.write_text(json.dumps(meta, indent=2), encoding='utf-8')
print('Wrote', out_path)
print('Wrote', meta_path)
PY

echo "完成。请在 Xcode 中确认 SCRFD500m.mlpackage 与 scrfd500m_meta.json 已加入 Copy Bundle Resources。"
