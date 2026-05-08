# PP-DocLayout-M Conversion Notes

This folder is for development-time model conversion only. The notemd app should ship the compiled model artifact and the Swift extractor binary, not these Python tools.

## Target Swift Contract

`mineru-native-extract` can consume a Core ML layout detector if the compiled model exposes either:

```text
input:
  image

outputs:
  boxes    MLMultiArray rows [x0, y0, x1, y1]
  scores   MLMultiArray confidence scores
  classes  MLMultiArray class ids
```

or one combined output:

```text
output:
  detections  MLMultiArray rows [class, score, x0, y0, x1, y1]
```

The box coordinates may be normalized `0...1` or input-image pixel coordinates.

## PP-DocLayout-M Metadata

The official PP-DocLayout-M inference metadata uses:

```text
input size: 640x640
labels: 23 classes
architecture: GFL / PicoDet-style detector
```

The label list is checked into:

```text
Models/PP-DocLayout-M-labels.json
```

## Commands

Install conversion dependencies in a throwaway environment:

```sh
python3 -m venv .conversion-venv
. .conversion-venv/bin/activate
pip install -r Tools/PPDocLayoutM/requirements.txt
```

Download the model:

```sh
python Tools/PPDocLayoutM/download_pp_doclayout_m.py --output Models/PP-DocLayout-M
```

Try Paddle to ONNX export:

```sh
python Tools/PPDocLayoutM/export_paddle_to_onnx.py \
  --model-dir Models/PP-DocLayout-M \
  --output Models/PP-DocLayout-M.onnx
```

The exported ONNX graph has been observed with:

```text
inputs:
  image        [1, 3, 640, 640]
  scale_factor [1, 2]

outputs:
  fetch_name_0 [N, 6]  rows [class, score, x0, y0, x1, y1]
  fetch_name_1 [1]     keep count
```

The boxes are emitted in the original rendered page image coordinate space after `scale_factor` is supplied.

Run a visual ONNX quality check against rendered page JPEGs:

```sh
python Tools/PPDocLayoutM/run_onnx_layout_debug.py \
  --onnx Models/PP-DocLayout-M.onnx \
  --labels Models/PP-DocLayout-M-labels.json \
  --input-dir /private/tmp/mineru-native-2508-layout-debug-20260508/assets \
  --output-dir /private/tmp/pp-doclayout-m-onnx-2508-debug-20260508 \
  --threshold 0.3
```

This writes `page-001-layout.jpg` overlays and `layout-summary.json`.

The final app integration can go one of two ways:

1. Convert the ONNX graph to Core ML, preserving the combined detection output as `detections`.
2. Use ONNX Runtime from Swift and run `Models/PP-DocLayout-M.onnx` directly.

Given that ONNX export and inference already work, ONNX Runtime is currently the lower-risk standalone route. Core ML remains possible, but ONNX-to-CoreML conversion is the uncertain part of this model.

## Swift Test Command

After conversion:

```sh
swift run mineru-native-extract \
  --path /Users/andreaigner/Downloads/2508.14011v2.pdf \
  --output /private/tmp/pp-doclayout-m-check \
  --layout-coreml-model Models/PP-DocLayout-M.mlmodelc \
  --layout-labels Models/PP-DocLayout-M-labels.json \
  --layout-input-size 640x640 \
  --layout-detections-output-name fetch_name_0 \
  --layout-detections-format class-score-xyxy \
  --layout-debug \
  --require-layout-source
```
