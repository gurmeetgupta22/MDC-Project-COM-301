#!/usr/bin/env bash
# ==============================================================================
# NagarDristhi Public Hub Launcher (Works over 4G/5G Mobile Data — No Same Wi-Fi)
# ==============================================================================
# Starts the FastAPI + Web Dashboard server on port 8000 and opens a public
# HTTPS tunnel so your phone can stream/upload video from any mobile network.

set -e

PORT=8000
echo "🚀 Starting NagarDristhi AI Edge Hub on port $PORT..."

# Activate venv if present
if [ -f "venv/bin/activate" ]; then
  source venv/bin/activate
fi

# Start FastAPI server in background
uvicorn app:app --host 0.0.0.0 --port $PORT &
SERVER_PID=$!

cleanup() {
  echo ""
  echo "🛑 Shutting down NagarDristhi Hub..."
  kill $SERVER_PID 2>/dev/null || true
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
