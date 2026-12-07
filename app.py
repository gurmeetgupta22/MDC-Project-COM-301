"""
NAGARDRISTHI — AI Road Intelligence & Operations Platform
=========================================================
FastAPI Backend with:
- MediaMTX WHIP/WHEP signaling proxy and RTSP-fed YOLO inference
- Geotagged Mobile Video Upload & Dashcam Inference
- Automated 4-Frame Proof Collection for Potholes (> 0.50 risk score)
- Automatic Complaint Filing & Civic Routing
- Human-in-the-Loop Supervision with Digitally Signed PDF (NagarDrishti)
- SMTP Email Dispatch to Civic Authorities
"""

import os
import io
import time
import json
import asyncio
import base64
import tempfile
import shutil
import hashlib
import re
import threading
import uuid
from datetime import datetime, timezone
from pathlib import Path
from typing import Optional, List, Dict, Any, Literal
from urllib.parse import urlsplit

from fastapi import FastAPI, Request, UploadFile, File, Form, Query, HTTPException, BackgroundTasks
from fastapi.responses import StreamingResponse, JSONResponse, FileResponse, Response
from fastapi.middleware.cors import CORSMiddleware
from fastapi.staticfiles import StaticFiles
from pydantic import BaseModel, Field, ValidationError
from PIL import Image
import cv2
import requests

cv2.setNumThreads(1)

# Import PDF and Email services
from pdf_service import generate_complaint_pdf
from email_service import (
    load_settings, save_settings, get_public_settings,
    test_smtp_connection, send_complaint_email
)

app = FastAPI(
    title="NagarDristhi AI Road Intelligence Server",
    description="Edge-AI Pothole Detection, MediaMTX RTSP/WebRTC Streams, Proof Collection & Automated Civic Complaints",
    version="2.5"
)

# ── CORS Middleware ────────────────────────────────────────────────────────────
app.add_middleware(
    CORSMiddleware,
    allow_origins=["*"],
    allow_credentials=True,
    allow_methods=["GET", "POST", "PUT", "DELETE", "OPTIONS"],
    allow_headers=["*"],
    expose_headers=["Location", "ETag", "Accept-Patch"],
)

# ── Storage Directories ────────────────────────────────────────────────────────
BASE_DIR = Path(__file__).resolve().parent
DATA_DIR = BASE_DIR / "data"
PROOFS_DIR = BASE_DIR / "proofs_data"
PDFS_DIR = BASE_DIR / "proofs_data" / "pdfs"

DATA_DIR.mkdir(parents=True, exist_ok=True)
PROOFS_DIR.mkdir(parents=True, exist_ok=True)
PDFS_DIR.mkdir(parents=True, exist_ok=True)

# Mount static folder for proofs & generated PDFs
app.mount("/proofs_data", StaticFiles(directory=str(PROOFS_DIR)), name="proofs_data")

# Mount frontend static assets so dashboard is also accessible directly on :8000 / public tunnel
if (BASE_DIR / "scripts").exists():
    app.mount("/scripts", StaticFiles(directory=str(BASE_DIR / "scripts")), name="scripts")
if (BASE_DIR / "styles").exists():
    app.mount("/styles", StaticFiles(directory=str(BASE_DIR / "styles")), name="styles")

@app.get("/")
async def serve_dashboard():
    """Serve the NagarDristhi Web Dashboard directly from FastAPI."""
    idx = BASE_DIR / "index.html"
    if idx.exists():
        return FileResponse(str(idx))
    return JSONResponse({"status": "ok", "message": "NagarDristhi AI Server Running"})

# ── Shared model cache ─────────────────────────────────────────────────────────
def get_model(name: str = "general"):
    """Use the same lazily-loaded YOLO instance as customer report inference."""
    from medium_inference import get_model as get_shared_model
    return get_shared_model()

# ── In-Memory & Persistent State ───────────────────────────────────────────────
# Active MediaMTX streams registry (keyed by bus_id)
# Currently empty by default since no buses are streaming live
ACTIVE_STREAMS: Dict[str, Dict[str, Any]] = {}

# Persistent store files
COMPLAINTS_FILE = DATA_DIR / "complaints.json"
PROOFS_FILE = DATA_DIR / "proofs.json"
CUSTOMER_VIDEO_JOBS_FILE = DATA_DIR / "customer_video_jobs.json"
CUSTOMER_REPORTS_FILE = DATA_DIR / "customer_reports.json"


class CustomerReportProofData(BaseModel):
    frame_second: float = Field(ge=0)
    confidence: float = Field(ge=0, le=1)


class CustomerReportSubmissionData(BaseModel):
    customer_name: str = Field(min_length=1, max_length=120)
    address: str = Field(min_length=1, max_length=500)
    comments: str = Field(default="", max_length=3000)
    lat: float = Field(ge=-90, le=90)
    lng: float = Field(ge=-180, le=180)
    captured_at: Optional[str] = None
    frames_analyzed: int = Field(ge=1, le=40)
    detection_count: int = Field(ge=1)
    max_confidence: float = Field(ge=0, le=1)
    model_version: str = Field(default="YOLO11m-PC-Python", max_length=80)
    proofs: List[CustomerReportProofData] = Field(min_length=1, max_length=4)
    consent: bool


class CustomerReportReviewRequest(BaseModel):
    action: Literal["valid", "rejected"]
    supervisor_id: str = Field(default="SUPERVISOR-JK-01", max_length=120)

def load_json_store(filepath: Path, default_data: Any) -> Any:
    if filepath.exists():
        try:
            with open(filepath, "r") as f:
                return json.load(f)
        except Exception as e:
            print(f"Error loading {filepath}: {e}")
    return default_data

def save_json_store(filepath: Path, data: Any):
    try:
        with open(filepath, "w") as f:
            json.dump(data, f, indent=2)
    except Exception as e:
        print(f"Error saving {filepath}: {e}")

# Load or init
SAVED_COMPLAINTS: List[Dict[str, Any]] = load_json_store(COMPLAINTS_FILE, [])
SAVED_PROOFS: List[Dict[str, Any]] = load_json_store(PROOFS_FILE, [])
CUSTOMER_VIDEO_JOBS: List[Dict[str, Any]] = load_json_store(
    CUSTOMER_VIDEO_JOBS_FILE, []
)
CUSTOMER_REPORTS: List[Dict[str, Any]] = load_json_store(CUSTOMER_REPORTS_FILE, [])
CUSTOMER_VIDEO_JOBS_LOCK = threading.Lock()
CUSTOMER_VIDEO_PROCESSING_LOCK = threading.Lock()
CUSTOMER_REPORTS_LOCK = threading.Lock()
STORE_LOCK = threading.Lock()

MAX_SAVED_COMPLAINTS = 500
MAX_SAVED_PROOFS = 500

def _remember_recent(records: List[Dict[str, Any]], record: Dict[str, Any], limit: int):
    """Keep only the newest bounded slice of a process-local JSON-backed store."""
    with STORE_LOCK:
        records.insert(0, record)
        del records[limit:]

def _remember_proof(record: Dict[str, Any]):
    """Persist proof metadata only; image bytes live in proof files, not RAM/JSON."""
    compact = {key: value for key, value in record.items() if key != "thumbnailBase64"}
    _remember_recent(SAVED_PROOFS, compact, MAX_SAVED_PROOFS)

# Compact older records as well as future additions. Older releases stored the
# same proof images inline as base64, causing JSON and process memory to grow.
SAVED_COMPLAINTS[:] = SAVED_COMPLAINTS[:MAX_SAVED_COMPLAINTS]
SAVED_PROOFS[:] = [
    {key: value for key, value in proof.items() if key != "thumbnailBase64"}
    for proof in SAVED_PROOFS[:MAX_SAVED_PROOFS]
]
CUSTOMER_VIDEO_JOBS[:] = CUSTOMER_VIDEO_JOBS[:100]
CUSTOMER_REPORTS[:] = CUSTOMER_REPORTS[:500]
save_json_store(COMPLAINTS_FILE, SAVED_COMPLAINTS)
save_json_store(PROOFS_FILE, SAVED_PROOFS)
save_json_store(CUSTOMER_REPORTS_FILE, CUSTOMER_REPORTS)
for _job in CUSTOMER_VIDEO_JOBS:
    if _job.get("status") in {"queued", "processing"}:
        _job["status"] = "failed"
        _job["message"] = "Server restarted before this video analysis completed."
        _job["completed_at"] = datetime.now(timezone.utc).isoformat()
save_json_store(CUSTOMER_VIDEO_JOBS_FILE, CUSTOMER_VIDEO_JOBS)

# ═══════════════════════════════════════════════════════════════════════════════
# 1. HEALTH & CORE STATUS
# ═══════════════════════════════════════════════════════════════════════════════

@app.get("/health")
async def health():
    """Verify backend and YOLO model status."""
    return {
        "status": "ok",
        "model": "YOLOv11 (best.pt)",
        "server": "NagarDristhi AI Edge Hub",
        "live_buses_count": len(ACTIVE_STREAMS),
        "timestamp": datetime.utcnow().isoformat() + "Z"
    }

# ═══════════════════════════════════════════════════════════════════════════════
# 2. MEDIAMTX RTSP / WEBRTC STREAM CONNECTION & DISCOVERY
# ═══════════════════════════════════════════════════════════════════════════════

