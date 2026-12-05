"""
Test Pothole Detection Model
=============================
Tests trained YOLOv11 model (best.pt) on pothole images and saves visualized results.

Usage:
    python test_pothole.py                                # tests 5 sample images from test set
    python test_pothole.py --image path/to/pothole.jpg    # tests your custom image
    python test_pothole.py --weights best.pt              # specify custom weights path
"""

import argparse
import os
import random
from pathlib import Path
from PIL import Image
from ultralytics import YOLO

def find_model_weights(preferred: str = None) -> str:
    if preferred and os.path.exists(preferred):
        return preferred
    candidates = [
        "best.pt",
        "weights/best.pt",
        "runs/detect/train/weights/best.pt",
        "runs/detect/pothole_yolo11/weights/best.pt",
        "yolo11m.pt",
        "yolo11n.pt",
    ]
    for c in candidates:
        if os.path.exists(c):
            return c
    return "yolo11n.pt"

def run_test(image_path: str = None, weights_path: str = None, conf: float = 0.25, count: int = 5):
    weights = find_model_weights(weights_path)
    print(f"\n🔍 Loading model weights: {weights}")
    model = YOLO(weights)

    out_dir = Path("test_output")
    out_dir.mkdir(exist_ok=True)

    test_images = []
    if image_path:
        if not os.path.exists(image_path):
            print(f"❌ Error: Image '{image_path}' not found.")
            return
        test_images = [image_path]
    else:
        dataset_test_dir = Path("Road-Damage-Pothole-Only-1/test/images")
        if dataset_test_dir.exists():
            all_imgs = list(dataset_test_dir.glob("*.jpg"))
            if all_imgs:
                test_images = [str(p) for p in random.sample(all_imgs, min(count, len(all_imgs)))]
                print(f"📁 Selected {len(test_images)} test images from {dataset_test_dir}")
        if not test_images:
            # Fall back to demo images if test set not found
            demo_imgs = list(Path("demo_images").glob("*.jpg"))
            test_images = [str(p) for p in demo_imgs]

    if not test_images:
        print("❌ No images found to test. Specify an image with: python test_pothole.py --image <path>")
        return

    print(f"\n🚀 Running pothole detection inference (confidence threshold: {conf})...\n" + "─" * 60)
    for idx, img_p in enumerate(test_images, 1):
        filename = Path(img_p).name
        results = model(img_p, conf=conf, verbose=False)
        result = results[0]

        detections = []
        if result.boxes is not None:
            for box in result.boxes:
                cls_name = model.names[int(box.cls)]
                confidence = float(box.conf)
                detections.append((cls_name, confidence))

        print(f"[{idx}/{len(test_images)}] {filename}")
        if detections:
            for name, score in detections:
                print(f"   ⚠️ Detected: {name.upper()} (Confidence: {score:.1%})")
        else:
            print("   ⚪ No objects detected above threshold.")

        # Save annotated image
        annotated_bgr = result.plot()
        annotated_rgb = Image.fromarray(annotated_bgr[..., ::-1])
        dest_path = out_dir / f"detected_{filename}"
        annotated_rgb.save(dest_path)
        print(f"   💾 Saved annotated image: {dest_path}\n")

    print("─" * 60)
    print(f"✅ Testing complete! All annotated images are saved in: {out_dir.resolve()}/")

if __name__ == "__main__":
    parser = argparse.ArgumentParser(description="Test YOLOv11 Pothole Model")
    parser.add_argument("--image", type=str, default=None, help="Path to single image to test")
    parser.add_argument("--weights", type=str, default=None, help="Path to model weights (defaults to best.pt)")
    parser.add_argument("--conf", type=float, default=0.25, help="Confidence threshold (default: 0.25)")
    parser.add_argument("--count", type=int, default=5, help="Number of random test images to run (default: 5)")
    args = parser.parse_args()

    run_test(image_path=args.image, weights_path=args.weights, conf=args.conf, count=args.count)
