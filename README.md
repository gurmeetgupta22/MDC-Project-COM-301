# NagarDristhi — AI Road Intelligence & Pothole Detection Platform

An end-to-end **Edge-AI Road Hazard Detection, Live Telemetry, & Civic Dispatch Platform** powered by **YOLOv11**, **FastAPI**, **WebSockets (30 FPS)**, and a **Flutter Mobile Dashcam App**.

---

## 👥 Authors

- **Gurmeet Gupta**
- **Pratham Dogra**
- **Vivaan Khajuria**

---

## ✨ Key Capabilities

1. **Low-Latency Mobile Live Streaming (`mobile_app/`)**
   - Streams medium-resolution camera frames (`YUV420` → `JPEG` in a background isolate) over WebSockets (`/ws/stream/ingest/{bus_id}`) with live GPS geotagging (`lat`, `lng`, `speed`).
   - Supports both **4G/5G Mobile Networks** (via public HTTPS/WSS tunnel in `start_public_hub.sh`) and **Local Wi-Fi** without needing the same network.
   - Continuous streaming mode with zero local video storage overhead.

2. **Decoupled YOLOv11 Edge Inference (`app.py`)**
   - Forwards camera JPEGs unchanged to viewers while a background worker analyzes sampled frames from the latest image (`best.pt`); video-relay FPS and actual model-inference FPS are reported separately.
   - Automatically captures **4-frame geotagged proof sets** whenever potholes with confidence `>= 0.50` are detected and files a complaint into the Supervision queue.

3. **Operations Web Dashboard (`index.html`, `scripts/`, `styles/`)**
   - **Monitoring**: Live 5-bus camera grid with clickable wide-screen Real-Time AI Inspector modal, live FPS, bounding-box telemetry, and geotagged video/image upload.
   - **Supervision & Dispatch**: Human-in-the-loop review queue with 4-proof inspection, digitally signed **PDF Notice** generation (`pdf_service.py`), and **SMTP Email Dispatch** (`email_service.py`) to civic authorities.

---

## 🛠️ Tech Stack

- **AI / Computer Vision**: Ultralytics YOLOv11 (`best.pt`), PyTorch, OpenCV, Pillow
- **Backend**: FastAPI, Uvicorn, WebSockets, ReportLab (PDF), SMTP
- **Frontend**: Vanilla JS SPA (`scripts/`, `styles/`), Lucide Icons
- **Mobile App**: Flutter (`flutter_webrtc`, `geolocator`, `image_picker`, `http`)
- **Streaming Gateway**: MediaMTX WHIP/WHEP over WebRTC with an RTSP source for YOLO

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

Run locally (start MediaMTX in one terminal and the API in another):
```bash
./mediamtx/mediamtx ./mediamtx/mediamtx.yml
./venv/bin/uvicorn app:app --host 0.0.0.0 --port 8000
```
For the tunnel deployment, MediaMTX and FastAPI start together:
```bash
MEDIAMTX_PUBLIC_HOST=<public-ip-or-dns> ./start_public_hub.sh
```
Open the printed URL in the browser and set the same URL in the mobile app's **Server URL** field. The HTTPS tunnel carries WHIP/WHEP signaling; the phone and browser send WebRTC media directly to MediaMTX. Forward inbound **UDP 8189** and **TCP 8189** to the server and set `MEDIAMTX_PUBLIC_HOST` to the public address. RTSP port 8554 is used locally by the backend and should not be exposed publicly.

### 3. Mobile App Setup (Android APK)
A release APK can be built from `mobile_app/`:
```bash
cd mobile_app
flutter pub get
flutter build apk --release
```
Install `mobile_app/build/app/outputs/flutter-apk/app-release.apk` on your Android phone, open **Settings**, paste your server URL (e.g., `https://<your-tunnel>.lhr.life` or `http://<PC-IP>:8000`), select a Bus node, and start streaming. The phone publishes H.264 video; MediaMTX relays it to the dashboard and YOLO reads the same stream through RTSP.

---

## 📁 Project Structure

```text
MDC-Project/
├── app.py                  # FastAPI server, MediaMTX signaling proxy, RTSP YOLO worker, APIs
├── pdf_service.py          # Digitally signed ReportLab PDF complaint generator
├── email_service.py        # SMTP configuration & civic authority email dispatch
├── start_public_hub.sh     # Starts MediaMTX, Uvicorn + public HTTPS tunnel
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