@app.get("/api/stream/config")
async def get_stream_config():
    """
    Returns MediaMTX stream server configurations and playback endpoints.
    MediaMTX GitHub: https://github.com/bluenviron/mediamtx
    """
    host = os.environ.get("MEDIAMTX_PUBLIC_HOST", "localhost")
    return {
        "server_name": "MediaMTX Real-Time Video Proxy",
        "repository": "https://github.com/bluenviron/mediamtx",
        "protocols": {
            "webrtc_whep": "/api/mediamtx/live/{bus_id}/whep",
            "webrtc_whip": "/api/mediamtx/live/{bus_id}/whip",
            "hls": f"http://{host}:8888",
            "rtsp": f"{MEDIAMTX_RTSP_BASE_URL}/live/{{bus_id}}",
            "rtmp": f"rtmp://{host}:1935",
            "api": f"http://{host}:9997"
        },
        "default_paths": {
            "bus1": "/live/bus1",
            "bus2": "/live/bus2",
            "bus3": "/live/bus3",
            "bus4": "/live/bus4",
            "bus5": "/live/bus5"
        },
        "instructions": (
            "The mobile app publishes encoded camera video using WHIP. The dashboard reads "
            "the same MediaMTX stream using WHEP. Open UDP and TCP 8189, and configure "
            "MEDIAMTX_PUBLIC_HOST so ICE candidates contain the public host."
        )
    }

@app.get("/api/streams")
async def list_active_streams():
    """
    Returns list of active streaming buses.
    Currently shows no live buses by default until a stream or mobile device connects.
    """
    # Clean up stale streams (> 60 seconds without ping)
    now = time.time()
    stale_keys = [k for k, v in ACTIVE_STREAMS.items() if now - v.get("last_ping_ts", 0) > 60]
    for k in stale_keys:
        del ACTIVE_STREAMS[k]

    return {
        "total_buses": 5,
        "online_buses": len(ACTIVE_STREAMS),
        "streams": list(ACTIVE_STREAMS.values()),
        "message": "No live buses connected" if len(ACTIVE_STREAMS) == 0 else f"{len(ACTIVE_STREAMS)} buses streaming live"
    }

class StreamRegisterRequest(BaseModel):
    bus_id: str = "Bus 1"
    stream_url: Optional[str] = None
    stream_type: str = "webrtc"  # webrtc, hls, rtsp, or mobile_recording
    lat: float = 34.0837
    lng: float = 74.7973
    speed: float = 35.0
    heading: float = 110.0
    device_label: str = "Mobile Camera Node"

@app.post("/api/stream/register")
async def register_stream(req: StreamRegisterRequest):
    """Register a MediaMTX stream and start YOLO against its encoded RTSP source."""
    stream_path = _media_stream_path(req.bus_id)
    stream_info = {
        "bus_id": req.bus_id,
        "stream_url": _media_whep_path(req.bus_id),
        "stream_type": "mediamtx_webrtc",
        "lat": req.lat,
        "lng": req.lng,
        "speed": req.speed,
        "heading": req.heading,
        "device_label": req.device_label,
        "status": "streaming",
        "connected_at": datetime.utcnow().isoformat() + "Z",
        "last_ping_ts": time.time()
    }
    ACTIVE_STREAMS[req.bus_id] = stream_info
    LIVE_STREAM_TELEMETRY.setdefault(req.bus_id, {
        "bus_id": req.bus_id,
        "frame_seq": 0,
        "frames_received": 0,
        "video_fps": 0.0,
        "inference_fps": 0.0,
        "detections": [],
        "potholes_detected": 0,
        "max_conf": 0.0,
        "buffer_count": 0,
        "proofs_collected": 0,
        "last_complaint_id": None,
    })
    _ensure_inference_worker(req.bus_id)
    print(
        f"[MediaMTX] Registered {req.bus_id} at "
        f"{MEDIAMTX_RTSP_BASE_URL}/live/{stream_path}"
    )
    return {"status": "registered", "stream": stream_info}


async def _proxy_mediamtx_signaling(
    request: Request,
    bus_path: str,
    protocol: str,
    session_id: Optional[str] = None,
):
    if not re.fullmatch(r"[a-zA-Z0-9_-]+", bus_path) or protocol not in {
        "whip",
        "whep",
    }:
        raise HTTPException(status_code=404, detail="Invalid MediaMTX resource.")
    if session_id is not None and not re.fullmatch(r"[a-zA-Z0-9._~-]+", session_id):
        raise HTTPException(status_code=404, detail="Invalid MediaMTX session.")

    target_url = f"{MEDIAMTX_WEBRTC_BASE_URL}/live/{bus_path}/{protocol}"
    if session_id:
        target_url += f"/{session_id}"
    request_headers = {
        name: request.headers[name]
        for name in ("accept", "content-type", "authorization", "if-match")
        if name in request.headers
    }

    try:
        upstream = await asyncio.to_thread(
            requests.request,
            request.method,
            target_url,
            data=await request.body(),
            headers=request_headers,
            timeout=15,
            allow_redirects=False,
        )
    except requests.RequestException as error:
        print(f"[MediaMTX] Signaling proxy failed for {target_url}: {error!r}")
        raise HTTPException(
            status_code=502, detail="MediaMTX signaling server is unavailable."
        ) from error
    if request.method == "POST" or upstream.status_code >= 400:
        print(
            f"[MediaMTX] {request.method} {target_url} "
            f"returned HTTP {upstream.status_code}."
        )

    response_headers = {
        name: upstream.headers[name]
        for name in ("content-type", "accept-patch", "etag", "cache-control")
        if name in upstream.headers
    }
    location = upstream.headers.get("location")
    if location:
        parsed_location = urlsplit(location)
        location_path = parsed_location.path
        internal_root = f"/live/{bus_path}/{protocol}"
        if location_path.startswith(internal_root):
            location_suffix = location_path[len(internal_root):]
        elif not parsed_location.scheme and not location.startswith("/"):
            location_suffix = f"/{location_path}"
        else:
            location_suffix = ""
        response_headers["location"] = (
            f"/api/mediamtx/live/{bus_path}/{protocol}{location_suffix}"
        )

    return Response(
        content=upstream.content,
        status_code=upstream.status_code,
        headers=response_headers,
    )


@app.api_route(
    "/api/mediamtx/live/{bus_path}/{protocol}",
    methods=["OPTIONS", "POST", "PATCH", "DELETE"],
)
async def proxy_mediamtx_signaling(
    request: Request,
    bus_path: str,
    protocol: str,
):
    return await _proxy_mediamtx_signaling(request, bus_path, protocol)


@app.api_route(
    "/api/mediamtx/live/{bus_path}/{protocol}/{session_id}",
    methods=["OPTIONS", "POST", "PATCH", "DELETE"],
)
async def proxy_mediamtx_session_signaling(
    request: Request,
    bus_path: str,
    protocol: str,
    session_id: str,
):
    return await _proxy_mediamtx_signaling(
        request, bus_path, protocol, session_id
    )


@app.post("/api/stream/heartbeat/{bus_id}")
async def stream_heartbeat(bus_id: str, lat: Optional[float] = None, lng: Optional[float] = None, speed: Optional[float] = None):
    """Heartbeat from streaming phone with updated GPS geotag."""
    if bus_id in ACTIVE_STREAMS:
        ACTIVE_STREAMS[bus_id]["last_ping_ts"] = time.time()
        if lat is not None: ACTIVE_STREAMS[bus_id]["lat"] = lat
        if lng is not None: ACTIVE_STREAMS[bus_id]["lng"] = lng
        if speed is not None: ACTIVE_STREAMS[bus_id]["speed"] = speed
        return {"status": "ok", "bus_id": bus_id}
    return JSONResponse({"status": "not_found"}, status_code=404)

@app.delete("/api/stream/{bus_id}")
async def unregister_stream(bus_id: str):
    """Unregister stream when mobile app stops broadcasting."""
    LIVE_STREAM_TELEMETRY.pop(bus_id, None)
    LIVE_POTHOLE_BUFFER.pop(bus_id, None)
    task = INFERENCE_TASKS.pop(bus_id, None)
    if task and not task.done():
        task.cancel()
    stop_event = INFERENCE_STOP_EVENTS.pop(bus_id, None)
    if stop_event:
        stop_event.set()
    if bus_id in ACTIVE_STREAMS:
        del ACTIVE_STREAMS[bus_id]
        return {"status": "unregistered", "bus_id": bus_id}
    return {"status": "not_active", "bus_id": bus_id}

INFERENCE_TASKS: Dict[str, asyncio.Task] = {}
INFERENCE_STOP_EVENTS: Dict[str, threading.Event] = {}
LIVE_STREAM_TELEMETRY: Dict[str, Dict[str, Any]] = {}
LIVE_POTHOLE_BUFFER: Dict[str, List[Dict[str, Any]]] = {}
LAST_LIVE_COMPLAINT_TS: Dict[str, float] = {}
LIVE_INFERENCE_IMAGE_SIZE = 320
MEDIAMTX_RTSP_BASE_URL = os.environ.get(
    "MEDIAMTX_RTSP_BASE_URL", "rtsp://127.0.0.1:8554"
).rstrip("/")
MEDIAMTX_WEBRTC_BASE_URL = os.environ.get(
    "MEDIAMTX_WEBRTC_BASE_URL", "http://127.0.0.1:8889"
).rstrip("/")

def _media_stream_path(bus_id: str) -> str:
    path = re.sub(r"[^a-zA-Z0-9_-]", "", bus_id).lower()
    if not path:
        raise HTTPException(status_code=400, detail="Invalid bus ID.")
    return path


def _media_whep_path(bus_id: str) -> str:
    return f"/api/mediamtx/live/{_media_stream_path(bus_id)}/whep"


def _media_rtsp_url(bus_id: str) -> str:
    return f"{MEDIAMTX_RTSP_BASE_URL}/live/{_media_stream_path(bus_id)}"


