"""Offline accuracy and latency evaluation for the bundled behaviour models.

Runs every .tflite model in assets/models against a labelled YOLO dataset split
and writes a comparison table (Markdown + CSV) with precision, recall, mAP and
per-image latency measured on this computer.

Usage (from the project root):
    python tools/evaluate_models.py --data "../Model Training/clean_driver_dataset_final_split/data.yaml"
    python tools/evaluate_models.py --split val --imgsz 640 --out tools/model_eval

Requires: pip install ultralytics tensorflow

PC latency is NOT phone latency. Use the in-app Model performance card (or
tools/benchmark_on_device.ps1) for on-device timing.
"""

from __future__ import annotations

import argparse
import csv
import json
from pathlib import Path

from ultralytics import YOLO

ROOT = Path(__file__).resolve().parent.parent


def fps_fields(pre_ms: float, inf_ms: float, post_ms: float) -> dict:
    """FPS = 1000 / milliseconds per image."""
    total = pre_ms + inf_ms + post_ms
    return {
        "total_ms": round(total, 2),
        "inference_fps": round(1000 / inf_ms, 2) if inf_ms > 0 else 0,
        "end_to_end_fps": round(1000 / total, 2) if total > 0 else 0,
    }


def evaluate(model_path: Path, data: Path, split: str, imgsz: int) -> dict:
    model = YOLO(str(model_path), task="detect")
    metrics = model.val(
        data=str(data),
        split=split,
        imgsz=imgsz,
        batch=1,  # TFLite exports have a fixed batch size of 1
        plots=False,
        verbose=False,
    )
    box = metrics.box
    per_class = {
        metrics.names[int(c)]: round(float(ap50), 4)
        for c, ap50 in zip(box.ap_class_index, box.ap50)
    }
    speed = metrics.speed  # ms per image
    return {
        "model": model_path.name,
        "size_mb": round(model_path.stat().st_size / 1_000_000, 2),
        "precision": round(float(box.mp), 4),
        "recall": round(float(box.mr), 4),
        "mAP50": round(float(box.map50), 4),
        "mAP50_95": round(float(box.map), 4),
        "preprocess_ms": round(speed["preprocess"], 2),
        "inference_ms": round(speed["inference"], 2),
        "postprocess_ms": round(speed["postprocess"], 2),
        **fps_fields(speed["preprocess"], speed["inference"], speed["postprocess"]),
        "per_class_ap50": per_class,
    }


def write_report(results: list[dict], out: Path, split: str) -> None:
    out.mkdir(parents=True, exist_ok=True)
    columns = [
        "model", "size_mb", "precision", "recall", "mAP50", "mAP50_95",
        "preprocess_ms", "inference_ms", "postprocess_ms", "total_ms",
        "inference_fps", "end_to_end_fps",
    ]
    with open(out / "model_comparison.csv", "w", newline="") as f:
        writer = csv.DictWriter(f, fieldnames=columns, extrasaction="ignore")
        writer.writeheader()
        writer.writerows(results)

    classes = sorted({c for r in results for c in r["per_class_ap50"]})
    lines = [
        f"# Behaviour model comparison ({split} split)",
        "",
        "| Model | Size (MB) | Precision | Recall | mAP50 | mAP50-95 "
        "| PC inference (ms) | PC total (ms) | Inference FPS | End-to-end FPS |",
        "|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|",
    ]
    for r in results:
        lines.append(
            f"| {r['model']} | {r['size_mb']} | {r['precision']} | {r['recall']} "
            f"| {r['mAP50']} | {r['mAP50_95']} | {r['inference_ms']} "
            f"| {r['total_ms']} | {r['inference_fps']} | {r['end_to_end_fps']} |"
        )
    lines += ["", "## AP50 per class", "",
              "| Class | " + " | ".join(r["model"] for r in results) + " |",
              "|---|" + "---:|" * len(results)]
    for c in classes:
        lines.append(
            f"| {c} | "
            + " | ".join(str(r["per_class_ap50"].get(c, "-")) for r in results)
            + " |"
        )
    lines += ["", "FPS = 1000 / ms per image (batch 1). End-to-end includes "
              "pre-processing, inference and post-processing (NMS).",
              "PC latency is measured on this computer's CPU and is not "
              "representative of phone latency."]
    (out / "model_comparison.md").write_text("\n".join(lines), encoding="utf-8")
    (out / "model_comparison.json").write_text(json.dumps(results, indent=2))


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument(
        "--data",
        type=Path,
        default=ROOT.parent / "Model Training" / "clean_driver_dataset_final_split" / "data.yaml",
    )
    parser.add_argument("--split", default="test", choices=["train", "val", "test"])
    parser.add_argument("--imgsz", type=int, default=640)
    parser.add_argument("--models", type=Path, default=ROOT / "assets" / "models")
    parser.add_argument("--out", type=Path, default=ROOT / "tools" / "model_eval")
    parser.add_argument(
        "--report-only",
        action="store_true",
        help="Rebuild the report from model_comparison.json without re-running validation.",
    )
    args = parser.parse_args()

    if args.report_only:
        results = json.loads((args.out / "model_comparison.json").read_text())
        for r in results:
            r.update(fps_fields(r["preprocess_ms"], r["inference_ms"], r["postprocess_ms"]))
        write_report(results, args.out, args.split)
        print((args.out / "model_comparison.md").read_text(encoding="utf-8"))
        return

    models = sorted(args.models.glob("*.tflite"))
    if not models:
        raise SystemExit(f"No .tflite models found in {args.models}")
    results = []
    for path in models:
        print(f"Evaluating {path.name} on the {args.split} split...")
        # Models exported at a fixed size are named like yolo26n_fp32_416.
        suffix = path.stem.rsplit("_", 1)[-1]
        imgsz = int(suffix) if suffix.isdigit() else args.imgsz
        results.append(evaluate(path, args.data, args.split, imgsz))
        print(json.dumps({k: v for k, v in results[-1].items() if k != "per_class_ap50"}))
    write_report(results, args.out, args.split)
    print(f"\nReport written to {args.out / 'model_comparison.md'}")


if __name__ == "__main__":
    main()
