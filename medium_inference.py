import os
from pathlib import Path
from PIL import Image
from ultralytics import YOLO

def find_best_weights() -> str:
    candidates = [
        "best.pt",
        "weights/best.pt",
        "runs/detect/train/weights/best.pt",
        "runs/detect/pothole_yolo11/weights/best.pt",
        "yolo11m.pt",
        "yolo11n.pt",
    ]
    for p in candidates:
        if os.path.exists(p):
            return p
    return "yolo11m.pt"

def medium_inference(image_or_path, weights_path: str = None):
    """
    Run inference on an image (PIL Image or file path) using YOLOv11m / best weights.
    Returns: annotated PIL Image.
    """
    if weights_path is None:
        weights_path = find_best_weights()

    model = YOLO(weights_path)
    results = model(image_or_path)

    for r in results:
        im_bgr = r.plot()
        im_rgb = Image.fromarray(im_bgr[..., ::-1])
        return im_rgb

if __name__ == "__main__":
    # Test on an image from the test set if available
    test_dir = Path("Road-Damage-Pothole-Only-1/test/images")
    if test_dir.exists():
        sample_images = list(test_dir.glob("*.jpg"))
        if sample_images:
            sample_img = str(sample_images[0])
            print(f"Running inference on test sample: {sample_img}")
            output_img = medium_inference(sample_img)
            os.makedirs("test_output", exist_ok=True)
            output_img.save("test_output/medium_test_result.jpg")
            print("✅ Saved result to test_output/medium_test_result.jpg")
        else:
            print("No test images found in Road-Damage-Pothole-Only-1/test/images")
    else:
        print("Dataset directory Road-Damage-Pothole-Only-1/test/images not found.")