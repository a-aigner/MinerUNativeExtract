#!/usr/bin/env python3
import argparse
import json
from pathlib import Path

import numpy as np
import onnxruntime as ort
from PIL import Image, ImageDraw, ImageFont


COLORS = {
    "paragraph_title": (128, 80, 220),
    "doc_title": (128, 80, 220),
    "text": (30, 110, 230),
    "abstract": (30, 110, 230),
    "content": (30, 110, 230),
    "reference": (30, 110, 230),
    "formula": (220, 60, 160),
    "formula_number": (220, 60, 160),
    "image": (40, 160, 90),
    "header_image": (40, 160, 90),
    "footer_image": (40, 160, 90),
    "chart": (220, 130, 30),
    "chart_title": (220, 130, 30),
    "table": (210, 60, 60),
    "table_title": (210, 60, 60),
}


def preprocess(image: Image.Image) -> tuple[np.ndarray, np.ndarray]:
    width, height = image.size
    resized = image.resize((640, 640), Image.BILINEAR)
    arr = np.asarray(resized.convert("RGB")).astype("float32") / 255.0
    mean = np.array([0.485, 0.456, 0.406], dtype="float32")
    std = np.array([0.229, 0.224, 0.225], dtype="float32")
    arr = (arr - mean) / std
    image_input = arr.transpose(2, 0, 1)[None]
    scale_factor = np.array([[640.0 / height, 640.0 / width]], dtype="float32")
    return image_input, scale_factor


def draw_detections(image: Image.Image, detections: np.ndarray, labels: list[str], threshold: float) -> Image.Image:
    canvas = image.convert("RGB")
    draw = ImageDraw.Draw(canvas)
    try:
        font = ImageFont.truetype("Arial.ttf", 13)
    except OSError:
        font = ImageFont.load_default()

    for row in detections:
        class_id = int(row[0])
        score = float(row[1])
        if score < threshold:
            continue
        label = labels[class_id] if 0 <= class_id < len(labels) else str(class_id)
        color = COLORS.get(label, (50, 50, 50))
        x0, y0, x1, y1 = [float(v) for v in row[2:6]]
        draw.rectangle((x0, y0, x1, y1), outline=color, width=3)
        text = f"{label} {score:.2f}"
        text_box = draw.textbbox((x0, y0), text, font=font)
        label_y0 = max(0, y0 - (text_box[3] - text_box[1]) - 6)
        label_y1 = max(label_y0 + 1, y0)
        label_rect = (x0, label_y0, x0 + (text_box[2] - text_box[0]) + 8, label_y1)
        draw.rectangle(label_rect, fill=color)
        draw.text((label_rect[0] + 4, label_rect[1] + 2), text, fill=(255, 255, 255), font=font)
    return canvas


def main() -> None:
    parser = argparse.ArgumentParser(description="Run PP-DocLayout-M ONNX on rendered page JPEGs and write layout overlays.")
    parser.add_argument("--onnx", required=True)
    parser.add_argument("--labels", required=True)
    parser.add_argument("--input-dir", required=True, help="Directory containing page-001.jpg style page renders.")
    parser.add_argument("--output-dir", required=True)
    parser.add_argument("--threshold", type=float, default=0.3)
    args = parser.parse_args()

    labels = json.loads(Path(args.labels).read_text(encoding="utf-8"))
    output_dir = Path(args.output_dir)
    output_dir.mkdir(parents=True, exist_ok=True)

    session = ort.InferenceSession(args.onnx, providers=["CPUExecutionProvider"])
    page_images = sorted(Path(args.input_dir).glob("page-*.jpg"))
    summary: dict[str, list[dict[str, object]]] = {}

    for image_path in page_images:
        image = Image.open(image_path).convert("RGB")
        image_input, scale_factor = preprocess(image)
        detections, keep_count = session.run(None, {"image": image_input, "scale_factor": scale_factor})
        used = detections[detections[:, 1] >= args.threshold]

        overlay = draw_detections(image, detections, labels, args.threshold)
        overlay.save(output_dir / f"{image_path.stem}-layout.jpg", quality=88)
        summary[image_path.name] = [
            {
                "label": labels[int(row[0])] if 0 <= int(row[0]) < len(labels) else str(int(row[0])),
                "score": round(float(row[1]), 4),
                "bbox": [round(float(v), 2) for v in row[2:6]],
            }
            for row in used
        ]

    (output_dir / "layout-summary.json").write_text(json.dumps(summary, indent=2) + "\n", encoding="utf-8")
    print(output_dir)


if __name__ == "__main__":
    main()
