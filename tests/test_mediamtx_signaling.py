import unittest
from unittest.mock import patch

import requests
from fastapi.testclient import TestClient

import app


class MediaMtxSignalingTests(unittest.TestCase):
    def setUp(self):
        self.client = TestClient(app.app)

    def test_registered_urls_share_the_live_bus_path(self):
        self.assertEqual(
            app._media_whep_path("Bus 1"),
            "/api/mediamtx/live/bus1/whep",
        )
        self.assertEqual(
            app._media_rtsp_url("Bus 1"),
            "rtsp://127.0.0.1:8554/live/bus1",
        )

    def test_whip_session_location_is_rewritten_for_proxy(self):
        upstream_response = requests.Response()
        upstream_response.status_code = 201
        upstream_response._content = b"answer sdp"
        upstream_response.headers["content-type"] = "application/sdp"
        upstream_response.headers["location"] = "/live/bus1/whip/session-id"

        with patch.object(
            app.requests,
            "request",
            return_value=upstream_response,
        ) as upstream_request:
            response = self.client.post(
                "/api/mediamtx/live/bus1/whip",
                content="offer sdp",
                headers={"content-type": "application/sdp"},
            )

        self.assertEqual(response.status_code, 201)
        self.assertEqual(
            response.headers["location"],
            "/api/mediamtx/live/bus1/whip/session-id",
        )
        self.assertEqual(
            upstream_request.call_args.args[:2],
            ("POST", "http://127.0.0.1:8889/live/bus1/whip"),
        )

    def test_whip_session_delete_is_proxied_to_media_server(self):
        upstream_response = requests.Response()
        upstream_response.status_code = 204
        upstream_response._content = b""

        with patch.object(
            app.requests,
            "request",
            return_value=upstream_response,
        ) as upstream_request:
            response = self.client.delete(
                "/api/mediamtx/live/bus1/whip/session-id"
            )

        self.assertEqual(response.status_code, 204)
        self.assertEqual(
            upstream_request.call_args.args[:2],
            (
                "DELETE",
                "http://127.0.0.1:8889/live/bus1/whip/session-id",
            ),
        )


if __name__ == "__main__":
    unittest.main()
