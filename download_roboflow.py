"""
Download dataset from Roboflow Universe for Road Damage / Pothole Detection.
Dataset: https://universe.roboflow.com/salem-team/road-damage-pothole-only

Usage:
    python download_roboflow.py --api-key YOUR_ROBOFLOW_API_KEY
    python download_roboflow.py --api-key YOUR_ROBOFLOW_API_KEY --version 1
"""

import argparse
import sys

def download(api_key: str, workspace: str = "salem-team", project_name: str = "road-damage-pothole-only", version_num: int = 1):
    try:
        from roboflow import Roboflow
    except ImportError:
        print("Roboflow library not found. Please install it using: pip install roboflow")
        sys.exit(1)

    print(f"Connecting to Roboflow workspace '{workspace}', project '{project_name}', version {version_num}...")
    rf = Roboflow(api_key=api_key)
    project = rf.workspace(workspace).project(project_name)
    version = project.version(version_num)

    # Download in YOLOv11 / YOLOv8 format (standard PyTorch YOLO TXT format with data.yaml)
    print("Downloading dataset in YOLOv11 format...")
    dataset = version.download("yolov11")
    print(f"\n✅ Dataset downloaded successfully!")
    print(f"Dataset location: {dataset.location}")
    print(f"You can find data.yaml in: {dataset.location}/data.yaml")

if __name__ == "__main__":
    parser = argparse.ArgumentParser(description="Download Roboflow Dataset for Pothole Detection")
    parser.add_argument("--api-key", type=str, required=True, help="Your Roboflow API Key (get from https://app.roboflow.com/)")
    parser.add_argument("--workspace", type=str, default="salem-team", help="Roboflow workspace name (default: salem-team)")
    parser.add_argument("--project", type=str, default="road-damage-pothole-only", help="Roboflow project name (default: road-damage-pothole-only)")
    parser.add_argument("--version", type=int, default=1, help="Dataset version (default: 1)")
    args = parser.parse_args()

    download(api_key=args.api_key, workspace=args.workspace, project_name=args.project, version_num=args.version)
