# NagarDristhi Mobile AI Hub (Flutter Application)

Mobile application for **NagarDristhi // AI Road Intelligence Platform**.
Turns your mobile phone into an edge transit sensor node for pothole detection, GPS geotagging, and live MediaMTX video streaming.

---

## Key Features

1. **Live Camera & Viewfinder HUD**:
   - Real-time targeting reticle and horizon alignment overlay.
   - Live telemetry: GPS latitude/longitude, speed (km/h), heading, altitude, and UTC timestamp.
   - Transit Bus node selector (Bus 1 - Bus 5).

2. **MediaMTX RTSP / WebRTC Stream Ingestion**:
   - Connects mobile camera stream to MediaMTX proxy (`rtsp://<server_ip>:8554/live/bus1`).
   - Browser dashboard receives the stream natively via WebRTC (WHEP) or HLS.
   - Continuous GPS telemetry heartbeat sent to the FastAPI backend.

3. **Geotagged Video Recording & AI Inference**:
   - Record road videos from your phone with precise GPS geotags and timestamps.
   - Uploads directly to NagarDristhi Edge-AI server (`POST /api/upload_stream_video`).
   - YOLO model automatically runs inference on the video.
   - Automatically captures **at least 4 high-resolution proof images**.
   - Automatically files an official civic complaint for potholes with **risk score > 0.50**.

4. **Complaint & Proof Dossier**:
   - Inspect all captured complaints with risk scores and verified digital signature (`NagarDrishti`).
   - Ready for human supervisor allowance in the web dashboard.

---

## How to Run

### 1. Ensure Dependencies
```bash
cd mobile_app
flutter pub get
```

### 2. Run on Device / Simulator
```bash
# Android Device / Emulator
flutter run -d android

# Chrome Web Preview
flutter run -d chrome

# Linux Desktop
flutter run -d linux
```

### 3. Server Configuration
In the mobile app's **Settings (⚙)** screen:
- **Server URL**: set to your computer's local IP, e.g. `http://192.168.1.50:8000` (or `http://10.0.2.2:8000` if using Android Emulator).
- **MediaMTX Host**: set to your computer's IP where MediaMTX is running.
- **RTSP Port**: `8554`
- **WebRTC Port**: `8889`
