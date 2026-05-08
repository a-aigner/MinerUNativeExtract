#!/usr/bin/env python3
import argparse
import subprocess
import sys
from pathlib import Path


def run(command: list[str]) -> None:
    print(" ".join(command))
    subprocess.run(command, check=True)


def main() -> None:
    parser = argparse.ArgumentParser(description="Export PP-DocLayout-M Paddle inference files to ONNX.")
    parser.add_argument("--model-dir", required=True, help="Directory containing inference.json and inference.pdiparams.")
    parser.add_argument("--output", required=True, help="Output ONNX path.")
    parser.add_argument("--opset", default="11", help="ONNX opset version.")
    args = parser.parse_args()

    model_dir = Path(args.model_dir).resolve()
    output = Path(args.output).resolve()
    output.parent.mkdir(parents=True, exist_ok=True)

    model_file = model_dir / "inference.json"
    params_file = model_dir / "inference.pdiparams"
    if not model_file.exists() or not params_file.exists():
        raise SystemExit(f"Missing inference files in {model_dir}")

    run(
        [
            sys.executable,
            "-m",
            "paddle2onnx.command",
            "--model_dir",
            str(model_dir),
            "--model_filename",
            model_file.name,
            "--params_filename",
            params_file.name,
            "--save_file",
            str(output),
            "--opset_version",
            args.opset,
            "--enable_onnx_checker",
            "True",
        ]
    )

    simplified = output.with_name(output.stem + ".sim.onnx")
    try:
        run(
            [
                sys.executable,
                "-m",
                "onnxsim",
                str(output),
                str(simplified),
            ]
        )
        print(simplified)
    except subprocess.CalledProcessError:
        print(output)


if __name__ == "__main__":
    main()