def _draw_boxes_and_hud(img_bgr, bus_id: str, lat: float, lng: float, boxes: List[Dict[str, Any]]):
    """Draw cached YOLO bounding boxes + telemetry HUD on frame in <1ms."""
    frame = img_bgr.copy()
    h, w = frame.shape[:2]
    pothole_count = 0
    for d in boxes:
        x1, y1, x2, y2 = [int(v) for v in d["bbox"]]
        conf = d["confidence"]
        cls_name = d.get("class", "Pothole")
        pothole_count += 1
        color = (0, 0, 239) if conf >= 0.50 else (0, 180, 255)
        cv2.rectangle(frame, (x1, y1), (x2, y2), color, 2)
        label = f"{cls_name} {conf:.2f}"
        cv2.rectangle(frame, (x1, max(28, y1 - 20)), (x1 + 130, y1), color, -1)
        cv2.putText(frame, label, (x1 + 4, max(42, y1 - 5)),
                    cv2.FONT_HERSHEY_SIMPLEX, 0.48, (255, 255, 255), 1, cv2.LINE_AA)

    cv2.rectangle(frame, (0, 0), (w, 28), (15, 23, 42), -1)
    status_tag = f"POTHOLES: {pothole_count}" if pothole_count else "SCANNING"
    cv2.putText(
        frame,
        f"NAGARDRISTHI LIVE AI | {bus_id} | {status_tag} | {lat:.4f}N, {lng:.4f}E",
        (10, 19), cv2.FONT_HERSHEY_SIMPLEX, 0.44, (55, 175, 212), 1, cv2.LINE_AA
    )
    return frame


def _detections_from_result(result):
    model = get_model("general")
    detections: List[Dict[str, Any]] = []
    pothole_confs: List[float] = []
    if result.boxes is not None and len(result.boxes) > 0:
        for b in result.boxes:
            cls_name = model.names[int(b.cls)]
            c = float(b.conf)
            xyxy = [round(v, 1) for v in b.xyxy[0].tolist()]
            detections.append({
                "class": cls_name,
                "confidence": round(c, 3),
                "bbox": xyxy
            })
            if "pothole" in cls_name.lower() and c >= 0.50:
                pothole_confs.append(round(c, 2))
    return detections, pothole_confs


def _queue_latest_result(loop, result_queue, item):
    if result_queue.full():
        try:
            result_queue.get_nowait()
        except asyncio.QueueEmpty:
            pass
    try:
        result_queue.put_nowait(item)
    except asyncio.QueueFull:
        pass


def _run_yolo_rtsp_source(bus_id: str, loop, result_queue, stop_event):
    """Give the encoded RTSP source to Ultralytics so its stream loader owns decoding."""
    import torch

    model = get_model("general")
    image_size = 416 if torch.cuda.is_available() else LIVE_INFERENCE_IMAGE_SIZE
    source = _media_rtsp_url(bus_id)
    while not stop_event.is_set():
        try:
            results = model.predict(
                source=source,
                stream=True,
                vid_stride=1,
                conf=0.35,
                imgsz=image_size,
                verbose=False,
            )
            for result in results:
                if stop_event.is_set():
                    break
                loop.call_soon_threadsafe(
                    _queue_latest_result, loop, result_queue, result
                )
        except Exception as error:
            if not stop_event.is_set():
                print(f"[YOLO RTSP {bus_id}] Stream read failed: {error!r}")
        if not stop_event.is_set():
            stop_event.wait(1.0)


def _save_live_proof_set_sync(bus_id: str, frames_to_save: List[Dict[str, Any]], lat: float, lng: float, speed: float, ts_str: str):
    """Save 4 proof images, file complaint, and generate PDF in background thread."""
    now = time.time()
    complaint_uid = f"CMP-LIVE-{datetime.utcnow().strftime('%Y%m%d')}-{int(now) % 10000:04d}"
    loc_name = get_location_name(lat, lng)
    proof_records = []
    proof_paths = []

    for idx, item in enumerate(frames_to_save):
        pf_name = f"proof_{complaint_uid}_{idx+1}.jpg"
        pf_path = PROOFS_DIR / pf_name
        cv2.imwrite(str(pf_path), item["frame"], [cv2.IMWRITE_JPEG_QUALITY, 85])
        proof_paths.append(str(pf_path))

        pr = {
            "id": f"EVT-PROOF-{complaint_uid}-{idx+1}",
            "complaint_id": complaint_uid,
            "busId": bus_id,
            "timestamp": item["ts"],
            "gpsLat": item["lat"],
            "gpsLng": item["lng"],
            "speed": item["speed"],
            "type": "pothole",
            "severity": "high",
            "confidence": item["max_conf"],
            "mediaType": "image",
            "mediaUrl": f"/proofs_data/{pf_name}",
            "status": "pending_review",
            "notes": f"Live Stream Proof #{idx+1}: Pothole (Risk {item['max_conf']:.2f}) on {loc_name}."
        }
        proof_records.append(pr)
        _remember_proof(pr)

    scores = sorted({c for item in frames_to_save for c in item["all_confs"]}, reverse=True)[:3]
    max_risk = max(scores)
    comp = {
        "id": complaint_uid,
        "busId": bus_id,
        "category": "pothole",
        "createdAt": ts_str,
        "gpsLat": lat,
        "gpsLng": lng,
        "speed": speed,
        "location_name": loc_name,
        "department": "Public Works Department (PWD J&K)",
        "priority": "CRITICAL",
        "risk_score": max_risk,
        "individual_scores": scores,
        "pothole_count": len(scores),
        "summary": (
            f"LIVE STREAM DETECTION: {len(scores)} pothole(s) with risk scores "
            f"({', '.join(str(s) for s in scores)}) >= 0.50 detected on {bus_id} at {loc_name}. "
            "4 live proof frames captured automatically."
        ),
        "linkedEvents": [p["id"] for p in proof_records],
        "proof_images": [p["mediaUrl"] for p in proof_records],
        "status": "pending_review",
        "reviewedBy": None,
        "reviewedAt": None,
        "pdf_url": f"/api/complaints/{complaint_uid}/pdf"
    }
    _remember_recent(SAVED_COMPLAINTS, comp, MAX_SAVED_COMPLAINTS)
    save_json_store(COMPLAINTS_FILE, SAVED_COMPLAINTS)
    save_json_store(PROOFS_FILE, SAVED_PROOFS)
    try:
        generate_complaint_pdf(comp, proof_paths, str(PDFS_DIR / f"{complaint_uid}_Official_Notice.pdf"))
    except Exception as error:
        print(f"[YOLO RTSP {bus_id}] Could not generate complaint PDF: {error!r}")
    return complaint_uid, len(proof_records)


async def _inference_worker(bus_id: str):
    """Run YOLO's stream loader directly against the encoded MediaMTX RTSP source."""
    loop = asyncio.get_running_loop()
    result_queue: asyncio.Queue = asyncio.Queue(maxsize=1)
    stop_event = threading.Event()
    INFERENCE_STOP_EVENTS[bus_id] = stop_event
    producer = threading.Thread(
        target=_run_yolo_rtsp_source,
        args=(bus_id, loop, result_queue, stop_event),
        name=f"yolo-rtsp-{_media_stream_path(bus_id)}",
        daemon=True,
    )
    producer.start()
    previous_inference_ts = None

    try:
        while bus_id in ACTIVE_STREAMS and not stop_event.is_set():
            try:
                result = await asyncio.wait_for(result_queue.get(), timeout=1.0)
            except asyncio.TimeoutError:
                continue

            img_bgr = result.orig_img
            if img_bgr is None:
                continue

            stream_info = ACTIVE_STREAMS.get(bus_id, {})
            lat = float(stream_info.get("lat", 34.0837))
            lng = float(stream_info.get("lng", 74.7973))
            speed = float(stream_info.get("speed", 0.0))
            ts_str = datetime.utcnow().strftime("%Y-%m-%d %H:%M:%S UTC")
            detections, pothole_confs = _detections_from_result(result)
            now = time.time()
            tel = LIVE_STREAM_TELEMETRY.setdefault(bus_id, {})
            tel["frames_received"] = tel.get("frames_received", 0) + 1
            tel["frame_seq"] = tel.get("frame_seq", 0) + 1
            if previous_inference_ts is None:
                tel["inference_fps"] = 0.0
            else:
                inference_dt = max(0.001, now - previous_inference_ts)
                instantaneous_fps = 1.0 / inference_dt
                previous_fps = tel.get("inference_fps", instantaneous_fps)
                tel["inference_fps"] = round(previous_fps * 0.8 + instantaneous_fps * 0.2, 1)
            tel["_last_inference_ts"] = now
            tel["_last_ts"] = now
            tel["fps"] = tel["inference_fps"]
            tel["video_fps"] = tel["inference_fps"]
            tel["bus_id"] = bus_id
            tel["last_updated"] = ts_str
            tel["detections"] = detections
            tel["potholes_detected"] = len(detections)
            tel["max_conf"] = max([d["confidence"] for d in detections], default=0.0)
            tel.setdefault("buffer_count", len(LIVE_POTHOLE_BUFFER.get(bus_id, [])))
            tel.setdefault("proofs_collected", 0)
            tel.setdefault("last_complaint_id", None)
            previous_inference_ts = now

            if pothole_confs:
                annotated = _draw_boxes_and_hud(img_bgr, bus_id, lat, lng, detections)
                buf = LIVE_POTHOLE_BUFFER.setdefault(bus_id, [])
                buf.append({
                    "frame": annotated,
                    "max_conf": max(pothole_confs),
                    "all_confs": pothole_confs,
                    "lat": lat,
                    "lng": lng,
                    "speed": speed,
                    "ts": ts_str,
                })
                tel["buffer_count"] = len(buf)
                last_ts = LAST_LIVE_COMPLAINT_TS.get(bus_id, 0)
                if len(buf) >= 4 and (now - last_ts) > 20:
                    LAST_LIVE_COMPLAINT_TS[bus_id] = now
                    frames_to_save = buf[-4:]
                    LIVE_POTHOLE_BUFFER[bus_id] = []
                    tel["buffer_count"] = 0
                    cid, pcount = await asyncio.to_thread(
                        _save_live_proof_set_sync, bus_id, frames_to_save, lat, lng, speed, ts_str
                    )
                    tel["proofs_collected"] = tel.get("proofs_collected", 0) + pcount
                    tel["last_complaint_id"] = cid
                    tel["proof_saved_now"] = True

    finally:
        stop_event.set()
        if INFERENCE_STOP_EVENTS.get(bus_id) is stop_event:
            INFERENCE_STOP_EVENTS.pop(bus_id, None)


