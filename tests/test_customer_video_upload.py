import io
import json
import tempfile
import unittest
from pathlib import Path
from types import SimpleNamespace
from unittest.mock import patch

import numpy as np
from fastapi.responses import JSONResponse
from fastapi.testclient import TestClient

import app


class CustomerVideoUploadTests(unittest.TestCase):
    def setUp(self):
        self.client = TestClient(app.app)
        self.temp_dir = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp_dir.cleanup)
        self.jobs_file = Path(self.temp_dir.name) / "customer_video_jobs.json"
        self.jobs_patch = patch.object(app, "CUSTOMER_VIDEO_JOBS", [])
        self.jobs_patch.start()
        self.addCleanup(self.jobs_patch.stop)
        self.jobs_file_patch = patch.object(
            app, "CUSTOMER_VIDEO_JOBS_FILE", self.jobs_file
        )
        self.jobs_file_patch.start()
        self.addCleanup(self.jobs_file_patch.stop)

    def test_customer_upload_returns_persisted_analysis_result(self):
        def fake_analyze(*, file, bus_id, **kwargs):
            self.assertEqual(file.file.read(), b"fake video")
            self.assertEqual(bus_id, "Bus 2")
            self.assertEqual(kwargs["lat"], 34.1)
            return JSONResponse(
                {
                    "status": "success",
                    "message": "Detected one pothole.",
                    "complaint": {"id": "CMP-TEST"},
                    "proofs": [
                        {
                            "id": "PROOF-TEST",
                            "mediaUrl": "/proofs_data/proof-test.jpg",
                            "thumbnailBase64": "large image data",
                        }
                    ],
                    "telemetry": {"total_potholes_found": 1},
                }
            )

        with patch.object(app, "upload_stream_video", side_effect=fake_analyze):
            response = self.client.post(
                "/api/customer-videos/upload",
                data={"bus_id": "Bus 2", "lat": "34.1", "lng": "74.8"},
                files={"file": ("sample.mp4", b"fake video", "video/mp4")},
            )

        self.assertEqual(response.status_code, 202)
        job_id = response.json()["job_id"]
        job_response = self.client.get(f"/api/customer-videos/jobs/{job_id}")
        self.assertEqual(job_response.status_code, 200)
        job = job_response.json()
        self.assertEqual(job["status"], "completed")
        self.assertEqual(job["result"]["complaint"]["id"], "CMP-TEST")
        self.assertEqual(
            job["result"]["proofs"][0]["mediaUrl"],
            "/proofs_data/proof-test.jpg",
        )
        self.assertNotIn("thumbnailBase64", job["result"]["proofs"][0])

        listed = self.client.get("/api/customer-videos").json()["videos"]
        self.assertEqual(listed[0]["id"], job_id)
        self.assertEqual(json.loads(self.jobs_file.read_text())[0]["id"], job_id)

    def test_failed_analysis_is_reported_in_job_status(self):
        with patch.object(
            app,
            "upload_stream_video",
            side_effect=app.HTTPException(status_code=400, detail="Invalid video."),
        ):
            response = self.client.post(
                "/api/customer-videos/upload",
                files={"file": ("bad.mp4", b"not a video", "video/mp4")},
            )

        self.assertEqual(response.status_code, 202)
        job = self.client.get(
            f"/api/customer-videos/jobs/{response.json()['job_id']}"
        ).json()
        self.assertEqual(job["status"], "failed")
        self.assertEqual(job["message"], "Invalid video.")

    def test_video_with_no_detections_does_not_create_fake_complaint(self):
        class Capture:
            def __init__(self):
                self.frames = [np.zeros((16, 16, 3), dtype=np.uint8)]

            def isOpened(self):
                return True

            def get(self, prop):
                if prop == app.cv2.CAP_PROP_FPS:
                    return 30
                if prop == app.cv2.CAP_PROP_FRAME_COUNT:
                    return 1
                return 0

            def read(self):
                if self.frames:
                    return True, self.frames.pop()
                return False, None

            def grab(self):
                return False

            def release(self):
                return None

        class Model:
            names = {}

            def __call__(self, frame, conf, imgsz, verbose):
                if conf <= 0 or imgsz <= 0 or verbose:
                    raise AssertionError("Unexpected inference options.")
                return [SimpleNamespace(boxes=None, plot=lambda: frame.copy())]

        store_dir = Path(self.temp_dir.name)
        complaints = []
        proofs = []
        with (
            patch.object(app.cv2, "VideoCapture", return_value=Capture()),
            patch.object(app, "get_model", return_value=Model()),
            patch.object(app, "PROOFS_DIR", store_dir),
            patch.object(app, "PDFS_DIR", store_dir),
            patch.object(app, "COMPLAINTS_FILE", store_dir / "complaints.json"),
            patch.object(app, "PROOFS_FILE", store_dir / "proofs.json"),
            patch.object(app, "SAVED_COMPLAINTS", complaints),
            patch.object(app, "SAVED_PROOFS", proofs),
        ):
            response = app.upload_stream_video(
                file=app.UploadFile(file=io.BytesIO(b"video"), filename="sample.mp4"),
                bus_id="Bus 1",
                lat=34.0837,
                lng=74.7973,
                speed=0.0,
                heading=0.0,
                timestamp="2026-12-06T00:00:00Z",
                conf_threshold=0.35,
            )

        result = json.loads(response.body.decode("utf-8"))
        self.assertIsNone(result["complaint"])
        self.assertEqual(result["proofs"], [])
        self.assertEqual(result["telemetry"]["total_potholes_found"], 0)
        self.assertEqual(complaints, [])
        self.assertEqual(proofs, [])

    def test_detected_pothole_still_creates_a_reviewable_complaint(self):
        class Capture:
            def __init__(self):
                self.frames = [np.zeros((16, 16, 3), dtype=np.uint8)]

            def isOpened(self):
                return True

            def get(self, prop):
                if prop == app.cv2.CAP_PROP_FPS:
                    return 30
                if prop == app.cv2.CAP_PROP_FRAME_COUNT:
                    return 1
                return 0

            def read(self):
                if self.frames:
                    return True, self.frames.pop()
                return False, None

            def grab(self):
                return False

            def release(self):
                return None

        class Model:
            names = {0: "Pothole"}

            def __call__(self, frame, conf, imgsz, verbose):
                if conf <= 0 or imgsz <= 0 or verbose:
                    raise AssertionError("Unexpected inference options.")
                box = SimpleNamespace(
                    cls=0,
                    conf=0.91,
                    xyxy=[np.array([2, 2, 10, 10])],
                )
                return [
                    SimpleNamespace(
                        boxes=[box],
                        plot=lambda: frame.copy(),
                    )
                ]

        store_dir = Path(self.temp_dir.name)
        complaints = []
        proofs = []
        with (
            patch.object(app.cv2, "VideoCapture", return_value=Capture()),
            patch.object(app, "get_model", return_value=Model()),
            patch.object(app, "PROOFS_DIR", store_dir),
            patch.object(app, "PDFS_DIR", store_dir),
            patch.object(app, "COMPLAINTS_FILE", store_dir / "complaints.json"),
            patch.object(app, "PROOFS_FILE", store_dir / "proofs.json"),
            patch.object(app, "SAVED_COMPLAINTS", complaints),
            patch.object(app, "SAVED_PROOFS", proofs),
            patch.object(app, "generate_complaint_pdf"),
        ):
            response = app.upload_stream_video(
                file=app.UploadFile(file=io.BytesIO(b"video"), filename="sample.mp4"),
                bus_id="Bus 1",
                lat=34.0837,
                lng=74.7973,
                speed=0.0,
                heading=0.0,
                timestamp="2026-12-06T00:00:00Z",
                conf_threshold=0.35,
            )

        result = json.loads(response.body.decode("utf-8"))
        self.assertEqual(result["telemetry"]["total_potholes_found"], 1)
        self.assertEqual(len(result["proofs"]), 1)
        self.assertEqual(result["complaint"]["pothole_count"], 1)
        self.assertEqual(len(complaints), 1)
        self.assertEqual(len(proofs), 1)


if __name__ == "__main__":
    unittest.main()
