# NagarDristhi — AI Road Intelligence & Pothole Detection Platform

An end-to-end **Edge-AI Road Hazard Detection, Live Telemetry, & Civic Dispatch Platform** powered by **YOLOv11**, **FastAPI**, **MediaMTX WebRTC**, and a **Flutter Mobile Dashcam App**.

---

## 👥 Authors

- **Gurmeet Gupta**
- **Pratham Dogra**
- **Vivaan Khajuria**

---

## ✨ Key Capabilities

1. **Low-Latency Mobile Live Streaming (`mobile_app/`)**
   - Publishes rear-camera H.264 over WebRTC WHIP to MediaMTX and sends GPS telemetry to the backend.
   - MediaMTX relays the same encoded stream to the dashboard over WHEP and exposes RTSP to the YOLO worker.
   - Supports **4G/5G** through the public signaling tunnel and **Local Wi-Fi** without per-frame JPEG conversion or upload.

2. **On-Device Customer Reports (`mobile_app/`)**
   - Sends selected road images and videos to the FastAPI server for analysis with the shared Python YOLO medium inference code; videos are sampled at evenly spaced timestamps, up to 40 frames.
   - Shows up to four annotated JPEG proofs and asks for the customer's details, capture location, and explicit consent. The original image/video is never uploaded.
   - Sends only the approved report metadata and proof JPEGs to the dashboard. Reports require supervisor validation before a complaint and PDF can be filed.

3. **Operations Web Dashboard (`index.html`, `scripts/`, `styles/`)**
   - **Monitoring**: Live 5-bus camera grid with clickable wide-screen Real-Time AI Inspector modal, live FPS, and bounding-box telemetry.
   - **Customer Reports**: Review Python YOLO medium evidence, inspect the pinned location, validate or reject reports, and create formal complaints/PDFs only after validation.
   - **Supervision & Dispatch**: Human-in-the-loop review queue with 4-proof inspection, digitally signed **PDF Notice** generation (`pdf_service.py`), and **SMTP Email Dispatch** (`email_service.py`) to civic authorities.

---

## 🛠️ Tech Stack

- **AI / Computer Vision**: Ultralytics YOLOv11 (`best.pt`), PyTorch, OpenCV, Pillow
- **Backend**: FastAPI, Uvicorn, WebSockets, ReportLab (PDF), SMTP
- **Frontend**: Vanilla JS SPA (`scripts/`, `styles/`), Lucide Icons
- **Mobile App**: Flutter (`flutter_webrtc`, `image_picker`, `geolocator`, `http`)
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
Install `mobile_app/build/app/outputs/flutter-apk/app-release.apk` on your Android phone, open **Settings**, paste your server URL (e.g., `https://<your-tunnel>.lhr.life` or `http://<PC-IP>:8000`), select a Bus node, and start streaming. The phone publishes H.264 video; MediaMTX relays it to the dashboard and YOLO reads the same stream through RTSP. The app also includes its 19.8 MB local model for customer image/video analysis.

Build the Android app bundle for Play Store distribution with:
```bash
flutter build appbundle --release
```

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