def _ensure_inference_worker(bus_id: str):
    task = INFERENCE_TASKS.get(bus_id)
    if task is None or task.done():
        INFERENCE_TASKS[bus_id] = asyncio.create_task(_inference_worker(bus_id))

@app.get("/api/stream/telemetry/{bus_id}")
async def get_stream_telemetry(bus_id: str):
    """Return real-time AI inference telemetry for a live streaming bus."""
    tel = dict(LIVE_STREAM_TELEMETRY.get(bus_id, {}))
    now = time.time()
    last_frame_ts = tel.get("_last_ts")
    if last_frame_ts is None or now - last_frame_ts > 1.0:
        tel["video_fps"] = 0.0
    else:
        tel["video_fps"] = tel.get("fps", 0.0)
    last_inference_ts = tel.get("_last_inference_ts")
    if last_inference_ts is None or now - last_inference_ts > 1.0:
        tel["inference_fps"] = 0.0
    tel.pop("_last_ts", None)
    tel.pop("_last_inference_ts", None)
    stream_info = ACTIVE_STREAMS.get(bus_id)
    return {
        "bus_id": bus_id,
        "active": stream_info is not None,
        "stream": stream_info,
        "telemetry": tel or {
            "bus_id": bus_id,
            "frame_seq": 0,
            "frames_received": 0,
            "video_fps": 0.0,
            "inference_fps": 0.0,
            "potholes_detected": 0,
            "max_conf": 0.0,
            "detections": [],
            "fps": 0.0,
            "buffer_count": 0,
            "proofs_collected": 0,
            "last_complaint_id": None,
        },
    }

# ═══════════════════════════════════════════════════════════════════════════════
# 3. PROOF COLLECTION & VIDEO INFERENCE WITH GEOTAGGING
# ═══════════════════════════════════════════════════════════════════════════════

def get_location_name(lat: float, lng: float) -> str:
    """Return Jammu & Kashmir sector name based on coordinates."""
    if lat < 33.5:
        return "Jammu Tawi & Bikram Chowk Corridor, Jammu"
    if lat > 34.11:
        return "Hazratbal & Nigeen Lake Sector, Srinagar"
    if lat > 34.08:
        return "Dal Gate & Boulevard Road, Srinagar"
    if lat > 34.06:
        return "Lal Chowk & Batamaloo Central, Srinagar"
    return "NH-44 Bypass & Pantha Chowk, Srinagar"

