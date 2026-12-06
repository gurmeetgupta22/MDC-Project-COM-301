import json
import tempfile
import unittest
from contextlib import ExitStack
from pathlib import Path
from unittest.mock import patch

import numpy as np
from fastapi.testclient import TestClient

import app


class CustomerReportTests(unittest.TestCase):
    def setUp(self):
        self.temp_dir = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp_dir.cleanup)
        self.storage_dir = Path(self.temp_dir.name)
        self.proofs_dir = self.storage_dir / "proofs"
        self.pdfs_dir = self.storage_dir / "pdfs"
        self.proofs_dir.mkdir()
        self.pdfs_dir.mkdir()

        self.patches = ExitStack()
        self.addCleanup(self.patches.close)
        self.patches.enter_context(patch.object(app, "CUSTOMER_REPORTS", []))
        self.patches.enter_context(
            patch.object(
                app,
                "CUSTOMER_REPORTS_FILE",
                self.storage_dir / "customer_reports.json",
            )
        )
        self.patches.enter_context(patch.object(app, "PROOFS_DIR", self.proofs_dir))
        self.patches.enter_context(patch.object(app, "PDFS_DIR", self.pdfs_dir))
        self.patches.enter_context(
            patch.object(app, "SAVED_COMPLAINTS", [])
        )
        self.patches.enter_context(
            patch.object(app, "COMPLAINTS_FILE", self.storage_dir / "complaints.json")
        )
        self.client = TestClient(app.app)

        encoded, jpeg = app.cv2.imencode(
            ".jpg", np.zeros((32, 32, 3), dtype=np.uint8)
        )
        self.assertTrue(encoded)
        self.jpeg = jpeg.tobytes()

    def _payload(self, *, consent=True):
        return {
            "customer_name": "Test Customer",
            "address": "Road location near the north entrance",
            "comments": "Pothole is in the left lane.",
            "lat": 34.0837,
            "lng": 74.7973,
            "frames_analyzed": 12,
            "detection_count": 2,
            "max_confidence": 0.91,
            "model_version": "YOLO11m-TFLite-W8A32",
            "proofs": [{"frame_second": 2.5, "confidence": 0.91}],
            "consent": consent,
        }

    def _submit(self, payload):
        return self.client.post(
            "/api/customer-reports",
            data={"report_json": json.dumps(payload)},
            files={
                "proof_files": ("proof.jpg", self.jpeg, "image/jpeg"),
            },
        )

    def test_submission_requires_consent_and_stores_proof_only_after_opt_in(self):
        response = self._submit(self._payload(consent=False))

        self.assertEqual(response.status_code, 400)
        self.assertEqual(app.CUSTOMER_REPORTS, [])
        self.assertEqual(list(self.proofs_dir.iterdir()), [])

    def test_report_requires_valid_image_proofs(self):
        response = self.client.post(
            "/api/customer-reports",
            data={"report_json": json.dumps(self._payload())},
            files={"proof_files": ("proof.jpg", b"not an image", "image/jpeg")},
        )

        self.assertEqual(response.status_code, 400)
        self.assertEqual(app.CUSTOMER_REPORTS, [])

    def test_supervisor_validation_gates_idempotent_complaint_creation(self):
        submitted = self._submit(self._payload())
        self.assertEqual(submitted.status_code, 201)
        report = submitted.json()["report"]
        self.assertEqual(report["status"], "pending_review")
        self.assertEqual(report["proofs"][0]["confidence"], 0.91)
        self.assertEqual(len(list(self.proofs_dir.glob("customer_report_*.jpg"))), 1)

        blocked = self.client.post(
            f"/api/customer-reports/{report['id']}/file-complaint"
        )
        self.assertEqual(blocked.status_code, 409)

        reviewed = self.client.post(
            f"/api/customer-reports/{report['id']}/review",
            json={"action": "valid", "supervisor_id": "SUPERVISOR-TEST"},
        )
        self.assertEqual(reviewed.status_code, 200)
        self.assertEqual(reviewed.json()["report"]["status"], "validated")

        with patch.object(app, "generate_complaint_pdf") as generate_pdf:
            filed = self.client.post(
                f"/api/customer-reports/{report['id']}/file-complaint"
            )
            again = self.client.post(
                f"/api/customer-reports/{report['id']}/file-complaint"
            )

        self.assertEqual(filed.status_code, 200)
        self.assertEqual(again.status_code, 200)
        self.assertEqual(
            filed.json()["complaint"]["id"],
            again.json()["complaint"]["id"],
        )
        self.assertEqual(filed.json()["report"]["status"], "complaint_filed")
        self.assertEqual(len(app.SAVED_COMPLAINTS), 1)
        generate_pdf.assert_called_once()


if __name__ == "__main__":
    unittest.main()
