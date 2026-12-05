# NagarDristhi — AI Road Intelligence & Pothole Detection Platform

An end-to-end **Edge-AI Road Hazard Detection, Live Telemetry, & Civic Dispatch Platform** powered by **YOLOv11**, **FastAPI**, **WebSockets (30 FPS)**, and a **Flutter Mobile Dashcam App**.

---

## 👥 Authors

- **Gurmeet Gupta**
- **Pratham Dogra**
- **Vivaan Khajuria**

---

## ✨ Key Capabilities

1. **Real-Time 30 FPS Mobile Live Streaming (`mobile_app/`)**
   - Streams live camera frames (`YUV420` → `JPEG` in background Isolate) over WebSockets (`/ws/stream/ingest/{bus_id}`) with live GPS geotagging (`lat`, `lng`, `speed`).
   - Supports both **4G/5G Mobile Networks** (via public HTTPS/WSS tunnel in `start_public_hub.sh`) and **Local Wi-Fi** without needing the same network.
   - Continuous streaming mode with zero local video storage overhead.

2. **Decoupled YOLOv11 Edge Inference (`app.py`)**
   - Non-blocking 30 FPS video relay (`/ws/stream/view/{bus_id}`) paired with a continuous background YOLOv11 inference worker (`best.pt`).
   - Automatically captures **4-frame geotagged proof sets** whenever potholes with confidence `>= 0.50` are detected and files a complaint into the Supervision queue.

3. **Operations Web Dashboard (`index.html`, `scripts/`, `styles/`)**
   - **Monitoring**: Live 5-bus camera grid with clickable wide-screen Real-Time AI Inspector modal, live FPS, bounding-box telemetry, and geotagged video/image upload.
   - **Supervision & Dispatch**: Human-in-the-loop review queue with 4-proof inspection, digitally signed **PDF Notice** generation (`pdf_service.py`), and **SMTP Email Dispatch** (`email_service.py`) to civic authorities.

---

## 🛠️ Tech Stack

- **AI / Computer Vision**: Ultralytics YOLOv11 (`best.pt`), PyTorch, OpenCV, Pillow
- **Backend**: FastAPI, Uvicorn, WebSockets, ReportLab (PDF), SMTP
- **Frontend**: Vanilla JS SPA (`scripts/`, `styles/`), Lucide Icons
- **Mobile App**: Flutter (`camera`, `geolocator`, `image`, `image_picker`, `http`)
- **Streaming Gateway**: WebSockets + optional MediaMTX (`mediamtx/`)

---

## 🚀 Quick Start

### 1. Clone the Repository
```bash
git clone https://github.com/gurmeetgupta22/MDC-Project-COM-301.git
cd MDC-Project-COM-301
```

### 2. Backend & Web Dashboard Setup
```bash
python -m venv venv
source venv/bin/activate
pip install -r requirements.txt
```

Run locally:
```bash
./venv/bin/uvicorn app:app --host 0.0.0.0 --port 8000
```
Or launch with a public HTTPS/WSS tunnel (for 4G/5G mobile streaming):
```bash
./start_public_hub.sh
```
Open the printed URL (or `http://localhost:8000`) in your browser.

### 3. Mobile App Setup (Android APK)
A release APK can be built from `mobile_app/`:
```bash
cd mobile_app
flutter pub get
flutter build apk --release
```
Install `mobile_app/build/app/outputs/flutter-apk/app-release.apk` on your Android phone, open **Settings**, paste your server URL (e.g., `https://<your-tunnel>.lhr.life` or `http://<PC-IP>:8000`), select a Bus node, and start streaming.

---

## 📁 Project Structure

```text
MDC-Project/
├── app.py                  # FastAPI server, 30 FPS WebSockets, YOLOv11 worker, APIs
├── pdf_service.py          # Digitally signed ReportLab PDF complaint generator
├── email_service.py        # SMTP configuration & civic authority email dispatch
├── start_public_hub.sh     # Starts Uvicorn + public HTTPS/WSS tunnel
├── index.html              # Operations Dashboard SPA
├── scripts/                # Modular dashboard views & DataLayer
├── styles/                 # Dashboard styling
├── mobile_app/             # Flutter Android mobile dashcam app
├── mediamtx/               # MediaMTX RTSP/WebRTC configuration
├── best.pt                 # Trained YOLOv11 pothole detection weights
├── requirements.txt
├── .gitignore
└── README.md
```