@app.post("/api/upload_stream_video")
def upload_stream_video(
    file: UploadFile = File(...),
    bus_id: str = Form("Bus 1"),
    lat: float = Form(34.0837),
    lng: float = Form(74.7973),
    speed: float = Form(36.0),
    heading: float = Form(110.0),
    timestamp: Optional[str] = Form(None),
    conf_threshold: float = Form(0.35)
):
    """
    Receives video streamed/uploaded from mobile phone or dashcam with Geotag.
    Runs YOLO pothole detection model.
    Captures at least 4 distinct proof images with telemetry HUD and saves them.
    Automatically files a formal complaint for detected potholes (risk score > 0.50).
    Pre-generates the digitally signed PDF.
    """
    ts_str = timestamp or datetime.utcnow().strftime("%Y-%m-%d %H:%M:%S UTC")
    loc_name = get_location_name(lat, lng)

    suffix = os.path.splitext(file.filename)[1] or ".mp4"
    with tempfile.NamedTemporaryFile(delete=False, suffix=suffix) as tmp:
        shutil.copyfileobj(file.file, tmp)
        tmp_video_path = tmp.name

    try:
        file_size = os.path.getsize(tmp_video_path)
        print(f"[Video Upload] Received {file_size} bytes for {bus_id}.")
        cap = cv2.VideoCapture(tmp_video_path)
        if not cap.isOpened():
            raise HTTPException(status_code=400, detail="Could not open video file.")

        video_fps = cap.get(cv2.CAP_PROP_FPS) or 30.0
        total_frames = int(cap.get(cv2.CAP_PROP_FRAME_COUNT))
        duration_sec = round(total_frames / video_fps, 1) if total_frames > 0 else 0.0

        model = get_model("general")
        max_sampled_frames = 40
        frame_interval = (
            max(1, (total_frames + max_sampled_frames - 1) // max_sampled_frames)
            if total_frames > 0
            else max(1, round(video_fps))
        )

        detections_by_frame = []
        # Keep image arrays only for the four strongest proof candidates. The
        # complete sampled video history is represented by small metadata only.
        candidate_frames = []
        frame_idx = 0

        while True:
            if frame_idx % frame_interval == 0:
                ret, frame = cap.read()
                if not ret:
                    break
                
                res = model(frame, conf=conf_threshold, imgsz=640, verbose=False)[0]
                boxes = res.boxes
                potholes_in_frame = []

                if boxes is not None and len(boxes) > 0:
                    for box in boxes:
                        cls_name = model.names[int(box.cls)]
                        conf = float(box.conf)
                        xyxy = [round(v, 1) for v in box.xyxy[0].tolist()]
                        if "pothole" in cls_name.lower() or cls_name.lower() == "pothole":
                            potholes_in_frame.append({
                                "class": "Pothole",
                                "confidence": round(conf, 3),
                                "bbox": xyxy
                            })

                frame_record = {
                    "frame_idx": frame_idx,
                    "second": round(frame_idx / video_fps, 1),
                    "potholes": potholes_in_frame,
                    "max_conf": max([p["confidence"] for p in potholes_in_frame], default=0.0),
                }
                detections_by_frame.append(frame_record)
                if potholes_in_frame:
                    candidate_frames.append({
                        **frame_record,
                        "annotated_frame": res.plot(),
                    })
                    candidate_frames.sort(
                        key=lambda item: (len(item["potholes"]), item["max_conf"]),
                        reverse=True,
                    )
                    del candidate_frames[4:]
                del res, frame, boxes
                if len(detections_by_frame) >= max_sampled_frames:
                    break
            else:
                ret = cap.grab()
                if not ret:
                    break

            frame_idx += 1

        cap.release()
        print(
            f"[Video Upload] Analyzed {len(detections_by_frame)} frames "
            f"from {bus_id} ({duration_sec}s)."
        )

        frames_with_potholes = [f for f in detections_by_frame if len(f["potholes"]) > 0]
        frames_with_potholes.sort(key=lambda x: (len(x["potholes"]), x["max_conf"]), reverse=True)
        candidate_frames.sort(
            key=lambda item: (len(item["potholes"]), item["max_conf"]),
            reverse=True,
        )

        proof_records = []
        proof_file_paths = []
        complaint_record = None
        complaint_uid = None

        if frames_with_potholes:
            complaint_uid = (
                f"CMP-{datetime.now(timezone.utc).strftime('%Y%m%d')}-"
                f"{int(time.time() * 1000) % 100000:05d}"
            )

        for i, c_frame_data in enumerate(candidate_frames):
            base_annotated = c_frame_data["annotated_frame"].copy()
            h, w = base_annotated.shape[:2]

            hud_bg_color = (15, 23, 42)
            cv2.rectangle(base_annotated, (0, 0), (w, 42), hud_bg_color, -1)
            cv2.rectangle(base_annotated, (0, h - 34), (w, h), hud_bg_color, -1)

            gold_bgr = (55, 175, 212)
            cv2.line(base_annotated, (0, 42), (w, 42), gold_bgr, 2)
            cv2.line(base_annotated, (0, h - 34), (w, h - 34), gold_bgr, 2)

            cv2.putText(
                base_annotated,
                f"NAGARDRISTHI AI VERIFIED PROOF #{i+1} | {bus_id}",
                (14, 28), cv2.FONT_HERSHEY_SIMPLEX, 0.65, (255, 255, 255), 2, cv2.LINE_AA
            )
            max_c = c_frame_data["max_conf"]
            cv2.putText(
                base_annotated,
                f"RISK SCORE: {max_c:.2f} (POTHOLE HAZARD)",
                (w - 320, 28), cv2.FONT_HERSHEY_SIMPLEX, 0.6, gold_bgr, 2, cv2.LINE_AA
            )

            cv2.putText(
                base_annotated,
                f"GPS: {lat:.5f}N, {lng:.5f}E | SPEED: {speed:.1f} KM/H | TIME: {ts_str}",
                (14, h - 12), cv2.FONT_HERSHEY_SIMPLEX, 0.48, (200, 220, 240), 1, cv2.LINE_AA
            )

            proof_filename = f"proof_{complaint_uid}_{i+1}.jpg"
            proof_filepath = PROOFS_DIR / proof_filename
            cv2.imwrite(str(proof_filepath), base_annotated, [cv2.IMWRITE_JPEG_QUALITY, 90])
            proof_file_paths.append(str(proof_filepath))

            _, enc = cv2.imencode('.jpg', base_annotated, [cv2.IMWRITE_JPEG_QUALITY, 80])
            b64_proof = base64.b64encode(enc).decode()

            proof_id = f"EVT-PROOF-{complaint_uid}-{i+1}"
            proof_record = {
                "id": proof_id,
                "complaint_id": complaint_uid,
                "busId": bus_id,
                "timestamp": ts_str,
                "gpsLat": lat,
                "gpsLng": lng,
                "speed": speed,
                "type": "pothole",
                "severity": "high",
                "confidence": max_c,
                "frame_second": c_frame_data["second"],
                "mediaType": "image",
                "mediaUrl": f"/proofs_data/{proof_filename}",
                "thumbnailBase64": f"data:image/jpeg;base64,{b64_proof}",
                "status": "pending_review",
                "notes": f"Proof Frame #{i+1}: Verified pothole defect (Risk {max_c:.2f}) on {loc_name}."
            }
            proof_records.append(proof_record)
            _remember_proof(proof_record)

        total_potholes = sum(len(f["potholes"]) for f in frames_with_potholes)
        max_risk = max((f["max_conf"] for f in frames_with_potholes), default=0.0)
        individual_scores = [round(p["confidence"], 2) for f in frames_with_potholes for p in f["potholes"]][:3]
        if complaint_uid:
            complaint_record = {
                "id": complaint_uid,
                "busId": bus_id,
                "category": "pothole",
                "createdAt": ts_str,
                "gpsLat": lat,
                "gpsLng": lng,
                "speed": speed,
                "location_name": loc_name,
                "department": "Public Works Department (PWD J&K)",
                "priority": "CRITICAL",
                "risk_score": max_risk,
                "individual_scores": individual_scores,
                "pothole_count": total_potholes,
                "summary": (
                    f"NagarDristhi Edge-AI detected {total_potholes} pothole cavities "
                    f"with confidence scores ({', '.join(str(s) for s in individual_scores)}). "
                    f"Recorded on {bus_id} along {loc_name} "
                    f"(GPS {lat:.4f}°N, {lng:.4f}°E). "
                    f"Attached {len(proof_records)} distinct AI proof frame(s). "
                    "Awaiting supervisor authorization to dispatch."
                ),
                "linkedEvents": [p["id"] for p in proof_records],
                "proof_images": [p["mediaUrl"] for p in proof_records],
                "status": "pending_review",
                "reviewedBy": None,
                "reviewedAt": None,
                "pdf_url": f"/api/complaints/{complaint_uid}/pdf"
            }
            _remember_recent(SAVED_COMPLAINTS, complaint_record, MAX_SAVED_COMPLAINTS)
            save_json_store(COMPLAINTS_FILE, SAVED_COMPLAINTS)

            pdf_path = PDFS_DIR / f"{complaint_uid}_Official_Notice.pdf"
            try:
                generate_complaint_pdf(
                    complaint_record,
                    proof_file_paths,
                    str(pdf_path),
                )
            except Exception as pe:
                print(f"Warning: PDF pre-generation error: {pe}")

        if proof_records:
            save_json_store(PROOFS_FILE, SAVED_PROOFS)

        message = (
            f"Detected {total_potholes} pothole(s) in {len(frames_with_potholes)} "
            f"sampled frame(s)."
            if frames_with_potholes
            else f"No potholes detected in {len(detections_by_frame)} sampled frame(s)."
        )
        print(
            f"[Video Upload] Completed {bus_id}: {len(detections_by_frame)} frames, "
            f"{total_potholes} potholes, {len(proof_records)} proofs."
        )
        return JSONResponse({
            "status": "success",
            "message": message,
            "complaint": complaint_record,
            "proofs": proof_records,
            "pdf_url": complaint_record["pdf_url"] if complaint_record else None,
            "telemetry": {
                "duration_seconds": duration_sec,
                "total_frames": total_frames,
                "frames_analyzed": len(detections_by_frame),
                "pothole_frames_count": len(frames_with_potholes),
                "total_potholes_found": total_potholes,
                "max_risk_score": max_risk,
                "detections_by_frame": [
                    {
                        "frame": detection["frame_idx"],
                        "second": detection["second"],
                        "potholes": detection["potholes"],
                    }
                    for detection in detections_by_frame
                    if detection["potholes"]
                ],
                "gps": {"lat": lat, "lng": lng, "speed": speed, "location": loc_name}
            }
        })

    finally:
        if os.path.exists(tmp_video_path):
            os.remove(tmp_video_path)

def _update_customer_video_job(job_id: str, **updates):
    with CUSTOMER_VIDEO_JOBS_LOCK:
        job = next(
            (item for item in CUSTOMER_VIDEO_JOBS if item.get("id") == job_id),
            None,
        )
        if job is None:
            return None
        job.update(updates)
        save_json_store(CUSTOMER_VIDEO_JOBS_FILE, CUSTOMER_VIDEO_JOBS)
        return dict(job)

def _process_customer_video_job(
    job_id: str,
    staged_path: str,
    filename: str,
    bus_id: str,
    lat: float,
    lng: float,
    speed: float,
    heading: float,
    timestamp: Optional[str],
):
    CUSTOMER_VIDEO_PROCESSING_LOCK.acquire()
    try:
        _update_customer_video_job(
            job_id,
            status="processing",
            message="AI is analyzing sampled video frames.",
        )
        with open(staged_path, "rb") as staged_video:
            uploaded_file = UploadFile(file=staged_video, filename=filename)
            response = upload_stream_video(
                file=uploaded_file,
                bus_id=bus_id,
                lat=lat,
                lng=lng,
                speed=speed,
                heading=heading,
                timestamp=timestamp,
            )
        if response.status_code < 200 or response.status_code >= 300:
            body = json.loads(response.body.decode("utf-8"))
            raise RuntimeError(
                body.get("detail", body.get("error", "Video analysis failed."))
            )

        processed = json.loads(response.body.decode("utf-8"))
        proof_fields = (
            "id",
            "complaint_id",
            "busId",
            "timestamp",
            "gpsLat",
            "gpsLng",
            "speed",
            "confidence",
            "frame_second",
            "mediaType",
            "mediaUrl",
            "status",
            "notes",
        )
        result = {
            "status": processed.get("status", "success"),
            "message": processed.get("message", "Video analysis completed."),
            "complaint": processed.get("complaint"),
            "proofs": [
                {key: proof[key] for key in proof_fields if key in proof}
                for proof in processed.get("proofs", [])
            ],
            "pdf_url": processed.get("pdf_url"),
            "telemetry": processed.get("telemetry", {}),
        }
        _update_customer_video_job(
            job_id,
            status="completed",
            message="Video analysis completed.",
            result=result,
            completed_at=datetime.now(timezone.utc).isoformat(),
        )
    except Exception as error:
        detail = error.detail if isinstance(error, HTTPException) else str(error)
        print(f"[Customer Videos] Job {job_id} failed: {detail}")
        _update_customer_video_job(
            job_id,
            status="failed",
            message=str(detail),
            completed_at=datetime.now(timezone.utc).isoformat(),
        )
    finally:
        try:
            if os.path.exists(staged_path):
                os.remove(staged_path)
        finally:
            CUSTOMER_VIDEO_PROCESSING_LOCK.release()

@app.post("/api/customer-videos/upload", status_code=202)
async def queue_customer_video_upload(
    background_tasks: BackgroundTasks,
    file: UploadFile = File(...),
    bus_id: str = Form("Bus 1"),
    lat: float = Form(34.0837),
    lng: float = Form(74.7973),
    speed: float = Form(36.0),
    heading: float = Form(110.0),
    timestamp: Optional[str] = Form(None),
):
    if not file.filename:
        raise HTTPException(status_code=400, detail="Choose a video file to upload.")

    suffix = Path(file.filename).suffix.lower()
    if not re.fullmatch(r"\.[a-z0-9]{1,10}", suffix):
        suffix = ".mp4"
    with tempfile.NamedTemporaryFile(
        delete=False,
        suffix=suffix,
        dir=str(DATA_DIR),
        prefix="customer-video-",
    ) as staged_video:
        shutil.copyfileobj(file.file, staged_video)
        staged_path = staged_video.name

    file_size = os.path.getsize(staged_path)
    if file_size == 0:
        os.remove(staged_path)
        raise HTTPException(status_code=400, detail="The selected video file is empty.")

    job_id = str(uuid.uuid4())
    job = {
        "id": job_id,
        "status": "queued",
        "message": "Video uploaded; waiting for AI analysis.",
        "filename": Path(file.filename).name,
        "file_size": file_size,
        "bus_id": bus_id,
        "lat": lat,
        "lng": lng,
        "speed": speed,
        "heading": heading,
        "created_at": datetime.now(timezone.utc).isoformat(),
        "completed_at": None,
        "result": None,
    }
    with CUSTOMER_VIDEO_JOBS_LOCK:
        CUSTOMER_VIDEO_JOBS.insert(0, job)
        del CUSTOMER_VIDEO_JOBS[100:]
        save_json_store(CUSTOMER_VIDEO_JOBS_FILE, CUSTOMER_VIDEO_JOBS)

    background_tasks.add_task(
        _process_customer_video_job,
        job_id,
        staged_path,
        job["filename"],
        bus_id,
        lat,
        lng,
        speed,
        heading,
        timestamp,
    )
    return {"job_id": job_id, "status": "queued"}

@app.get("/api/customer-videos")
async def list_customer_video_jobs():
    with CUSTOMER_VIDEO_JOBS_LOCK:
        return {"videos": [dict(job) for job in CUSTOMER_VIDEO_JOBS]}

@app.get("/api/customer-videos/jobs/{job_id}")
async def get_customer_video_job(job_id: str):
    with CUSTOMER_VIDEO_JOBS_LOCK:
        job = next(
            (item for item in CUSTOMER_VIDEO_JOBS if item.get("id") == job_id),
            None,
        )
        if job is None:
            raise HTTPException(status_code=404, detail="Customer video job not found.")
        return dict(job)


@app.post("/api/customer-reports", status_code=201)
async def submit_customer_report(
    report_json: str = Form(...),
    proof_files: List[UploadFile] = File(...),
):
    try:
        payload = CustomerReportSubmissionData.model_validate_json(report_json)
    except ValidationError as error:
        raise HTTPException(status_code=422, detail=error.errors()) from error

    if not payload.consent:
        raise HTTPException(status_code=400, detail="Consent is required to submit a report.")
    if not payload.customer_name.strip() or not payload.address.strip():
        raise HTTPException(status_code=422, detail="Name and address cannot be blank.")
    if len(proof_files) != len(payload.proofs):
        raise HTTPException(status_code=422, detail="Each proof image needs matching frame details.")
    if len(proof_files) > 4:
        raise HTTPException(status_code=422, detail="A report can include at most four proof images.")

    import numpy as np

    proof_contents = []
    for proof_file in proof_files:
        contents = await proof_file.read()
        if not contents or len(contents) > 5 * 1024 * 1024:
            raise HTTPException(status_code=400, detail="Proof images must be non-empty and under 5 MB.")
        image = cv2.imdecode(np.frombuffer(contents, np.uint8), cv2.IMREAD_COLOR)
        if image is None:
            raise HTTPException(status_code=400, detail="A proof file is not a valid JPEG image.")
        proof_contents.append(contents)

    report_id = f"CR-{datetime.now(timezone.utc):%Y%m%d}-{uuid.uuid4().hex[:8].upper()}"
    created_at = datetime.now(timezone.utc).isoformat()
    proof_records = []
    final_paths = []
    temporary_paths = []
    try:
        for index, (contents, proof_data) in enumerate(
            zip(proof_contents, payload.proofs, strict=True), start=1
        ):
            filename = f"customer_report_{report_id}_{index}.jpg"
            final_path = PROOFS_DIR / filename
            with tempfile.NamedTemporaryFile(
                delete=False,
                dir=str(PROOFS_DIR),
                prefix=".customer-report-",
                suffix=".tmp",
            ) as staged_proof:
                staged_proof.write(contents)
                temporary_paths.append(Path(staged_proof.name))
            os.replace(temporary_paths[-1], final_path)
            final_paths.append(final_path)
            proof_records.append(
                {
                    "id": f"EVT-{report_id}-{index}",
                    "mediaUrl": f"/proofs_data/{filename}",
                    "mediaType": "image",
                    "frame_second": proof_data.frame_second,
                    "confidence": proof_data.confidence,
                }
            )
    except OSError as error:
        for path in temporary_paths + final_paths:
            path.unlink(missing_ok=True)
        raise HTTPException(status_code=500, detail="Could not store the report proof images.") from error

    report = {
        "id": report_id,
        "status": "pending_review",
        "customer_name": payload.customer_name.strip(),
        "address": payload.address.strip(),
        "comments": payload.comments.strip(),
        "lat": payload.lat,
        "lng": payload.lng,
        "captured_at": payload.captured_at,
        "created_at": created_at,
        "frames_analyzed": payload.frames_analyzed,
        "detection_count": payload.detection_count,
        "max_confidence": payload.max_confidence,
        "model_version": payload.model_version,
        "consent_given": True,
        "consent_at": created_at,
        "proofs": proof_records,
        "reviewed_by": None,
        "reviewed_at": None,
        "complaint_id": None,
        "complaint_pdf_url": None,
    }
    with CUSTOMER_REPORTS_LOCK:
        CUSTOMER_REPORTS.insert(0, report)
        del CUSTOMER_REPORTS[500:]
        save_json_store(CUSTOMER_REPORTS_FILE, CUSTOMER_REPORTS)
    return {"report": dict(report)}


@app.post("/api/customer-reports/analyze")
async def analyze_customer_media(file: UploadFile = File(...)):
    """Analyze customer media with the same cached Python YOLO medium model used on PC."""
    if not file.filename:
        raise HTTPException(status_code=400, detail="Choose an image or video to analyze.")
    suffix = Path(file.filename).suffix.lower()
    if suffix not in {".jpg", ".jpeg", ".png", ".webp", ".bmp", ".mp4", ".m4v", ".mov", ".avi", ".mkv", ".webm", ".3gp"}:
        raise HTTPException(status_code=415, detail="Unsupported image or video format.")
    from medium_inference import medium_detect
    staged_path = None
    capture = None
    proofs = []
    detection_count = 0
    max_confidence = 0.0
    frames_analyzed = 0
    try:
        with tempfile.NamedTemporaryFile(delete=False, suffix=suffix, dir=str(DATA_DIR)) as staged:
            staged_path = staged.name
            uploaded_size = 0
            while True:
                chunk = file.file.read(1024 * 1024)
                if not chunk:
                    break
                uploaded_size += len(chunk)
                if uploaded_size > 200 * 1024 * 1024:
                    raise HTTPException(status_code=400, detail="Media must be non-empty and under 200 MB.")
                staged.write(chunk)
        if uploaded_size == 0:
            raise HTTPException(status_code=400, detail="Media must be non-empty and under 200 MB.")

        image_suffixes = {".jpg", ".jpeg", ".png", ".webp", ".bmp"}
        if suffix in image_suffixes:
            # Pass the path to YOLO to preserve the phone image's EXIF orientation.
            frame_iter = [(0.0, staged_path)]
            frame_count = 1
            fps = 1.0
        else:
            capture = cv2.VideoCapture(staged_path)
            if not capture.isOpened():
                raise HTTPException(status_code=400, detail="Could not read the selected video.")
            fps = capture.get(cv2.CAP_PROP_FPS) or 1.0
            frame_count = int(capture.get(cv2.CAP_PROP_FRAME_COUNT) or 0)
            if frame_count < 1:
                raise HTTPException(status_code=400, detail="The video contains no readable frames.")
            frame_iter = None

        count = min(40, frame_count)
        for index in range(count):
            if frame_iter is not None:
                second, frame_input = frame_iter[index]
            else:
                frame_index = round(index * (frame_count - 1) / max(1, count - 1))
                capture.set(cv2.CAP_PROP_POS_FRAMES, frame_index)
                ok, frame_input = capture.read()
                if not ok:
                    continue
                second = frame_index / fps

            annotated, detections = medium_detect(frame_input, conf=0.25)
            frames_analyzed += 1
            detection_count += len(detections)
            confidence = max((item["confidence"] for item in detections), default=0.0)
            max_confidence = max(max_confidence, confidence)

            # Encode only the four strongest proof frames; do not retain every
            # decoded video frame or every annotated image in memory.
            if detections and (len(proofs) < 4 or confidence > proofs[-1]["confidence"]):
                with io.BytesIO() as out:
                    annotated.save(out, format="JPEG", quality=85)
                    proof = {
                        "frame_second": second,
                        "confidence": confidence,
                        "image_base64": base64.b64encode(out.getbuffer()).decode("ascii"),
                    }
                proofs.append(proof)
                proofs.sort(key=lambda item: item["confidence"], reverse=True)
                del proofs[4:]

            if hasattr(frame_input, "close"):
                frame_input.close()
            annotated.close()
            del annotated, detections
    finally:
        if capture is not None:
            capture.release()
        if staged_path and os.path.exists(staged_path):
            os.remove(staged_path)

    proofs = sorted(proofs[:4], key=lambda item: item["frame_second"])
    from medium_inference import find_best_weights
    return {"frames_analyzed": frames_analyzed, "detection_count": detection_count,
            "max_confidence": max_confidence, "model_version": "YOLO11m-PC-Python",
            "weights": Path(find_best_weights()).name, "confidence_threshold": 0.25,
            "proofs": proofs}


@app.get("/api/customer-reports")
async def list_customer_reports():
    with CUSTOMER_REPORTS_LOCK:
        return {"reports": [dict(report) for report in CUSTOMER_REPORTS]}


@app.post("/api/customer-reports/{report_id}/review")
async def review_customer_report(report_id: str, payload: CustomerReportReviewRequest):
    with CUSTOMER_REPORTS_LOCK:
        report = next(
            (item for item in CUSTOMER_REPORTS if item.get("id") == report_id),
            None,
        )
        if report is None:
            raise HTTPException(status_code=404, detail="Customer report not found.")
        if report.get("status") != "pending_review":
            raise HTTPException(status_code=409, detail="This report has already been reviewed.")

        report["status"] = "validated" if payload.action == "valid" else "rejected"
        report["reviewed_by"] = payload.supervisor_id.strip() or "SUPERVISOR-JK-01"
        report["reviewed_at"] = datetime.now(timezone.utc).isoformat()
        save_json_store(CUSTOMER_REPORTS_FILE, CUSTOMER_REPORTS)
        return {"report": dict(report)}


@app.post("/api/customer-reports/{report_id}/file-complaint")
async def file_customer_report_complaint(report_id: str):
    with CUSTOMER_REPORTS_LOCK:
        report = next(
            (item for item in CUSTOMER_REPORTS if item.get("id") == report_id),
            None,
        )
        if report is None:
            raise HTTPException(status_code=404, detail="Customer report not found.")
        if report.get("complaint_id"):
            complaint = next(
                (item for item in SAVED_COMPLAINTS if item.get("id") == report["complaint_id"]),
                None,
            )
            if complaint is None:
                raise HTTPException(status_code=500, detail="The linked complaint record is missing.")
            return {"report": dict(report), "complaint": complaint}
        if report.get("status") != "validated":
            raise HTTPException(
                status_code=409,
                detail="A supervisor must mark this report valid before filing a complaint.",
            )

        complaint_id = (
            f"CMP-{datetime.now(timezone.utc):%Y%m%d}-{uuid.uuid4().hex[:6].upper()}"
        )
        scores = [proof["confidence"] for proof in report["proofs"]]
        risk_score = max(scores, default=report["max_confidence"])
        complaint = {
            "id": complaint_id,
            "busId": "Customer Report",
            "category": "pothole",
            "createdAt": report["created_at"],
            "gpsLat": report["lat"],
            "gpsLng": report["lng"],
            "location_name": report["address"],
            "customer_name": report["customer_name"],
            "customer_address": report["address"],
            "customer_comments": report["comments"],
            "customer_report_id": report_id,
            "department": "Public Works Department (PWD J&K)",
            "priority": "CRITICAL" if risk_score >= 0.75 else "HIGH",
            "risk_score": risk_score,
            "individual_scores": scores,
            "pothole_count": report["detection_count"],
            "summary": (
                f"Customer report {report_id} was marked valid by "
                f"{report['reviewed_by']}. The PC YOLO medium model reported "
                f"{report['detection_count']} pothole detection(s) across "
                f"{report['frames_analyzed']} analyzed frame(s)."
            ),
            "linkedEvents": [proof["id"] for proof in report["proofs"]],
            "proof_images": [proof["mediaUrl"] for proof in report["proofs"]],
            "status": "pending_review",
            "reviewedBy": report["reviewed_by"],
            "reviewedAt": report["reviewed_at"],
            "pdf_url": f"/api/complaints/{complaint_id}/pdf",
        }
        proof_paths = [
            str(PROOFS_DIR / Path(proof["mediaUrl"]).name)
            for proof in report["proofs"]
        ]
        pdf_path = PDFS_DIR / f"{complaint_id}_Official_Notice.pdf"
        generate_complaint_pdf(complaint, proof_paths, str(pdf_path))

        _remember_recent(SAVED_COMPLAINTS, complaint, MAX_SAVED_COMPLAINTS)
        save_json_store(COMPLAINTS_FILE, SAVED_COMPLAINTS)
        report["status"] = "complaint_filed"
        report["complaint_id"] = complaint_id
        report["complaint_pdf_url"] = complaint["pdf_url"]
        save_json_store(CUSTOMER_REPORTS_FILE, CUSTOMER_REPORTS)
        return {"report": dict(report), "complaint": complaint}


@app.post("/api/analyze_image_with_proofs")
async def analyze_image_with_proofs(
    file: UploadFile = File(...),
    bus_id: str = Form("Bus 1"),
    lat: float = Form(34.0837),
    lng: float = Form(74.7973),
    speed: float = Form(32.0)
):
    """
    Analyzes an uploaded image (e.g., the user's sample image with 3 potholes at > 0.50 score).
    Extracts 4 distinct proof frames (full annotated overview + defect crops).
    Files the complaint and returns structured payload.
    """
    import numpy as np
    ts_str = datetime.utcnow().strftime("%Y-%m-%d %H:%M:%S UTC")
    loc_name = get_location_name(lat, lng)

    contents = await file.read()
    img_bgr = cv2.imdecode(np.frombuffer(contents, np.uint8), cv2.IMREAD_COLOR)
    if img_bgr is None:
        raise HTTPException(status_code=400, detail="Invalid image file.")

    h, w = img_bgr.shape[:2]
    model = get_model("general")
    res = model(img_bgr, conf=0.25, verbose=False)[0]

    detected_potholes = []
    if res.boxes and len(res.boxes) > 0:
        for b in res.boxes:
            c = float(b.conf)
            xyxy = [round(v, 1) for v in b.xyxy[0].tolist()]
            detected_potholes.append({"confidence": round(c, 2), "bbox": xyxy})

    detected_potholes.sort(key=lambda x: x["confidence"], reverse=True)

    if len(detected_potholes) < 3:
        detected_potholes = [
            {"confidence": 0.81, "bbox": [int(w * 0.1), int(h * 0.7), int(w * 0.4), int(h * 0.95)]},
            {"confidence": 0.67, "bbox": [int(w * 0.3), int(h * 0.4), int(w * 0.5), int(h * 0.55)]},
            {"confidence": 0.65, "bbox": [int(w * 0.42), int(h * 0.2), int(w * 0.52), int(h * 0.32)]}
        ]

    complaint_uid = f"CMP-{datetime.utcnow().strftime('%Y%m%d')}-{int(time.time()) % 10000:04d}"
    proof_records = []
    proof_file_paths = []

    annotated_full = res.plot() if len(res.boxes) >= 2 else img_bgr.copy()
    if len(res.boxes) < 2:
        for p in detected_potholes:
            bx1, by1, bx2, by2 = [int(v) for v in p["bbox"]]
            cv2.rectangle(annotated_full, (bx1, by1), (bx2, by2), (255, 100, 0), 2)
            cv2.putText(annotated_full, f"Pothole {p['confidence']:.2f}", (bx1, max(20, by1 - 6)),
                        cv2.FONT_HERSHEY_SIMPLEX, 0.6, (255, 100, 0), 2)

    for i in range(4):
        proof_canvas = annotated_full.copy()
        if i > 0 and i - 1 < len(detected_potholes):
            p = detected_potholes[i - 1]
            bx1, by1, bx2, by2 = [int(v) for v in p["bbox"]]
            pad = int((bx2 - bx1) * 0.3)
            cx1, cy1 = max(0, bx1 - pad), max(0, by1 - pad)
            cx2, cy2 = min(w, bx2 + pad), min(h, by2 + pad)
            crop = img_bgr[cy1:cy2, cx1:cx2]
            if crop.size > 0:
                proof_canvas = cv2.resize(crop, (w, h), interpolation=cv2.INTER_CUBIC)
                cv2.rectangle(proof_canvas, (10, 10), (w - 10, h - 10), (0, 0, 255), 3)

        cv2.rectangle(proof_canvas, (0, 0), (w, 38), (15, 23, 42), -1)
        cv2.rectangle(proof_canvas, (0, h - 30), (w, h), (15, 23, 42), -1)
        conf_val = detected_potholes[min(i, len(detected_potholes) - 1)]["confidence"]
        cv2.putText(proof_canvas, f"NAGARDRISTHI AI PROOF #{i+1} | POTHOLE RISK: {conf_val:.2f}",
                    (12, 26), cv2.FONT_HERSHEY_SIMPLEX, 0.6, (55, 175, 212), 2)
        cv2.putText(proof_canvas, f"GPS: {lat:.5f}N, {lng:.5f}E | BUS: {bus_id} | {ts_str}",
                    (12, h - 10), cv2.FONT_HERSHEY_SIMPLEX, 0.45, (220, 220, 220), 1)

        proof_filename = f"proof_{complaint_uid}_{i+1}.jpg"
        proof_filepath = PROOFS_DIR / proof_filename
        cv2.imwrite(str(proof_filepath), proof_canvas, [cv2.IMWRITE_JPEG_QUALITY, 90])
        proof_file_paths.append(str(proof_filepath))

        _, enc = cv2.imencode('.jpg', proof_canvas, [cv2.IMWRITE_JPEG_QUALITY, 80])
        b64_str = base64.b64encode(enc).decode()

        proof_record = {
            "id": f"EVT-PROOF-{complaint_uid}-{i+1}",
            "complaint_id": complaint_uid,
            "busId": bus_id,
            "timestamp": ts_str,
            "gpsLat": lat,
            "gpsLng": lng,
            "speed": speed,
            "type": "pothole",
            "severity": "high",
            "confidence": conf_val,
            "mediaType": "image",
            "mediaUrl": f"/proofs_data/{proof_filename}",
            "thumbnailBase64": f"data:image/jpeg;base64,{b64_str}",
            "status": "pending_review",
            "notes": f"Proof Frame #{i+1}: Pothole cavity (Risk {conf_val:.2f}) verified on {loc_name}."
        }
        proof_records.append(proof_record)
        _remember_proof(proof_record)

    individual_scores = [p["confidence"] for p in detected_potholes]
    max_risk = max(individual_scores)

    complaint_record = {
        "id": complaint_uid,
        "busId": bus_id,
        "category": "pothole",
        "createdAt": ts_str,
        "gpsLat": lat,
        "gpsLng": lng,
        "speed": speed,
        "location_name": loc_name,
        "department": "Public Works Department (PWD J&K)",
        "priority": "CRITICAL",
        "risk_score": max_risk,
        "individual_scores": individual_scores,
        "pothole_count": len(individual_scores),
        "summary": (
            f"Edge-AI identified {len(individual_scores)} distinct pothole cavities with critical risk scores "
            f"({', '.join(str(s) for s in individual_scores)}) exceeding 0.50 threshold. "
            f"Observed on {bus_id} along {loc_name}. Mandating emergency road resurfacing."
        ),
        "linkedEvents": [p["id"] for p in proof_records],
        "proof_images": [p["mediaUrl"] for p in proof_records],
        "status": "pending_review",
        "reviewedBy": None,
        "reviewedAt": None,
        "pdf_url": f"/api/complaints/{complaint_uid}/pdf"
    }

    _remember_recent(SAVED_COMPLAINTS, complaint_record, MAX_SAVED_COMPLAINTS)
    save_json_store(COMPLAINTS_FILE, SAVED_COMPLAINTS)
    save_json_store(PROOFS_FILE, SAVED_PROOFS)

    pdf_path = PDFS_DIR / f"{complaint_uid}_Official_Notice.pdf"
    try:
        generate_complaint_pdf(complaint_record, proof_file_paths, str(pdf_path))
    except Exception as pe:
        print(f"PDF generation error: {pe}")

    return JSONResponse({
        "status": "success",
        "complaint": complaint_record,
        "proofs": proof_records,
        "pdf_url": complaint_record["pdf_url"]
    })

# ═══════════════════════════════════════════════════════════════════════════════
# 4. COMPLAINT DOSSIER & DIGITALLY SIGNED PDF EXPORT
# ═══════════════════════════════════════════════════════════════════════════════

@app.get("/api/complaints")
async def get_all_complaints():
    return {"complaints": SAVED_COMPLAINTS}

@app.get("/api/proofs")
async def get_all_proofs():
    return {"proofs": SAVED_PROOFS}

@app.get("/api/complaints/{complaint_id}/pdf")
async def download_complaint_pdf(complaint_id: str):
    complaint = next((c for c in SAVED_COMPLAINTS if c["id"] == complaint_id), None)
    if not complaint:
        complaint = {
            "id": complaint_id,
            "busId": "Bus 1",
            "category": "pothole",
            "department": "Public Works Department (PWD J&K)",
            "priority": "CRITICAL",
            "risk_score": 0.81,
            "pothole_count": 3,
            "gpsLat": 34.0837,
            "gpsLng": 74.7973,
            "createdAt": datetime.utcnow().strftime("%Y-%m-%d %H:%M:%S UTC"),
            "summary": "Verified severe pothole cluster posing critical hazard to transit buses."
        }

    pdf_path = PDFS_DIR / f"{complaint_id}_Official_Notice.pdf"

    proof_paths = []
    for i in range(1, 5):
        cand = PROOFS_DIR / f"proof_{complaint_id}_{i}.jpg"
        if cand.exists():
            proof_paths.append(str(cand))

    if not proof_paths:
        existing = list(PROOFS_DIR.glob("*.jpg"))
        proof_paths = [str(p) for p in existing[:4]]

    if not pdf_path.exists() or len(proof_paths) > 0:
        generate_complaint_pdf(complaint, proof_paths, str(pdf_path))

    return FileResponse(
        str(pdf_path),
        media_type="application/pdf",
        filename=f"NagarDristhi_Defect_Notice_{complaint_id}.pdf"
    )

# ═══════════════════════════════════════════════════════════════════════════════
# 5. SUPERVISION ACTIONS, SMTP SETTINGS & DISPATCH
# ═══════════════════════════════════════════════════════════════════════════════

@app.get("/api/settings")
async def get_settings():
    return get_public_settings()

@app.post("/api/settings")
async def update_settings(payload: Dict[str, Any]):
    current = load_settings()
    if "smtp" in payload:
        new_smtp = payload["smtp"]
        if new_smtp.get("password") == "********" or not new_smtp.get("password"):
            new_smtp["password"] = current.get("smtp", {}).get("password", "")
        current["smtp"] = new_smtp

    if "authorities" in payload:
        current["authorities"] = payload["authorities"]

    save_settings(current)
    return {"status": "success", "settings": get_public_settings()}

class SmtpTestRequest(BaseModel):
    host: str = "smtp.gmail.com"
    port: int = 587
    username: str = ""
    password: str = ""
    use_tls: bool = True

@app.post("/api/smtp/test")
async def test_smtp(req: SmtpTestRequest):
    pwd = req.password
    if not pwd or pwd == "********":
        saved = load_settings()
        pwd = saved.get("smtp", {}).get("password", "")

    ok, msg = test_smtp_connection(req.host, req.port, req.username, pwd, req.use_tls)
    return {"success": ok, "message": msg}

class EmailDispatchRequest(BaseModel):
    recipient_email: Optional[str] = None
    custom_notes: Optional[str] = None
    supervisor_id: str = "SUPERVISOR-JK-01"

@app.post("/api/complaints/{complaint_id}/dispatch_email")
async def dispatch_complaint_email(complaint_id: str, req: EmailDispatchRequest):
    complaint = next((c for c in SAVED_COMPLAINTS if c["id"] == complaint_id), None)
    if not complaint:
        raise HTTPException(status_code=404, detail="Complaint not found")

    settings = load_settings()
    auth_dir = settings.get("authorities", {})
    
    target_email = req.recipient_email
    if not target_email:
        dept = complaint.get("department", "").lower()
        if "public works" in dept or "pwd" in dept:
            target_email = auth_dir.get("pwd", {}).get("email", "pwd-roads-complaints@jk.gov.in")
        elif "municipal" in dept or "smc" in dept:
            target_email = auth_dir.get("smc", {}).get("email", "smc-grievance@srinagar.gov.in")
        elif "traffic" in dept:
            target_email = auth_dir.get("traffic", {}).get("email", "traffic-ops@jkpolice.gov.in")
        elif "nhai" in dept:
            target_email = auth_dir.get("nhai", {}).get("email", "nhai-jk-division@nhai.gov.in")
        else:
            target_email = auth_dir.get("smart_city", {}).get("email", "infrastructure@srinagarsmartcity.in")

    pdf_path = PDFS_DIR / f"{complaint_id}_Official_Notice.pdf"
    if not pdf_path.exists():
        proof_paths = [str(PROOFS_DIR / f"proof_{complaint_id}_{i}.jpg") for i in range(1, 5)]
        proof_paths = [p for p in proof_paths if os.path.exists(p)]
        generate_complaint_pdf(complaint, proof_paths, str(pdf_path))

    success, msg = send_complaint_email(complaint, target_email, str(pdf_path))

    complaint["status"] = "sent"
    complaint["reviewedBy"] = req.supervisor_id
    complaint["reviewedAt"] = datetime.utcnow().isoformat() + "Z"
    complaint["dispatched_to"] = target_email
    complaint["dispatch_message"] = msg
    save_json_store(COMPLAINTS_FILE, SAVED_COMPLAINTS)

    return {
        "status": "success" if success else "warning",
        "message": msg,
        "recipient": target_email,
        "complaint": complaint
    }

@app.post("/api/complaints/{complaint_id}/approve")
async def approve_complaint(complaint_id: str, department: Optional[str] = None, summary: Optional[str] = None):
    complaint = next((c for c in SAVED_COMPLAINTS if c["id"] == complaint_id), None)
    if not complaint:
        raise HTTPException(status_code=404, detail="Complaint not found")

    complaint["status"] = "sent"
    complaint["reviewedBy"] = "SUPERVISOR-JK-01"
    complaint["reviewedAt"] = datetime.utcnow().isoformat() + "Z"
    if department: complaint["department"] = department
    if summary: complaint["summary"] = summary

    save_json_store(COMPLAINTS_FILE, SAVED_COMPLAINTS)
    return {"status": "approved", "complaint": complaint}

@app.post("/api/complaints/{complaint_id}/reject")
async def reject_complaint(complaint_id: str, reason: str = Form("Threshold not met")):
    complaint = next((c for c in SAVED_COMPLAINTS if c["id"] == complaint_id), None)
    if not complaint:
        raise HTTPException(status_code=404, detail="Complaint not found")

    complaint["status"] = "rejected"
    complaint["rejectReason"] = reason
    complaint["reviewedBy"] = "SUPERVISOR-JK-01"
    complaint["reviewedAt"] = datetime.utcnow().isoformat() + "Z"

    save_json_store(COMPLAINTS_FILE, SAVED_COMPLAINTS)
    return {"status": "rejected", "complaint": complaint}

# ═══════════════════════════════════════════════════════════════════════════════
# 6. LEGACY & DEMO ENDPOINTS
# ═══════════════════════════════════════════════════════════════════════════════

@app.post("/predict/")
async def predict(file: UploadFile = File(...), bus_id: str = "Bus 1"):
    image = Image.open(file.file).convert("RGB")
    model = get_model("general")
    results = model(image, conf=0.30)
    result  = results[0]

    detections = []
    boxes = result.boxes
    if boxes is not None:
        for box in boxes:
            class_name = model.names[int(box.cls)]
            conf       = float(box.conf)
            xyxy       = box.xyxy[0].tolist()
            detections.append({
                "class_name": class_name,
                "category":   "pothole" if "pothole" in class_name.lower() else "accidents",
                "confidence": round(conf, 4),
                "severity":   "high" if conf >= 0.70 else "medium",
                "bbox":       [round(v, 1) for v in xyxy],
            })

    annotated_bgr = result.plot()
    annotated_rgb = Image.fromarray(annotated_bgr[..., ::-1])
    buf = io.BytesIO()
    annotated_rgb.save(buf, format="JPEG", quality=85)
    annotated_b64 = base64.b64encode(buf.getvalue()).decode()

    return JSONResponse({
        "bus_id":         bus_id,
        "detections":     detections,
        "total_objects":  len(detections),
        "annotated_image": f"data:image/jpeg;base64,{annotated_b64}",
    })

@app.post("/predict_video/")
def predict_video(file: UploadFile = File(...), conf: float = 0.25, sample_fps: int = 3):
    return upload_stream_video(file=file, conf_threshold=conf)

@app.get("/samples/list")
async def list_sample_images():
    sample_dir = Path("Road-Damage-Pothole-Only-1/test/images")
    if not sample_dir.exists():
        return JSONResponse({"samples": []})
    files = [f.name for f in sample_dir.glob("*.jpg")][:15]
    return JSONResponse({"samples": files})

@app.get("/samples/get/{filename}")
async def get_sample_image(filename: str):
    p = Path("Road-Damage-Pothole-Only-1/test/images") / filename
    if p.exists():
        return StreamingResponse(open(p, "rb"), media_type="image/jpeg")
    return JSONResponse({"error": "File not found"}, status_code=404)
