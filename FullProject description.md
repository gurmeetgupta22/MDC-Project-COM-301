# NagarDristhi — Full Project Description

## 1. Project overview

NagarDristhi is a road-hazard monitoring and civic reporting platform whose primary interface is a browser-based operations dashboard. Bus dashcams are the intended source of the main live monitoring footage. The platform also includes a separate Flutter demo app for customer-submitted image/video reports and for demonstrating mobile camera streaming. The backend uses Ultralytics YOLO to analyze footage, stores evidence and location data, and provides a human supervisor review step before a customer report becomes a formal complaint.

The project keeps the monitoring dashboard and mobile app as separate clients of the backend. The dashboard is the main operations product for viewing bus footage, live detections, evidence, and complaints. The mobile app is not the production bus dashcam system; it demonstrates customer reporting and can act as a sample WHIP video publisher.

The system has three distinct media workflows:

1. **Primary bus-monitoring workflow:** bus dashcams provide live footage to the streaming/inference backend. MediaMTX makes the stream available to YOLO and to the dashboard for live viewing. The dashboard displays the fleet and detection status and supports human operations review.
2. **Customer report workflow:** a customer chooses an image or video in the separate mobile demo app. The original media is uploaded to FastAPI for Python YOLO analysis. For a video, the backend samples up to 40 frames. It returns analysis totals and up to four annotated proof images. If the customer provides report details and consents, the app submits the report and proof images to the dashboard’s Customer Reports queue.
3. **Mobile live-stream demonstration:** the Flutter app can publish its rear camera to MediaMTX over WebRTC WHIP as a demonstration of a streaming client. This demonstrates the same transport path, but it is not the intended production source of bus footage.

Customer image/video analysis calls `medium_inference.py`; live stream analysis uses the backend’s cached model loader in `app.py`.

```mermaid
flowchart LR
    Bus[Bus dashcams<br/>primary live source] --> MTX[MediaMTX]
    MTX -->|RTSP| YOLO[FastAPI + Python YOLO]
    MTX -->|WHEP playback| DASH[Operations dashboard]
    YOLO -->|detections, telemetry, proofs| DASH
    USER[Customer] -->|image/video report| MOBILE[Flutter demo app]
    MOBILE -->|upload media for analysis| API[FastAPI report API]
    API -->|YOLO results and proof previews| MOBILE
    MOBILE -->|consented report + proofs| API
    API -->|pending report| DASH
    DASH -->|validate / reject, then file complaint| API
```

### Intended architecture versus current demo implementation

The production role of live monitoring is bus dashcam footage flowing to the dashboard through the server/MediaMTX stack. The current repository implements the MediaMTX publisher and stream registration path and uses the Flutter app as its demonstrator. A dedicated bus-dashcam hardware adapter or installation/management client is not present in this repository, so connecting a real bus camera requires configuring it to publish to a MediaMTX path and registering that path with the backend. Customer media reporting is implemented separately and does not depend on a live bus stream.

## 2. Main components

| Component | Main files | Responsibility |
|---|---|---|
| FastAPI backend | `app.py` | HTTP APIs, media analysis, stream registration, telemetry, report and complaint state, static dashboard serving |
| Customer media inference | `medium_inference.py` | Finds the available YOLO weights, caches a model, returns annotated images and detections |
| Live video relay | `mediamtx/mediamtx.yml`, `start_public_hub.sh` | Routes WHIP/WHEP WebRTC sessions and exposes a local RTSP source for inference |
| Browser dashboard | `index.html`, `scripts/`, `styles/` | Monitoring, evidence, report review, complaints, supervision, heatmap, and model testing views |
| Mobile demo app | `mobile_app/lib/` | Demonstrates camera streaming; lets customer users select media, submit reports, configure the API URL, and view complaint history |
| PDF generation | `pdf_service.py` | Creates formatted complaint notices with report details and proof images |
| Email dispatch | `email_service.py` | SMTP configuration, connection testing, and complaint notice delivery |
| Model and training tools | `best.pt`, `train_pothole.py`, `test_pothole.py`, `demo.py` | Trained model weights and scripts for training, testing, and demonstrations |

## 3. Customer image/video report flow

### 3.1 Select and analyze media in the mobile app

`CustomerReportScreen` in `mobile_app/lib/screens/customer_report_screen.dart` lets a user select a supported image or video. It uploads the file bytes to `POST /api/customer-reports/analyze` through `ApiService.analyzeCustomerMedia`.

The uploaded file is sent to the server **before** the user gives consent to save a report. The server temporarily stages the image or video, runs analysis, then removes the staged original. Consent is checked later, when the app submits report details and proof images for storage.

### 3.2 Python YOLO medium analysis

