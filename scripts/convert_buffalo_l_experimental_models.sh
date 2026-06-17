#!/usr/bin/env bash
# buffalo_l 实验套件：det_10g · 2d106det · genderage → Core ML
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
MODELS="$ROOT/LocalDouyin/Resources/Models"
VENV="${VENV:-/tmp/mlconvert}"
BUFFALO="$HOME/.insightface/models/buffalo_l"
HF_MIRROR="https://hf-mirror.com/public-data/insightface/resolve/main/models/buffalo_l"
HF_DIRECT="https://huggingface.co/public-data/insightface/resolve/main/models/buffalo_l"

if [[ ! -x "$VENV/bin/python3" ]]; then
  echo "创建转换虚拟环境 $VENV ..."
  /usr/bin/python3 -m venv "$VENV"
  "$VENV/bin/pip" install -q 'numpy<2' torch onnx onnx2torch 'coremltools==7.2' insightface onnxruntime
fi

download_onnx() {
  local name="$1"
  local dest="$BUFFALO/$name"
  mkdir -p "$BUFFALO"
  if [[ -f "$dest" ]]; then
    return 0
  fi
  echo "下载 $name ..."
  if curl -L --retry 3 --connect-timeout 60 --fail -o "$dest" "$HF_MIRROR/$name"; then
    return 0
  fi
  curl -L --retry 3 --connect-timeout 60 --fail -o "$dest" "$HF_DIRECT/$name"
}

download_onnx det_10g.onnx
download_onnx 2d106det.onnx
download_onnx genderage.onnx

"$VENV/bin/python3" - <<PY
import json
import shutil
from pathlib import Path

import coremltools as ct
import numpy as np
import onnx
import torch
from onnx2torch import convert

models_dir = Path('$MODELS')
buffalo = Path('$BUFFALO')
models_dir.mkdir(parents=True, exist_ok=True)


def convert_onnx(onnx_path: Path, out_name: str, input_name: str, input_shape, meta: dict):
    out_path = models_dir / f'{out_name}.mlpackage'
    meta_path = models_dir / f'{out_name.lower()}_meta.json'
    if out_path.exists():
        shutil.rmtree(out_path)

    model_onnx = onnx.load(str(onnx_path))
    h, w = input_shape[2], input_shape[3]
    torch_model = convert(str(onnx_path))
    torch_model.eval()
    example = torch.randn(*input_shape)
    traced = torch.jit.trace(torch_model, example)
    mlmodel = ct.convert(
        traced,
        inputs=[ct.TensorType(name=input_name, shape=tuple(input_shape))],
        convert_to='mlprogram',
        minimum_deployment_target=ct.target.iOS16,
    )
    mlmodel.save(str(out_path))

    spec = mlmodel.get_spec()
    coreml_outputs = list(spec.description.output)
    meta['coremlInputName'] = spec.description.input[0].name
    meta['coremlOutputNames'] = [o.name for o in coreml_outputs]
    meta_path.write_text(json.dumps(meta, indent=2), encoding='utf-8')
    print('Wrote', out_path)
    print('Wrote', meta_path)
    return meta


def scrfd_scale_outputs(output_names, anchor_counts=(12800, 3200, 800)):
    scores = output_names[0:3]
    boxes = output_names[3:6]
    kps = output_names[6:9]
    mapping = []
    for score, box, kps_name, count in zip(scores, boxes, kps, anchor_counts):
        mapping.append({
            'score': score,
            'box': box,
            'kps': kps_name,
            'anchorCount': count,
        })
    return mapping


# det_10g (SCRFD-10G)
det_meta = convert_onnx(
    buffalo / 'det_10g.onnx',
    'SCRFD10G',
    'input.1',
    (1, 3, 640, 640),
    {
        'inputWidth': 640,
        'inputHeight': 640,
        'mean': 127.5,
        'std': 128.0,
        'scoreThreshold': 0.45,
        'nmsThreshold': 0.4,
        'maxDetections': 32,
        'strides': [8, 16, 32],
        'numAnchors': 2,
        'sourceOnnx': 'buffalo_l/det_10g.onnx',
    },
)
onnx_outputs = [o.name for o in onnx.load(str(buffalo / 'det_10g.onnx')).graph.output]
det_meta['onnxOutputNames'] = onnx_outputs
det_meta['scaleOutputs'] = scrfd_scale_outputs(det_meta['coremlOutputNames'])
(models_dir / 'scrfd10g_meta.json').write_text(json.dumps(det_meta, indent=2), encoding='utf-8')

# 2d106det
convert_onnx(
    buffalo / '2d106det.onnx',
    'Landmark106',
    'data',
    (1, 3, 192, 192),
    {
        'inputWidth': 192,
        'inputHeight': 192,
        'mean': 127.5,
        'std': 128.0,
        'landmarkCount': 106,
        'sourceOnnx': 'buffalo_l/2d106det.onnx',
    },
)

# genderage
convert_onnx(
    buffalo / 'genderage.onnx',
    'GenderAge',
    'data',
    (1, 3, 96, 96),
    {
        'inputWidth': 96,
        'inputHeight': 96,
        'mean': 127.5,
        'std': 128.0,
        'sourceOnnx': 'buffalo_l/genderage.onnx',
    },
)

print('buffalo_l experimental models ready')
PY

echo "完成。请在 Xcode 中确认 SCRFD10G / Landmark106 / GenderAge .mlpackage 与 meta 已加入 Copy Bundle Resources。"
