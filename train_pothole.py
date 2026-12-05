"""
Train YOLOv11 on Road Damage / Pothole dataset.

Usage:
    python train_pothole.py --data road-damage-pothole-only-1/data.yaml --epochs 50 --model yolo11n.pt
    python train_pothole.py --data road-damage-pothole-only-1/data.yaml --epochs 64 --model yolo11m.pt
"""

import argparse
import os
import torch
from ultralytics import YOLO

def train(data_yaml: str, model_weights: str = "yolo11n.pt", epochs: int = 50, imgsz: int = 640, batch: int = 16):
    if not os.path.exists(data_yaml):
        raise FileNotFoundError(f"data.yaml not found at '{data_yaml}'. Please check the path.")

    device = "cuda" if torch.cuda.is_available() else "cpu"
    print(f"Using device: {device} (CUDA available: {torch.cuda.is_available()})")
    print(f"Loading base model: {model_weights}...")
    model = YOLO(model_weights)

    print(f"Starting training on {data_yaml} for {epochs} epochs...")
    results = model.train(
        data=data_yaml,
        epochs=epochs,
        imgsz=imgsz,
        batch=batch if torch.cuda.is_available() else 4,
        device=device,
        project="runs/detect",
        name="pothole_yolo11"
    )

    print("\n✅ Training Complete!")
    best_weights = os.path.join(results.save_dir, "weights", "best.pt")
    print(f"Best model weights saved to: {best_weights}")
    print("You can copy these weights to your inference or configure app.py to use them.")

if __name__ == "__main__":
    parser = argparse.ArgumentParser(description="Train YOLOv11 on Pothole Dataset")
    parser.add_argument("--data", type=str, required=True, help="Path to data.yaml from Roboflow")
    parser.add_argument("--model", type=str, default="yolo11n.pt", help="Base model weights (e.g. yolo11n.pt, yolo11m.pt, yolo11l.pt)")
    parser.add_argument("--epochs", type=int, default=50, help="Number of training epochs")
    parser.add_argument("--imgsz", type=int, default=640, help="Image size (default: 640)")
    parser.add_argument("--batch", type=int, default=16, help="Batch size")
    args = parser.parse_args()

    train(data_yaml=args.data, model_weights=args.model, epochs=args.epochs, imgsz=args.imgsz, batch=args.batch)
