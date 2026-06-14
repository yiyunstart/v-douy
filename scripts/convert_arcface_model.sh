#!/usr/bin/env bash
# 将 InsightFace buffalo_sc (w600k_mbf) 转为 Core ML，供 LocalDouyin ArcFace 引擎使用。
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT="$ROOT/LocalDouyin/Resources/Models/ArcFaceMBF.mlpackage"
VENV="${VENV:-/tmp/mlconvert}"

if [[ ! -x "$VENV/bin/python3" ]]; then
  echo "创建转换虚拟环境 $VENV ..."
  /usr/bin/python3 -m venv "$VENV"
  "$VENV/bin/pip" install -q 'numpy<2' torch onnx2torch 'coremltools==7.2' insightface
fi

echo "下载 InsightFace buffalo_sc（若本地无缓存）..."
"$VENV/bin/python3" - <<'PY'
from insightface.app import FaceAnalysis
FaceAnalysis(name='buffalo_sc', providers=['CPUExecutionProvider']).prepare(ctx_id=0)
print('buffalo_sc ready')
PY

"$VENV/bin/python3" - <<PY
import shutil
from pathlib import Path
import torch
from onnx2torch import convert
import coremltools as ct

onnx_path = Path.home() / '.insightface/models/buffalo_sc/w600k_mbf.onnx'
out_path = Path('$OUT')
out_path.parent.mkdir(parents=True, exist_ok=True)

torch_model = convert(str(onnx_path))
torch_model.eval()
example = torch.randn(1, 3, 112, 112)
traced = torch.jit.trace(torch_model, example)
mlmodel = ct.convert(
    traced,
    inputs=[ct.TensorType(name='input', shape=(1, 3, 112, 112))],
    convert_to='mlprogram',
    minimum_deployment_target=ct.target.iOS16,
)
if out_path.exists():
    shutil.rmtree(out_path)
mlmodel.save(str(out_path))
print('Wrote', out_path)
PY

echo "完成。请在 Xcode 中确认 ArcFaceMBF.mlpackage 已加入 LocalDouyin target 的 Copy Bundle Resources。"
