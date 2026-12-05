"""
NagarDristhi - Video / Car Dashcam Pothole Detection CLI
==========================================================
Runs YOLOv11 pothole model on video footage (car dashcam, road inspection),
draws real-time bounding boxes, and exports an annotated output video.

Usage:
    python test_video.py --video path/to/dashcam.mp4
    python test_video.py --video path/to/dashcam.mp4 --conf 0.25 --output output.mp4
"""

import argparse
import os
import sys
import time
from pathlib import Path
import cv2
from ultralytics import YOLO

def find_weights():
    candidates = [
        "best.pt",
        "weights/best.pt",
        "runs/detect/train/weights/best.pt",
        "runs/detect/pothole_yolo11/weights/best.pt",
        "yolo11m.pt",
        "yolo11n.pt"
    ]
    for c in candidates:
        if os.path.exists(c):
            return c
    return "yolo11n.pt"

def process_video(video_path: str, weights_path: str = None, conf: float = 0.25, output_path: str = None):
    if not os.path.exists(video_path):
        print(f"❌ Error: Video file '{video_path}' not found.")
        sys.exit(1)

    weights = weights_path if (weights_path and os.path.exists(weights_path)) else find_weights()
    print(f"\n🤖 Loading YOLO model weights: {weights}")
    model = YOLO(weights)

    cap = cv2.VideoCapture(video_path)
    if not cap.isOpened():
        print(f"❌ Error: Could not open video file '{video_path}'.")
        sys.exit(1)

    width  = int(cap.get(cv2.CAP_PROP_FRAME_WIDTH))
    height = int(cap.get(cv2.CAP_PROP_FRAME_HEIGHT))
    fps    = cap.get(cv2.CAP_PROP_FPS) or 30.0
    total_frames = int(cap.get(cv2.CAP_PROP_FRAME_COUNT))
    duration_sec = total_frames / fps if fps else 0

    if not output_path:
        stem = Path(video_path).stem
        os.makedirs("test_output", exist_ok=True)
        output_path = f"test_output/detected_{stem}.mp4"

    fourcc = cv2.VideoWriter_fourcc(*'mp4v')
    out = cv2.VideoWriter(output_path, fourcc, fps, (width, height))

    print(f"\n🚗 Processing Dashcam Video: {video_path}")
    print(f"   Resolution: {width}x{height} | FPS: {fps:.1f} | Total Frames: {total_frames} (~{duration_sec:.1f}s)")
    print(f"   Confidence Threshold: {conf}")
    print(f"   Output will be saved to: {output_path}\n" + "─" * 60)

    start_time = time.time()
    frame_count = 0
    potholes_detected_total = 0
    frames_with_potholes = 0

    while True:
        ret, frame = cap.read()
        if not ret:
            break

        frame_count += 1
        results = model(frame, conf=conf, verbose=False)
        result = results[0]

        potholes_in_frame = 0
        if result.boxes is not None:
            for box in result.boxes:
                cls_name = model.names[int(box.cls)]
                if "pothole" in cls_name.lower():
                    potholes_in_frame += 1

        if potholes_in_frame > 0:
            frames_with_potholes += 1
            potholes_detected_total += potholes_in_frame

        # Render annotated frame
        annotated_frame = result.plot()

        # Add HUD overlay with dashcam telemetry
        curr_time = frame_count / fps
        hud_text = f"NAGARDRISTHI AI | {curr_time:.1f}s | Potholes this frame: {potholes_in_frame}"
        cv2.putText(annotated_frame, hud_text, (20, 40), cv2.FONT_HERSHEY_SIMPLEX, 0.9, (0, 200, 255), 2, cv2.LINE_AA)

        out.write(annotated_frame)

        if frame_count % 30 == 0 or frame_count == total_frames:
            progress = (frame_count / total_frames) * 100 if total_frames else 0
            elapsed = time.time() - start_time
            fps_proc = frame_count / elapsed if elapsed else 0
            print(f"  Frame {frame_count}/{total_frames} ({progress:.1f}%) | Speed: {fps_proc:.1f} fps | Potholes: {potholes_detected_total}", end="\r")

    cap.release()
    out.release()

    total_time = time.time() - start_time
    print("\n" + "─" * 60)
    print("✅ Video Analysis Complete!")
    print(f"   Frames Processed: {frame_count}")
    print(f"   Frames with Potholes: {frames_with_potholes}")
    print(f"   Total Pothole Instances: {potholes_detected_total}")
    print(f"   Processing Time: {total_time:.2f}s ({frame_count / total_time:.1f} fps)")
    print(f"   Annotated Video Saved: {output_path}")

if __name__ == "__main__":
    parser = argparse.ArgumentParser(description="Run YOLO Pothole Detection on Video")
    parser.add_argument("--video", type=str, required=True, help="Path to input video file (e.g. dashcam.mp4)")
    parser.add_argument("--weights", type=str, default=None, help="Path to weights file (default: best.pt)")
    parser.add_argument("--conf", type=float, default=0.25, help="Confidence threshold (default: 0.25)")
    parser.add_argument("--output", type=str, default=None, help="Output video destination path")
    args = parser.parse_args()

    process_video(args.video, args.weights, args.conf, args.output)
