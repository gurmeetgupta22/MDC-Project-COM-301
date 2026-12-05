"""
Quick demo: Run YOLOv11 inference on sample road images.
Uses pre-trained COCO weights — no training needed.
Detects: cars, trucks, buses, persons, motorcycles, bicycles, traffic lights, etc.

Usage:
    python demo.py                        # runs on bundled sample images
    python demo.py --image path/to/img   # runs on your own image
"""

import argparse
import urllib.request
from pathlib import Path

# ── Download sample images if needed ──────────────────────────────────────────
SAMPLES = {
    "sample_road1.jpg": "https://images.unsplash.com/photo-1506521781263-d8422e82f27a?w=1280&q=80",
    "sample_road2.jpg": "https://images.unsplash.com/photo-1473445730015-841f29a9490b?w=1280&q=80",
}

def download_samples():
    sample_dir = Path("demo_images")
    sample_dir.mkdir(exist_ok=True)
    paths = []
    for name, url in SAMPLES.items():
        dest = sample_dir / name
        if not dest.exists():
            print(f"Downloading sample: {name}...")
            try:
                urllib.request.urlretrieve(url, dest)
            except Exception as e:
                print(f"  ⚠ Could not download {name}: {e}")
                continue
        paths.append(str(dest))
    return paths

# ── Main ──────────────────────────────────────────────────────────────────────
def run_demo(image_paths: list[str], model_size: str = "n"):
    from ultralytics import YOLO
    from PIL import Image
    import os

    print(f"\n🤖 Loading YOLOv11{model_size} (pre-trained on COCO)...")
    model = YOLO(f"yolo11{model_size}.pt")   # auto-downloads ~6MB nano weights

    output_dir = Path("demo_output")
    output_dir.mkdir(exist_ok=True)

    print(f"\n📸 Running inference on {len(image_paths)} image(s)...\n")
    for img_path in image_paths:
        if not Path(img_path).exists():
            print(f"  ⚠ File not found: {img_path}")
            continue

        print(f"  → {img_path}")
        results = model(img_path, conf=0.3)
        result  = results[0]

        # Print detections
        boxes = result.boxes
        if boxes is not None and len(boxes):
            for box in boxes:
                cls_name = model.names[int(box.cls)]
                conf     = float(box.conf)
                print(f"     Detected: {cls_name:20s}  confidence: {conf:.2%}")
        else:
            print("     No objects detected above confidence threshold.")

        # Save annotated image
        annotated = Image.fromarray(result.plot()[..., ::-1])
        out_name  = output_dir / (Path(img_path).stem + "_detected.jpg")
        annotated.save(out_name)
        print(f"     ✅ Saved → {out_name}\n")

    print(f"🎉 Demo complete! Annotated images saved in: {output_dir.resolve()}/")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description="YOLOv11 Road Demo")
    parser.add_argument("--image", "-i", nargs="+", help="Path(s) to image file(s)")
    parser.add_argument("--model", "-m", default="n",
                        choices=["n", "s", "m", "l", "x"],
                        help="Model size: n=nano(fastest) s m l x=xlarge (default: n)")
    args = parser.parse_args()

    if args.image:
        images = args.image
    else:
        print("No image specified — downloading sample road images...")
        images = download_samples()
        if not images:
            print("❌ Could not get sample images. Run with: python demo.py --image your_image.jpg")
            exit(1)

    run_demo(images, model_size=args.model)
