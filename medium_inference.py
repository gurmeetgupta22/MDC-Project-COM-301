import os
import threading
from pathlib import Path
from PIL import Image
from ultralytics import YOLO

_model = None
_model_weights = None
_inference_lock = threading.Lock()

def find_best_weights() -> str:
    base_dir = Path(__file__).resolve().parent
    candidates = [
        "best.pt",
        "weights/best.pt",
        "runs/detect/train/weights/best.pt",
        "runs/detect/pothole_yolo11/weights/best.pt",
        "yolo11m.pt",
        "yolo11n.pt",
    ]
    for candidate in candidates:
        path = base_dir / candidate
        if path.exists():
            return str(path)
    return str(base_dir / "yolo11m.pt")

def medium_inference(image_or_path, weights_path: str = None):
    """
    Run inference on an image (PIL Image or file path) using YOLOv11m / best weights.
    Returns: annotated PIL Image.
    """
    if weights_path is None:
        weights_path = find_best_weights()

    global _model, _model_weights
    with _inference_lock:
        if _model is None or _model_weights != weights_path:
            import torch
            if not torch.cuda.is_available():
                torch.set_num_threads(min(4, os.cpu_count() or 1))
                try:
                    torch.set_num_interop_threads(1)
                except RuntimeError:
                    pass
            _model = YOLO(weights_path)
            _model_weights = weights_path
        results = _model(image_or_path)

    for r in results:
        im_bgr = r.plot()
        im_rgb = Image.fromarray(im_bgr[..., ::-1])
        return im_rgb


def medium_detect(image_or_path, weights_path: str = None, conf: float = 0.25):
    """Run the PC medium model and return plotted image plus normalized detections."""
    if weights_path is None:
        weights_path = find_best_weights()
    global _model, _model_weights
    with _inference_lock:
        if _model is None or _model_weights != weights_path:
            import torch
            if not torch.cuda.is_available():
                torch.set_num_threads(min(4, os.cpu_count() or 1))
                try:
                    torch.set_num_interop_threads(1)
                except RuntimeError:
                    pass
            _model = YOLO(weights_path)
            _model_weights = weights_path
        result = _model(image_or_path, conf=conf, verbose=False)[0]
    annotated = Image.fromarray(result.plot()[..., ::-1])
    width, height = result.orig_shape[1], result.orig_shape[0]
    detections = []
    if result.boxes is not None:
        for box in result.boxes:
            x1, y1, x2, y2 = box.xyxy[0].tolist()
            detections.append({"confidence": float(box.conf[0]),
                               "box": [x1 / width, y1 / height, x2 / width, y2 / height]})
    return annotated, detections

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