`app.py` calls `medium_inference.medium_detect`. `find_best_weights()` searches relative to the Python script directory, preferring `best.pt`, then the configured training weight locations, then `yolo11m.pt` and `yolo11n.pt`. With the current repository layout, `best.pt` is present and is selected first.

- **Image:** the staged original file path is passed directly to YOLO, preserving its EXIF orientation.
- **Video:** OpenCV decodes the video and chooses evenly spaced frames, up to 40. Each sampled frame is analyzed by the same cached Python model.
- **Detection threshold:** customer-media analysis uses confidence `0.25`.
- **Proof selection:** frames with detections are ranked by confidence. The best four are returned, in timestamp order, as annotated JPEGs encoded in Base64.
- **Analysis response:** includes frame count, detection count, peak confidence, model label, selected weight filename, confidence threshold, and the proof images with timestamps and confidence values.

The mobile client checks that the response includes a weights filename and threshold. If those fields are missing, it reports that the connected server is running an older analysis API instead of presenting that response as a valid “no potholes” result.

### 3.3 Review and consent in the mobile app

If detections are returned, the app previews the proof JPEGs and collects:

- Customer name
- Road address or location description
- Optional comments
- Latitude and longitude
- Explicit consent

The capture location is entered manually by default because an old image/video may not have been captured at the phone’s current location. The user can explicitly use current phone GPS if a real GPS fix is available. Simulated fallback coordinates are not treated as a verified GPS fix for this action.

The app validates required details and coordinates before submission. It sends the report JSON and matching proof files to `POST /api/customer-reports`. The backend validates consent, field lengths, coordinates, proof count, image validity, and proof size, then stores the proof JPEGs and creates a `pending_review` customer report.

### 3.4 Supervisor review and complaint creation

The dashboard’s Customer Reports view loads `GET /api/customer-reports` and refreshes periodically. A report card shows customer details, comments, frame and detection counts, confidence, a map link, and proof images.

- **Mark valid:** `POST /api/customer-reports/{report_id}/review` changes the report from `pending_review` to `validated`.
- **Reject:** the same endpoint changes its status to `rejected`.
- **File complaint:** only a validated report can call `POST /api/customer-reports/{report_id}/file-complaint`. The backend creates a complaint, generates its PDF, links the complaint and PDF URL to the customer report, and changes its status to `complaint_filed`.
- Complaint filing is idempotent: a report that already has a linked complaint returns that existing complaint rather than creating another.

## 4. Primary monitoring: bus dashcam streams and inference

### 4.1 Bus dashcams as the intended live footage source

In the main deployment, cameras mounted in buses provide the live road footage monitored by the operations dashboard. MediaMTX receives/publishes a stream path for each bus. The backend reads its local RTSP form for inference, while the browser dashboard reads the corresponding WHEP stream. The dashboard—not the mobile app—is the main operator interface for fleet monitoring.

The backend API supports stream registration and MediaMTX signaling, but this repository does not include a dedicated bus dashcam hardware integration. The same MediaMTX path can be demonstrated using the mobile app as a WHIP publisher.

### 4.2 Mobile live-stream demonstration

`HomeStreamScreen` is a demo publisher, not the core dashboard and not the required production bus camera. It initializes the phone's rear-facing camera, requests location tracking, checks `/health`, and lets the demonstrator choose one of five sample bus IDs. Starting a demo stream registers the selected path with `POST /api/stream/register`, then `MediaMtxLiveStreamService`:

1. Captures camera video at an ideal 640×480 resolution and 30 fps.
2. Creates a WebRTC peer connection and selects an H.264 video codec.
3. Sends the WHIP SDP offer through the FastAPI proxy to MediaMTX.
4. Tracks ICE/peer state and retries after disconnections.

For this demo stream, the app sends a GPS/speed heartbeat every four seconds and refreshes stream telemetry about once per second. Stopping the demo stream stops the peer connection and unregisters that sample bus path.

`LocationService` uses phone GPS when enabled and permission is granted. Otherwise, it produces simulated fallback telemetry around Srinagar for demonstration. The UI labels whether the fix is real or a fallback.

### 4.3 MediaMTX and server-side live analysis

FastAPI proxies WHIP/WHEP signaling under `/api/mediamtx/live/{bus_path}/{protocol}`. MediaMTX relays WebRTC media and exposes the registered path as an RTSP stream, normally `rtsp://127.0.0.1:8554/live/{bus_id}`.

When a bus is registered, `app.py` starts a per-bus inference worker. The worker:

