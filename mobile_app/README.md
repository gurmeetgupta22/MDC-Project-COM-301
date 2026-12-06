# NagarDristhi Mobile AI Hub (Flutter Application)

Mobile application for **NagarDristhi // AI Road Intelligence Platform**.
Turns your mobile phone into an edge transit sensor node for pothole detection, GPS geotagging, and live MediaMTX video streaming.

---

## Key Features

1. **Live Camera & Viewfinder HUD**:
   - Real-time targeting reticle and horizon alignment overlay.
   - Live telemetry: GPS latitude/longitude, speed (km/h), heading, altitude, and UTC timestamp.
   - Transit Bus node selector (Bus 1 - Bus 5).

2. **Encoded Live Video**:
   - Publishes the rear camera as H.264 over WebRTC WHIP to MediaMTX; no per-frame JPEG conversion or upload.
   - MediaMTX relays the same video to the dashboard over WHEP and exposes it to YOLO over RTSP.
   - Continuous GPS telemetry heartbeat sent to the FastAPI backend.

3. **Customer Reports**:
   - Upload a selected image or video to the FastAPI server, where the same cached Python YOLO medium model used by the PC environment analyzes the image or up to 40 evenly spaced video frames.
   - Review up to four annotated proof JPEGs, then enter your name, comments, and the media's capture location.
   - The app previews up to four annotated proof JPEGs. With explicit consent, report details and proofs are submitted for supervisor review; the original media is analyzed in memory/staging and discarded after analysis.
   - The dashboard's **Customer Reports** section lets a supervisor validate or reject the evidence. A formal complaint and PDF are created only after validation.

4. **Complaint & Proof Dossier**:
   - Inspect all captured complaints with risk scores and verified digital signature (`NagarDrishti`).
   - Live-stream evidence continues through the existing dashboard supervision flow.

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
In the mobile app's **Settings (⚙)** screen, set **Server URL** to FastAPI (a tunnel URL works for signaling). On the server, set `MEDIAMTX_PUBLIC_HOST` to its public IP/DNS name and forward inbound UDP and TCP port `8189` to the server. `start_public_hub.sh` starts the bundled MediaMTX and FastAPI services; MediaMTX's RTSP port `8554` remains local for the YOLO worker.

### 4. Build Android Release Files
```bash
cd mobile_app
flutter build apk --release
flutter build appbundle --release
```
