#!/usr/bin/env python3
import argparse
import json
from pathlib import Path

from huggingface_hub import snapshot_download


def main() -> None:
    parser = argparse.ArgumentParser(description="Download PP-DocLayout-M from Hugging Face.")
    parser.add_argument("--output", required=True, help="Destination directory.")
    args = parser.parse_args()

    output = Path(args.output).resolve()
    output.mkdir(parents=True, exist_ok=True)

    snapshot_download(
        repo_id="PaddlePaddle/PP-DocLayout-M",
        local_dir=str(output),
        local_dir_use_symlinks=False,
        allow_patterns=[
            "config.json",
            "inference.json",
            "inference.pdiparams",
            "inference.yml",
            "README.md",
        ],
    )

    labels = [
        "paragraph_title",
        "image",
        "text",
        "number",
        "abstract",
        "content",
        "figure_title",
        "formula",
        "table",
        "table_title",
        "reference",
        "doc_title",
        "footnote",
        "header",
        "algorithm",
        "footer",
        "seal",
        "chart_title",
        "chart",
        "formula_number",
        "header_image",
        "footer_image",
        "aside_text",
    ]
    (output / "labels.json").write_text(json.dumps(labels, indent=2) + "\n", encoding="utf-8")
    print(output)


if __name__ == "__main__":
    main()