- Reads the RTSP stream through Ultralytics’ stream loader.
- Uses the cached model from `get_model()` and runs live inference at confidence `0.35` with a reduced image size on CPU.
- Publishes detections, confidence, FPS, and proof-buffer information through `/api/stream/telemetry/{bus_id}`.
- Buffers pothole detections at confidence `0.50` or higher.
- Saves the latest four evidence frames once the buffer reaches four frames, with a 20-second cooldown between automatic proof sets.
- Creates proof records and a complaint record, then attempts to generate a PDF.

The browser dashboard subscribes to live playback over WHEP and can show a larger stream inspector with telemetry and detection details. This is the main live operations view for bus footage.

## 5. Browser dashboard views

The dashboard is a single-page application. `scripts/app.js` initializes each view, handles navigation and shared modals, maintains the connection indicator, updates global counters, and routes view changes. `scripts/data-layer.js` centralizes API requests, event notifications, connection state, and dashboard data.

The navigation includes:

- **Monitoring:** five-bus fleet status, camera tiles, live WHEP video, stream status, telemetry, and a live inspector.
- **Customer Reports:** review the image/video submissions described above.
- **Proof Library:** browse saved visual evidence and open detailed evidence views.
- **Complaints:** browse complaints grouped by bus/category, inspect evidence, and open complaint PDFs.
- **Supervision:** human review and dispatch actions for complaints, with settings for authorities and SMTP.
- **Heatmap:** map and cluster detected events by location, category, and severity.
- **Testing:** upload images or videos for backend inference, load available sample images, and inspect annotated output/keyframes.

The dashboard includes seeded fleet metadata for five buses. The backend stream registry starts empty and becomes live when a supported publisher (a configured bus dashcam in deployment, or the Flutter demo app in demonstrations) registers a stream. The data layer maintains client-side display state and synchronizes active streams and complaint/proof data with the backend.

## 6. Backend API reference

### Status, dashboard, and streaming

| Route | Purpose |
|---|---|
| `GET /` | Serves `index.html` |
| `GET /health` | Reports backend health, model label, and active bus count |
| `GET /api/stream/config` | Returns MediaMTX protocol URLs and deployment notes |
| `GET /api/streams` | Lists active bus streams and expires stale heartbeat entries |
| `POST /api/stream/register` | Registers a bus and starts its inference worker |
| `POST /api/mediamtx/live/{bus_path}/{protocol}` | Proxies WHIP/WHEP signaling operations |
| `POST /api/mediamtx/live/{bus_path}/{protocol}/{session_id}` | Proxies signaling operations for a session |
| `POST /api/stream/heartbeat/{bus_id}` | Updates bus last-seen time and telemetry |
| `DELETE /api/stream/{bus_id}` | Stops the worker and removes the active stream state |
| `GET /api/stream/telemetry/{bus_id}` | Returns current inference and proof-buffer telemetry |

The signaling proxy also accepts `OPTIONS`, `PATCH`, and `DELETE` for the WHIP/WHEP resource and session paths.

### Upload and inference

| Route | Purpose |
|---|---|
| `POST /api/customer-reports/analyze` | Runs Python YOLO medium analysis on an uploaded image/video; returns results and proof previews without creating a report |
| `POST /api/customer-reports` | Validates consent and stores report details plus proof JPEGs |
| `POST /api/customer-videos/upload` | Queues a separate legacy video-analysis job |
| `GET /api/customer-videos` | Lists queued/completed/failed video jobs |
| `GET /api/customer-videos/jobs/{job_id}` | Fetches one video job’s state/result |
| `POST /api/upload_stream_video` | Analyzes an uploaded video, samples up to 40 frames, creates proof/complaint records when detections exist |
| `POST /api/analyze_image_with_proofs` | Legacy/demo uploaded-image path that builds a four-proof complaint response |
| `POST /predict/` | Returns detections and a Base64 annotated image for one uploaded image |
| `POST /predict_video/` | Compatibility wrapper for uploaded-video inference |
| `GET /samples/list` | Lists test dataset images if that dataset is present |
| `GET /samples/get/{filename}` | Serves one sample image from the test set |

### Reports, complaints, PDFs, and email

| Route | Purpose |
|---|---|
| `GET /api/customer-reports` | Lists customer reports for dashboard review |
| `POST /api/customer-reports/{report_id}/review` | Marks a pending customer report valid or rejected |
| `POST /api/customer-reports/{report_id}/file-complaint` | Creates or returns the complaint for a validated customer report |
| `GET /api/complaints` | Lists stored complaints |
| `GET /api/proofs` | Lists stored proof records |
| `GET /api/complaints/{complaint_id}/pdf` | Returns the generated or regenerated complaint PDF |
| `GET /api/settings` | Returns public settings with SMTP password masked |
| `POST /api/settings` | Saves SMTP and authority configuration |
| `POST /api/smtp/test` | Tests SMTP host, port, credentials, and TLS settings |
| `POST /api/complaints/{complaint_id}/dispatch_email` | Sends or queues the complaint notice and PDF to the selected authority |
| `POST /api/complaints/{complaint_id}/approve` | Marks a complaint approved/sent |
| `POST /api/complaints/{complaint_id}/reject` | Marks a complaint rejected with a reason |

