#!/usr/bin/env bash
# ==============================================================================
# NagarDristhi Public Hub Launcher (Works over 4G/5G Mobile Data — No Same Wi-Fi)
# ==============================================================================
# Starts MediaMTX, FastAPI + the web dashboard, then opens the HTTPS signaling
# tunnel. WebRTC media itself uses the public host's UDP/TCP ICE port.

set -e

PORT=8000
echo "🚀 Starting NagarDristhi AI Edge Hub on port $PORT..."

# Activate venv if present
if [ -f "venv/bin/activate" ]; then
  source venv/bin/activate
fi

mkdir -p data

MEDIAMTX_PID=
if [ -x "mediamtx/mediamtx" ]; then
  if [ -n "${MEDIAMTX_PUBLIC_HOST:-}" ]; then
    export MTX_WEBRTCADDITIONALHOSTS="$MEDIAMTX_PUBLIC_HOST"
  else
    echo "⚠️  Set MEDIAMTX_PUBLIC_HOST to the public IP/DNS name for 4G/5G WebRTC."
  fi
  (cd mediamtx && ./mediamtx mediamtx.yml) > data/mediamtx.log 2>&1 &
  MEDIAMTX_PID=$!
else
  echo "❌ Bundled MediaMTX executable not found at mediamtx/mediamtx."
  exit 1
fi

# Start FastAPI server in background (quiet access logs so tunnel URL stays visible)
PYTHONUNBUFFERED=1 uvicorn app:app --host 0.0.0.0 --port $PORT --no-access-log > data/uvicorn.log 2>&1 &
SERVER_PID=$!

cleanup() {
  echo ""
  echo "🛑 Shutting down NagarDristhi Hub..."
  kill $SERVER_PID 2>/dev/null || true
  if [ -n "$MEDIAMTX_PID" ]; then
    kill "$MEDIAMTX_PID" 2>/dev/null || true
  fi
}
trap cleanup EXIT

sleep 2
echo "✅ Local Dashboard & API running at: http://localhost:$PORT"
echo ""
echo "🌐 Opening Public HTTPS Tunnel for 4G/5G Mobile Network..."
echo "   Copy the https://... URL printed below into your Flutter App -> Settings -> Server URL"
echo "------------------------------------------------------------------------------"

if command -v cloudflared >/dev/null 2>&1; then
  cloudflared tunnel --url http://localhost:$PORT
elif command -v ngrok >/dev/null 2>&1; then
  ngrok http $PORT
else
  # Zero-install public HTTPS tunnel via localhost.run over SSH
  ssh -o StrictHostKeyChecking=no -o ServerAliveInterval=30 -R 80:localhost:$PORT nokey@localhost.run
fi