## 7. PDF and email behavior

`pdf_service.py` creates a branded complaint notice with complaint ID, risk score, location/GPS, summary, optional customer information, and proof imagery. Customer-report complaints reuse the saved proof image paths.

`email_service.py` loads SMTP and authority settings from `data/settings.json`. Public settings mask the SMTP password. The dashboard can test SMTP before dispatch. If credentials are configured, the service attempts TLS/SSL SMTP delivery with the PDF attached. Without credentials, it returns a queued/simulated success message rather than transmitting an email.

## 8. Persistent data and generated files

The backend creates these paths relative to the repository:

- `data/complaints.json` — complaint records.
- `data/proofs.json` — proof metadata for live/video inference.
- `data/customer_reports.json` — customer reports and review status.
- `data/customer_video_jobs.json` — customer video job state/results.
- `data/settings.json` — SMTP and authority settings.
- `proofs_data/` — saved proof JPEGs and the `pdfs/` subdirectory for generated PDF notices.

The JSON data is loaded at startup and updated as actions occur. In-memory dictionaries track active streams and live telemetry. On server restart, persisted customer video jobs that were still queued/processing are marked failed because their worker did not complete.

## 9. Model, training, and support scripts

- `best.pt` is the trained model weight file currently included in the repository.
- `medium_inference.py` provides `find_best_weights()`, `medium_inference()` for an annotated image, and `medium_detect()` for an annotated image plus normalized detection data. The model is cached to avoid loading it for every frame.
- `large_inference.py` exposes the analogous large-model image helper.
- `train_pothole.py` trains the pothole detector using a configured dataset and saves the resulting weights.
- `test_pothole.py` runs one or more sample/custom images and saves annotated results under `test_output/`.
- `demo.py`, `demo_dashcam.mp4`, `test_video.py`, `download_roboflow.py`, and `main.ipynb` support demonstration, video testing, dataset retrieval, or notebook experimentation.

The Flutter app does not bundle or run a TFLite pothole model in its current report workflow. It uploads media to the server for Python inference. Some older UI/README labels still say “on-device”; those labels are stale and do not describe the active implementation.

## 10. Running and building

### Backend and dashboard

From the repository root:

```bash
python -m venv venv
source venv/bin/activate
pip install -r requirements.txt
./start_public_hub.sh
```

`start_public_hub.sh` starts MediaMTX, Uvicorn on port `8000`, then opens a public HTTPS tunnel when `cloudflared`, `ngrok`, or SSH-based localhost.run is available. It activates `venv/` when present. Check `http://localhost:8000/health` to verify FastAPI before diagnosing tunnel URLs.

For WebRTC media across networks, configure `MEDIAMTX_PUBLIC_HOST` and allow the MediaMTX WebRTC UDP/TCP ports specified in `mediamtx/mediamtx.yml` (default ICE port 8189). The tunnel carries HTTP signaling; the video itself travels over WebRTC media ports. RTSP port 8554 is local to the server and should not be exposed publicly.

### Mobile application

```bash
cd mobile_app
flutter pub get
flutter run -d android
flutter build apk --release
```

The release APK output path is `mobile_app/build/app/outputs/flutter-apk/app-release.apk`. The Flutter app is an optional demonstration/customer-report client, separate from the main browser monitoring dashboard. Open its Settings and set the FastAPI base URL or public tunnel URL. The app also offers Android/iOS/desktop/web Flutter targets according to the plugins and platform configuration in `pubspec.yaml`.

## 11. Configuration, limits, and implementation notes

- The backend uses wildcard CORS and the inspected routes do not implement user authentication. Deployments exposed to the public internet should add suitable access control and request limits.
- Customer uploads are limited by the analysis route to 200 MB; customer report proof JPEGs are limited to 5 MB each and four proofs per report.
- Customer videos are sampled at no more than 40 frames. This limits inference work but does not make the upload local to the phone; the original video is sent to the server first.
- Live video inference and customer image/video inference are separate server code paths with different default confidence thresholds.
- `data/`, proof media, generated PDFs, local settings, and model output folders are runtime/local artifacts. Dataset directories such as `Road-Damage-Pothole-Only-1/` are optional and ignored by Git.
- The main README and some dashboard/mobile copy contain historical statements about on-device inference or bundled TFLite models. The implemented customer report route currently uses server-side Python inference as described above.
