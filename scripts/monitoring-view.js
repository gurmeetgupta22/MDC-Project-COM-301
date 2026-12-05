/**
 * NagarDristhi: MONITORING VIEW CONTROLLER
 * Live camera feed tiles, MediaMTX RTSP/WebRTC stream status,
 * Geotagged video upload modal, and real-time detection ticker.
 */

const MonitoringView = window.MonitoringView = (() => {
  let containerEl = null;
  let tickerStreamEl = null;
  const tileCanvases = {};
  const activeBanners = {};
  const activeTilePollers = {};
  let activeModalCleanup = null;

  async function init(viewContainer) {
    containerEl = viewContainer;
    renderSkeleton();
    await loadFleetData();

    // Subscribe to DataLayer events
    DataLayer.on('newEvent', onNewEventArrived);
    DataLayer.on('busStatusChanged', () => loadFleetData());
    DataLayer.on('backendConnectionChanged', updateBackendBanner);
  }

  function renderSkeleton() {
    const isConnected = DataLayer.isBackendConnected();

    containerEl.innerHTML = `
      <div class="view-header">
        <div class="view-title-group">
          <h2>
            <i data-lucide="radio" style="color: var(--gold-light); width:18px; height:18px;"></i>
            Monitoring Dashboard · Edge Sensor Network
          </h2>
          <div class="view-desc">MEDIAMTX RTSP/WEBRTC INGESTION · 5 BUS CAMERA NODES · GEOTAGGED VIDEO PIPELINE</div>
        </div>
        <div class="header-actions">
          <!-- MediaMTX Config Info -->
          <button id="mediamtx-info-btn" class="btn btn-secondary btn-sm" title="MediaMTX RTSP & WebRTC Stream Details">
            <i data-lucide="network"></i> MediaMTX Stream Hub
          </button>

          <!-- Upload Geotagged Video from Phone/Dashcam -->
          <button id="upload-geotag-btn" class="btn btn-primary btn-sm" title="Upload video with GPS geotag from phone or dashcam">
            <i data-lucide="upload-cloud"></i> Upload Geotagged Video
          </button>

          <!-- Analyze Image with 4 Proofs -->
          <input type="file" id="inference-file-input" accept="image/*" style="display:none;" />
          <button id="analyze-image-btn" class="btn btn-secondary btn-sm" title="Upload road photo for 4-proof capture & complaint filing">
            <i data-lucide="scan-search"></i> Analyze Photo (3 Potholes)
          </button>

          <button id="toggle-backend-btn" class="btn ${isConnected ? 'btn-secondary' : 'btn-danger'} btn-sm">
            <i data-lucide="${isConnected ? 'link' : 'unplug'}"></i>
            <span id="toggle-backend-text">${isConnected ? 'Backend: Connected' : 'Connect Backend Model'}</span>
          </button>
        </div>
      </div>

      <div class="view-content" style="padding-bottom: 24px;">
        <!-- Backend Connection Status Notice -->
        <div id="backend-status-banner" class="backend-status-banner ${isConnected ? 'is-connected' : ''}" style="${isConnected ? 'display: none;' : 'display: flex;'}">
          <div class="backend-status-info">
            <div class="backend-status-icon">
              <i data-lucide="alert-octagon" style="width: 18px; height: 18px;"></i>
            </div>
            <div class="backend-status-text">
              <h4>BACKEND MODEL SERVER OFFLINE</h4>
              <p>Edge-AI neural inference model server is offline. Camera feeds are running in <strong>Standby Mode</strong> until uvicorn backend connects.</p>
            </div>
          </div>
          <div class="backend-status-actions">
            <button id="connect-now-btn" class="btn btn-primary btn-xs">
              <i data-lucide="refresh-cw"></i> Retry Handshake
            </button>
          </div>
        </div>

        <!-- MediaMTX Live Stream Status Banner (Shows 0 Live Buses by default per requirement) -->
        <div id="stream-network-banner" class="supervision-status-banner" style="background:#0F172A; border-color:#334155; margin-bottom:20px;">
          <div style="display:flex; align-items:center; gap:16px;">
            <div style="width:40px; height:40px; border-radius:50%; background:#1E293B; display:flex; align-items:center; justify-content:center; border:1px solid #D4AF37; color:#D4AF37;">
              <i data-lucide="video" style="width:20px; height:20px;"></i>
            </div>
            <div>
              <h4 id="stream-banner-title" style="color:#F8FAFC; margin:0; font-size:13.5px; display:flex; align-items:center; gap:8px;">
                <span id="stream-banner-dot" class="pulse-dot pulse-disconnected"></span>
                <span>NO LIVE BUSES CONNECTED · 0 / 5 NODES STREAMING</span>
              </h4>
              <p id="stream-banner-desc" style="color:#94A3B8; font-size:12px; margin:4px 0 0;">
                Awaiting live RTSP/WebRTC stream via <strong>MediaMTX</strong> (<code style="color:#FBBF24;">rtsp://localhost:8554</code>) or mobile phone recording upload with GPS geotag.
              </p>
            </div>
          </div>
          <div style="display:flex; gap:10px; align-items:center;">
            <span style="font-family:var(--font-mono); font-size:11px; color:#94A3B8;">
              Click any bus tile to open wide Live AI View
            </span>
          </div>
        </div>

        <div class="monitoring-layout">
          <!-- Left: 5 Bus Camera Feed Tiles -->
          <div class="camera-grid-container">
            <div id="camera-grid" class="camera-grid">
              <!-- Rendered dynamically -->
            </div>
          </div>

          <!-- Right: Live Fleet Detection Ticker -->
          <div class="telemetry-ticker-panel">
            <div class="ticker-header">
              <span class="ticker-title">
                <span class="pulse-dot"></span> LIVE FLEET TICKER
              </span>
              <span id="ticker-count" class="nav-badge badge-gold">0 DETECTIONS</span>
            </div>
            <div id="ticker-stream" class="ticker-stream">
              <!-- Live events inserted dynamically -->
            </div>
          </div>
        </div>
      </div>
    `;

    tickerStreamEl = containerEl.querySelector('#ticker-stream');

    // Attach backend connection toggles
    const toggleBackendBtn = containerEl.querySelector('#toggle-backend-btn');
    const connectNowBtn = containerEl.querySelector('#connect-now-btn');

    const handleToggle = async () => {
      const connected = await DataLayer.toggleBackendConnection();
      updateBackendBanner({ connected });
      await loadFleetData();
    };

    if (toggleBackendBtn) toggleBackendBtn.addEventListener('click', handleToggle);
    if (connectNowBtn) connectNowBtn.addEventListener('click', handleToggle);

    // MediaMTX Info modal
    containerEl.querySelector('#mediamtx-info-btn').addEventListener('click', openMediaMtxModal);

    // Geotagged Video Upload modal
    containerEl.querySelector('#upload-geotag-btn').addEventListener('click', openGeotagUploadModal);

    // ── Analyze Image → 4 Proofs & Automatic Complaint Filing ────────────────
    const analyzeBtn = containerEl.querySelector('#analyze-image-btn');
    const fileInput = containerEl.querySelector('#inference-file-input');

    if (analyzeBtn && fileInput) {
      analyzeBtn.addEventListener('click', () => {
        if (!DataLayer.isBackendConnected()) {
          if (window.App) window.App.showToast({
            title: 'Backend Not Connected',
            desc: 'Connecting to backend server at http://localhost:8000...',
            severity: 'high'
          });
        }
        fileInput.click();
      });

      fileInput.addEventListener('change', async (e) => {
        const file = e.target.files[0];
        if (!file) return;

        analyzeBtn.disabled = true;
        analyzeBtn.innerHTML = `<i data-lucide="loader-2" class="animate-spin"></i> Processing Proofs…`;
        if (window.lucide) lucide.createIcons();

        if (window.App) window.App.showToast({
          title: `Extracting AI Proofs · ${file.name}`,
          desc: `Running YOLO pothole detection & compiling 4-frame evidence dossier…`,
          severity: 'live'
        });

        try {
          const res = await DataLayer.analyzeImageWithProofs(file, {
            busId: "Bus 1",
            lat: 34.0837,
            lng: 74.7973,
            speed: 34.5
          });

          if (window.App) window.App.showToast({
            title: `✅ 4 PROOF IMAGES CAPTURED · ${res.complaint.id}`,
            desc: `${res.complaint.pothole_count} Potholes Detected (Risk > 0.50). Complaint filed in Supervision queue.`,
            severity: 'high'
          });

          await loadFleetData();
        } catch (err) {
          console.error('[MonitoringView] Analysis error:', err);
          if (window.App) window.App.showToast({
            title: 'Inference Error',
            desc: err.message,
            severity: 'high'
          });
        } finally {
          analyzeBtn.disabled = false;
          analyzeBtn.innerHTML = `<i data-lucide="scan-search"></i> Analyze Photo (3 Potholes)`;
          fileInput.value = '';
          if (window.lucide) lucide.createIcons();
        }
      });
    }

    if (window.lucide) lucide.createIcons();
  }

  function updateBackendBanner({ connected }) {
    const banner = containerEl.querySelector('#backend-status-banner');
    const toggleBtn = containerEl.querySelector('#toggle-backend-btn');
    const toggleText = containerEl.querySelector('#toggle-backend-text');

    if (banner) {
      if (connected) {
        banner.style.display = 'none';
      } else {
        banner.style.display = 'flex';
        banner.classList.remove('is-connected');
      }
    }

    if (toggleBtn && toggleText) {
      if (connected) {
        toggleBtn.className = 'btn btn-secondary btn-sm';
        toggleText.textContent = 'Backend: Connected';
      } else {
        toggleBtn.className = 'btn btn-danger btn-sm';
        toggleText.textContent = 'Connect Backend Model';
      }
    }

    if (window.lucide) lucide.createIcons();
  }

  function stopAllTilePollers() {
    Object.keys(activeTilePollers).forEach(key => {
      activeTilePollers[key].cancelled = true;
      if (activeTilePollers[key].timer) clearTimeout(activeTilePollers[key].timer);
      if (activeTilePollers[key].ws) {
        try { activeTilePollers[key].ws.close(); } catch (_) {}
      }
      if (activeTilePollers[key].lastObjectUrl) {
        try { URL.revokeObjectURL(activeTilePollers[key].lastObjectUrl); } catch (_) {}
      }
      delete activeTilePollers[key];
    });
  }

  function startLiveFramePoller(busId, imgEl, intervalMs = 33, keyPrefix = 'tile') {
    const key = `${keyPrefix}:${busId}`;
    if (activeTilePollers[key]) {
      activeTilePollers[key].cancelled = true;
      if (activeTilePollers[key].timer) clearTimeout(activeTilePollers[key].timer);
      if (activeTilePollers[key].ws) {
        try { activeTilePollers[key].ws.close(); } catch (_) {}
      }
      if (activeTilePollers[key].lastObjectUrl) {
        try { URL.revokeObjectURL(activeTilePollers[key].lastObjectUrl); } catch (_) {}
      }
    }
    const state = { cancelled: false, timer: null, ws: null, lastObjectUrl: null };
    activeTilePollers[key] = state;

    const cleanup = () => {
      state.cancelled = true;
      if (state.timer) clearTimeout(state.timer);
      if (state.ws) {
        try { state.ws.close(); } catch (_) {}
        state.ws = null;
      }
      if (state.lastObjectUrl) {
        try { URL.revokeObjectURL(state.lastObjectUrl); } catch (_) {}
        state.lastObjectUrl = null;
      }
      delete activeTilePollers[key];
    };

    const startHttpFallback = () => {
      if (state.cancelled || !document.body.contains(imgEl)) {
        cleanup();
        return;
      }
      const url = `${DataLayer.BACKEND_URL}/api/stream/latest_frame/${encodeURIComponent(busId)}?t=${Date.now()}`;
      const preloader = new Image();
      preloader.onload = () => {
        if (state.cancelled || !document.body.contains(imgEl)) return;
        imgEl.src = preloader.src;
        state.timer = setTimeout(startHttpFallback, Math.max(33, intervalMs));
      };
      preloader.onerror = () => {
        if (state.cancelled || !document.body.contains(imgEl)) return;
        state.timer = setTimeout(startHttpFallback, 400);
      };
      preloader.src = url;
    };

    try {
      const wsBase = DataLayer.BACKEND_URL.replace(/^https:/i, 'wss:').replace(/^http:/i, 'ws:');
      const ws = new WebSocket(`${wsBase}/ws/stream/view/${encodeURIComponent(busId)}`);
      ws.binaryType = 'blob';
      state.ws = ws;

      ws.onmessage = (evt) => {
        if (state.cancelled || !document.body.contains(imgEl)) {
          cleanup();
          return;
        }
        if (evt.data instanceof Blob) {
          const nextUrl = URL.createObjectURL(evt.data);
          imgEl.src = nextUrl;
          if (state.lastObjectUrl) {
            URL.revokeObjectURL(state.lastObjectUrl);
          }
          state.lastObjectUrl = nextUrl;
        }
      };

      ws.onerror = () => {
        if (!state.cancelled) {
          try { ws.close(); } catch (_) {}
        }
      };

      ws.onclose = () => {
        if (state.ws === ws) state.ws = null;
        if (!state.cancelled && document.body.contains(imgEl)) {
          state.timer = setTimeout(startHttpFallback, 150);
        }
      };
    } catch (_) {
      startHttpFallback();
    }

    return cleanup;
  }

  async function loadFleetData() {
    const buses = await DataLayer.getBuses();
    const onlineBuses = buses.filter(b => b.status === 'online');
    
    // Update MediaMTX Stream banner
    const bannerTitle = containerEl.querySelector('#stream-banner-title');
    const bannerDesc = containerEl.querySelector('#stream-banner-desc');
    const bannerDot = containerEl.querySelector('#stream-banner-dot');

    if (bannerTitle && bannerDesc && bannerDot) {
      if (onlineBuses.length > 0) {
        bannerDot.className = 'pulse-dot';
        bannerTitle.innerHTML = `
          <span class="pulse-dot"></span>
          <span style="color:#10B981;">${onlineBuses.length} / ${buses.length} BUSES STREAMING LIVE</span>
        `;
        bannerDesc.innerHTML = `Active live mobile streams connected (${onlineBuses.map(b => b.id).join(', ')}). Click any bus tile to open wide real-time AI inference view.`;
      } else {
        bannerDot.className = 'pulse-dot pulse-disconnected';
        bannerTitle.innerHTML = `
          <span class="pulse-dot pulse-disconnected"></span>
          <span style="color:#FDA4AF;">NO LIVE BUSES CONNECTED · 0 / 5 NODES STREAMING</span>
        `;
        bannerDesc.innerHTML = `
          Awaiting live stream from mobile app (<code style="color:#FBBF24;">Start Live Stream</code> or <code style="color:#FBBF24;">Record Video with Geotag</code>). Click any bus tile to inspect.
        `;
      }
    }

    const gridEl = containerEl.querySelector('#camera-grid');
    if (!gridEl) return;

    stopAllTilePollers();
    gridEl.innerHTML = '';

    buses.forEach(bus => {
      const tile = createCameraTile(bus);
      gridEl.appendChild(tile);
    });

    const initialEvents = await DataLayer.getEvents();
    renderInitialTicker(initialEvents.slice(0, 15));

    if (window.lucide) lucide.createIcons();
  }

  function createCameraTile(bus) {
    const tile = document.createElement('div');
    tile.className = 'camera-tile interactive-card';
    tile.id = `tile-${bus.id.replace(/\s+/g, '')}`;
    tile.style.cursor = 'pointer';
    tile.title = `Click to open wide real-time AI view for ${bus.id}`;

    const isConnected = DataLayer.isBackendConnected();
    const isOnline = bus.status === 'online';
    const cleanId = bus.id.replace(/\s+/g, '');

    tile.innerHTML = `
      <div class="tile-header">
        <span class="tile-bus-id">
          <i data-lucide="bus" style="width:14px; height:14px; color:var(--gold-light)"></i>
          ${bus.id}
          <span style="font-size:10.5px; font-weight:normal; color:var(--text-secondary)">(${bus.plateOrLabel})</span>
        </span>
        <span class="tile-bus-status">
          ${isOnline 
            ? `<span class="live-pill"><span class="dot"></span> LIVE STREAM</span>` 
            : `<span class="live-pill" style="background:#1E293B; color:#94A3B8; border:1px solid #334155;"><span class="dot" style="background:#64748B;"></span> STANDBY</span>`}
        </span>
      </div>

      <div class="tile-viewport">
        ${isOnline && !bus.isLocalDemo
          ? `<img id="live-img-${cleanId}" src="${DataLayer.BACKEND_URL}/api/stream/latest_frame/${encodeURIComponent(bus.id)}?t=${Date.now()}" class="tile-canvas" style="width:100%; height:100%; object-fit:cover; background:#0B0F19;" alt="Live Mobile Feed" />`
          : `<canvas id="canvas-${cleanId}" class="tile-canvas" width="400" height="250"></canvas>`
        }
        
        <!-- Stream Mode Notice -->
        <div class="tile-model-notice ${isConnected ? 'connected' : ''}">
          <i data-lucide="${isConnected ? 'check' : 'alert-circle'}" style="width:10px; height:10px;"></i>
          ${isConnected ? (isOnline ? 'LIVE AI INFERENCE · CLICK TO EXPAND' : 'STREAM STANDBY') : 'BACKEND OFFLINE'}
        </div>

        <div class="hud-watermark">
          <span>${bus.route.split('·')[0].trim()}</span>
          <span>● ${isOnline ? bus.cameraStatus : 'MEDIAMTX: rtsp://localhost:8554/live/' + bus.id.toLowerCase().replace(' ', '')}</span>
        </div>
        <div class="hud-crosshair"></div>

        <!-- Detection Banner -->
        <div id="banner-${cleanId}" class="tile-detection-banner">
          <div class="banner-text">
            <i data-lucide="alert-triangle" style="width:13px; height:13px; color:var(--gold-light);"></i>
            <span class="banner-msg">Edge Alert</span>
          </div>
          <span class="banner-proof-tag">4 PROOFS CAPTURED</span>
        </div>
      </div>

      <div class="tile-footer">
        <div class="tile-coords">
          <i data-lucide="map-pin" style="width:12px; height:12px; color:var(--gold-light)"></i>
          <span>${bus.lat.toFixed(4)}°N, ${bus.lng.toFixed(4)}°E</span>
        </div>
        <div class="tile-speed">${isOnline ? `${Number(bus.speed || 0).toFixed(1)} KM/H` : '0.0 KM/H'}</div>
      </div>
    `;

    tile.addEventListener('click', () => {
      openLiveStreamModal(bus);
    });

    setTimeout(() => {
      if (isOnline && !bus.isLocalDemo) {
        const imgEl = tile.querySelector(`#live-img-${cleanId}`);
        if (imgEl) startLiveFramePoller(bus.id, imgEl, 120, 'tile');
      } else {
        const canvas = tile.querySelector(`#canvas-${cleanId}`);
        if (canvas) {
          tileCanvases[bus.id] = canvas;
          MediaGenerator.renderLiveCameraTile(canvas, bus);
        }
      }
    }, 15);

    return tile;
  }

  function renderInitialTicker(events) {
    tickerStreamEl.innerHTML = '';
    const countBadge = containerEl.querySelector('#ticker-count');
    if (countBadge) countBadge.textContent = `${events.length} DETECTIONS`;

    if (events.length === 0) {
      tickerStreamEl.innerHTML = `
        <div style="padding:24px 12px; text-align:center; color:var(--text-secondary); font-size:12px;">
          <i data-lucide="radar" style="width:24px; height:24px; color:var(--gold-light); margin-bottom:8px; opacity:0.7;"></i>
          <div style="font-weight:600; color:var(--text-primary); margin-bottom:4px;">No Live Detections Yet</div>
          <div>Start streaming from the NagarDristhi mobile app to see real-time YOLO pothole detections here.</div>
        </div>
      `;
      if (window.lucide) lucide.createIcons();
      return;
    }

    events.forEach(evt => {
      const item = createTickerItem(evt);
      tickerStreamEl.appendChild(item);
    });

    if (window.lucide) lucide.createIcons();
  }

  function createTickerItem(evt, isNew = false) {
    const item = document.createElement('div');
    item.className = `ticker-item ${isNew ? 'new-arrival' : ''}`;
    item.id = `ticker-${evt.id}`;

    const dateStr = new Date(evt.timestamp).toLocaleTimeString([], { hour: '2-digit', minute: '2-digit', second: '2-digit' });
    const confPct = Math.round((evt.confidence || 0.88) * 100);
    const catLabel = (MediaGenerator.categoryLabels[evt.type] || evt.type).toUpperCase();

    item.innerHTML = `
      <div class="ticker-item-top">
        <span class="ticker-bus-tag">${evt.busId}</span>
        <span class="ticker-timestamp">${dateStr}</span>
      </div>
      <div class="ticker-item-mid">
        <span class="badge badge-cat-${evt.type}">${catLabel}</span>
        <span class="ticker-conf-pill" style="font-family:var(--font-mono); font-size:10px; color:var(--gold-light); background:var(--gold-subtle); padding:1px 5px; border-radius:2px;">
          ${confPct}%
        </span>
      </div>
      <div class="ticker-item-coords">
        <i data-lucide="crosshair" style="width:11px; height:11px; color:var(--gold-light);"></i>
        <span>${evt.gpsLat ? evt.gpsLat.toFixed(4) : '34.0837'}°N, ${evt.gpsLng ? evt.gpsLng.toFixed(4) : '74.7973'}°E</span>
      </div>
    `;

    item.addEventListener('click', () => {
      if (window.ProofView) window.ProofView.inspectEvent(evt.id);
    });

    return item;
  }

  function onNewEventArrived(data) {
    const { event, bus } = data;
    const tileId = bus.id.replace(/\s+/g, '');

    const tile = containerEl.querySelector(`#tile-${tileId}`);
    if (tile) {
      tile.classList.remove('detection-flash');
      void tile.offsetWidth;
      tile.classList.add('detection-flash');

      const canvas = tileCanvases[bus.id];
      if (canvas) {
        MediaGenerator.renderLiveCameraTile(canvas, bus, event);
        setTimeout(() => {
          MediaGenerator.renderLiveCameraTile(canvas, bus, null);
        }, 4500);
      }

      const banner = containerEl.querySelector(`#banner-${tileId}`);
      if (banner) {
        banner.className = 'tile-detection-banner active';
        const msgSpan = banner.querySelector('.banner-msg');
        if (msgSpan) {
          const label = MediaGenerator.categoryLabels[event.type] || event.type;
          msgSpan.textContent = `${label} · ${Math.round(event.confidence * 100)}% conf`;
        }
        if (window.lucide) lucide.createIcons();

        if (activeBanners[bus.id]) clearTimeout(activeBanners[bus.id]);
        activeBanners[bus.id] = setTimeout(() => {
          banner.classList.remove('active');
        }, 4200);
      }
    }

    if (tickerStreamEl) {
      const tickerItem = createTickerItem(event, true);
      tickerStreamEl.insertBefore(tickerItem, tickerStreamEl.firstChild);
      if (tickerStreamEl.children.length > 30) {
        tickerStreamEl.removeChild(tickerStreamEl.lastChild);
      }
      if (window.lucide) lucide.createIcons();
    }
  }

  // ── MODAL: Wide Real-Time AI Live Stream Inspector ─────────────────────────
  function openLiveStreamModal(bus) {
    if (activeModalCleanup) {
      activeModalCleanup();
      activeModalCleanup = null;
    }

    const isOnline = bus.status === 'online';
    const bodyHtml = `
      <div style="display:grid; grid-template-columns: minmax(0, 2.2fr) minmax(260px, 1fr); gap:18px; align-items:start;">
        <!-- Left: Wide Annotated Live Video Feed -->
        <div style="background:#070B14; border:1px solid #334155; border-radius:10px; overflow:hidden; position:relative;">
          <div style="display:flex; justify-content:space-between; align-items:center; padding:10px 14px; background:#0F172A; border-bottom:1px solid #1E293B;">
            <div style="display:flex; align-items:center; gap:8px; color:#F8FAFC; font-weight:700; font-size:13px;">
              <span id="modal-live-dot" class="pulse-dot ${isOnline ? '' : 'pulse-disconnected'}"></span>
              <span>${bus.id} · ${bus.plateOrLabel}</span>
            </div>
            <div style="display:flex; align-items:center; gap:10px; font-family:var(--font-mono); font-size:11px;">
              <span id="modal-fps-badge" style="background:#1E293B; color:#D4AF37; padding:3px 8px; border-radius:4px; border:1px solid #334155;">
                ${isOnline ? 'LIVE AI · -- FPS' : 'STANDBY'}
              </span>
              <span id="modal-frames-badge" style="color:#94A3B8;">FRAMES: 0</span>
            </div>
          </div>

          <div style="position:relative; width:100%; aspect-ratio:16/9; background:#050811; display:flex; align-items:center; justify-content:center;">
            <img id="modal-live-stream-img"
                 src="${DataLayer.BACKEND_URL}/api/stream/latest_frame/${encodeURIComponent(bus.id)}?t=${Date.now()}"
                 style="width:100%; height:100%; object-fit:contain; display:block;"
                 alt="Live AI Stream" />
            <div id="modal-detection-pill" style="display:none; position:absolute; top:14px; right:14px; background:rgba(220,38,38,0.92); color:#FFF; font-family:var(--font-mono); font-size:11px; font-weight:700; padding:6px 12px; border-radius:6px; border:1px solid #FCA5A5; box-shadow:0 4px 12px rgba(0,0,0,0.4);">
              POTHOLE DETECTED
            </div>
          </div>

          <div style="display:flex; justify-content:space-between; align-items:center; padding:10px 14px; background:#0F172A; border-top:1px solid #1E293B; font-family:var(--font-mono); font-size:11.5px; color:#CBD5E1;">
            <span id="modal-gps-readout">GPS: ${bus.lat.toFixed(5)}°N, ${bus.lng.toFixed(5)}°E</span>
            <span id="modal-speed-readout" style="color:#D4AF37; font-weight:700;">${Number(bus.speed || 0).toFixed(1)} KM/H</span>
          </div>
        </div>

        <!-- Right: Real-Time YOLO Detection & Proof Telemetry -->
        <div style="display:flex; flex-direction:column; gap:12px;">
          <div style="background:#0F172A; border:1px solid #334155; border-radius:8px; padding:12px;">
            <div style="font-size:11px; font-weight:700; color:#D4AF37; letter-spacing:0.6px; margin-bottom:8px;">
              YOLOv11 REAL-TIME INFERENCE
            </div>
            <div id="modal-ai-status-text" style="font-size:12px; color:#E2E8F0; line-height:1.5;">
              ${isOnline ? 'Receiving live frames & running pothole detection...' : 'Bus node is on standby. Start streaming from the mobile app to view live AI inference.'}
            </div>
          </div>

          <div style="background:#0F172A; border:1px solid #334155; border-radius:8px; padding:12px;">
            <div style="display:flex; justify-content:space-between; align-items:center; margin-bottom:8px;">
              <span style="font-size:11px; font-weight:700; color:#94A3B8;">CURRENT FRAME DETECTIONS</span>
              <span id="modal-det-count" style="font-family:var(--font-mono); font-size:11px; color:#D4AF37;">0</span>
            </div>
            <div id="modal-det-list" style="display:flex; flex-direction:column; gap:6px; max-height:170px; overflow-y:auto;">
              <div style="font-size:11.5px; color:#64748B;">No potholes in current frame.</div>
            </div>
          </div>

          <div style="background:#0F172A; border:1px solid #334155; border-radius:8px; padding:12px;">
            <div style="font-size:11px; font-weight:700; color:#94A3B8; margin-bottom:6px;">
              AUTO PROOF COLLECTION (RISK >= 0.50)
            </div>
            <div id="modal-proof-status" style="font-family:var(--font-mono); font-size:11.5px; color:#10B981;">
              Buffer: 0 / 4 frames · Proofs Saved: 0
            </div>
            <div id="modal-complaint-link" style="font-size:11px; color:#CBD5E1; margin-top:4px;">
              Awaiting pothole detections...
            </div>
          </div>
        </div>
      </div>
    `;

    if (window.App && window.App.showModal) {
      window.App.showModal(`Live AI Monitor · ${bus.id} (${bus.route.split('·')[0].trim()})`, bodyHtml, () => {
        const modalWin = document.getElementById('global-modal-window');
        if (modalWin) {
          modalWin.style.maxWidth = '1080px';
          modalWin.style.width = '92vw';
        }
      });
    }

    const modalImg = document.getElementById('modal-live-stream-img');
    const stopImgPoller = modalImg ? startLiveFramePoller(bus.id, modalImg, 70, 'modal') : () => {};

    let telemetryStopped = false;
    const pollTelemetry = async () => {
      if (telemetryStopped) return;
      const data = await DataLayer.getStreamTelemetry(bus.id);
      if (telemetryStopped || !document.getElementById('modal-live-stream-img')) return;

      if (data) {
        const tel = data.telemetry || {};
        const stream = data.stream;
        const active = !!data.active;

        const dot = document.getElementById('modal-live-dot');
        const fpsBadge = document.getElementById('modal-fps-badge');
        const framesBadge = document.getElementById('modal-frames-badge');
        const gpsEl = document.getElementById('modal-gps-readout');
        const speedEl = document.getElementById('modal-speed-readout');
        const aiText = document.getElementById('modal-ai-status-text');
        const detCount = document.getElementById('modal-det-count');
        const detList = document.getElementById('modal-det-list');
        const detPill = document.getElementById('modal-detection-pill');
        const proofEl = document.getElementById('modal-proof-status');
        const compEl = document.getElementById('modal-complaint-link');

        if (dot) dot.className = `pulse-dot ${active ? '' : 'pulse-disconnected'}`;
        if (fpsBadge) fpsBadge.textContent = active ? `LIVE AI · ${(tel.fps || 0).toFixed(1)} FPS` : 'STANDBY';
        if (framesBadge) framesBadge.textContent = `FRAMES: ${tel.frames_received || 0}`;
        if (stream && gpsEl) gpsEl.textContent = `GPS: ${Number(stream.lat || bus.lat).toFixed(5)}°N, ${Number(stream.lng || bus.lng).toFixed(5)}°E`;
        if (stream && speedEl) speedEl.textContent = `${Number(stream.speed || 0).toFixed(1)} KM/H`;

        const dets = tel.detections || [];
        if (detCount) detCount.textContent = `${dets.length}`;

        if (detPill) {
          if (dets.length > 0) {
            detPill.style.display = 'block';
            detPill.textContent = `⚠ ${dets.length} POTHOLE${dets.length > 1 ? 'S' : ''} · MAX ${Math.round((tel.max_conf || 0) * 100)}%`;
          } else {
            detPill.style.display = 'none';
          }
        }

        if (aiText) {
          aiText.textContent = active
            ? (dets.length > 0
                ? `Active hazard detected! Capturing geotagged proof frames...`
                : `Model scanning live road feed (${tel.frames_received || 0} frames analyzed).`)
            : 'Stream stopped / standby. Start live stream from mobile app.';
        }

        if (detList) {
          if (dets.length === 0) {
            detList.innerHTML = `<div style="font-size:11.5px; color:#64748B;">No potholes detected in current frame.</div>`;
          } else {
            detList.innerHTML = dets.map((d, i) => {
              const pct = Math.round((d.confidence || 0) * 100);
              const color = pct >= 50 ? '#EF4444' : '#F59E0B';
              return `
                <div style="background:#1E293B; padding:6px 8px; border-radius:4px; border-left:3px solid ${color};">
                  <div style="display:flex; justify-content:space-between; font-size:11px; color:#F8FAFC; font-weight:600;">
                    <span>#${i + 1} ${d.class || 'Pothole'}</span>
                    <span style="font-family:var(--font-mono); color:${color};">${pct}%</span>
                  </div>
                </div>
              `;
            }).join('');
          }
        }

        if (proofEl) {
          proofEl.textContent = `Buffer: ${tel.buffer_count || 0} / 4 frames · Proofs Saved: ${tel.proofs_collected || 0}`;
        }
        if (compEl) {
          compEl.textContent = tel.last_complaint_id
            ? `Latest Filed Complaint: ${tel.last_complaint_id} (Supervision Queue)`
            : 'Auto-files complaint once 4 pothole frames (>=0.50) are captured.';
        }
      }
    };

    pollTelemetry();
    const telInterval = setInterval(pollTelemetry, 400);

    const cleanup = () => {
      telemetryStopped = true;
      clearInterval(telInterval);
      stopImgPoller();
      window.removeEventListener('nagardristhi:modalClosed', cleanup);
    };
    activeModalCleanup = cleanup;
    window.addEventListener('nagardristhi:modalClosed', cleanup);
  }

  // ── MODAL: MediaMTX Stream Gateway Details ──────────────────────────────────
  function openMediaMtxModal() {
    const bodyHtml = `
      <div style="display:flex; flex-direction:column; gap:16px;">
        <div style="background:#0F172A; padding:16px; border-radius:8px; border:1px solid #D4AF37;">
          <h4 style="color:#D4AF37; margin:0 0 8px; font-size:14px; display:flex; align-items:center; gap:8px;">
            <i data-lucide="radio"></i> MEDIAMTX LIVE RTSP / WEBRTC GATEWAY
          </h4>
          <p style="color:#94A3B8; font-size:12px; margin:0; line-height:1.5;">
            Powered by <strong>MediaMTX</strong> (bluenviron/mediamtx). MediaMTX bridges high-throughput transit dashcam streams (RTSP) into browser-native WebRTC (WHEP) and HLS streams with sub-second latency.
          </p>
        </div>

        <div style="display:flex; flex-direction:column; gap:10px; font-family:var(--font-mono); font-size:12px;">
          <div style="background:#F8FAFC; border:1px solid #CBD5E1; padding:12px; border-radius:6px;">
            <strong style="color:#0F172A;">RTSP Mobile Ingestion Port:</strong><br/>
            <code style="color:#2563EB;">rtsp://localhost:8554/live/bus1</code>
          </div>
          <div style="background:#F8FAFC; border:1px solid #CBD5E1; padding:12px; border-radius:6px;">
            <strong style="color:#0F172A;">Browser WebRTC (WHEP) Playback:</strong><br/>
            <code style="color:#16A34A;">http://localhost:8889/live/bus1</code>
          </div>
          <div style="background:#F8FAFC; border:1px solid #CBD5E1; padding:12px; border-radius:6px;">
            <strong style="color:#0F172A;">Browser HLS Stream (Failover):</strong><br/>
            <code style="color:#D97706;">http://localhost:8888/live/bus1/index.m3u8</code>
          </div>
        </div>

        <div style="background:#FEF9C3; border:1px solid #FDE047; padding:12px; border-radius:6px; font-size:11.5px; color:#854D0E;">
          <strong>How to Stream:</strong> You can broadcast directly from the NagarDristhi Flutter mobile app, OBS Studio, or any RTSP camera app. The stream will immediately appear in the corresponding bus tile with real-time GPS telemetry and active pothole inference.
        </div>
      </div>
    `;

    if (window.App && window.App.showModal) {
      window.App.showModal('MediaMTX Streaming Architecture', bodyHtml);
    }
  }

  // ── MODAL: Upload Geotagged Video from Phone / Dashcam ──────────────────────
  function openGeotagUploadModal() {
    const bodyHtml = `
      <div style="display:flex; flex-direction:column; gap:16px;">
        <p style="font-size:12.5px; color:var(--text-secondary); margin:0;">
          Select a video recorded from your mobile phone or vehicle dashcam. The video will be sent to the NagarDristhi Edge-AI model along with the mobile location geotag and timestamp.
        </p>

        <div style="display:flex; flex-direction:column; gap:6px;">
          <label style="font-size:11px; font-weight:700; color:var(--text-primary); text-transform:uppercase;">
            1. Select Video File (.mp4, .mov, .avi)
          </label>
          <input type="file" id="modal-video-file" accept="video/*" class="input-control" />
        </div>

        <div style="display:grid; grid-template-columns: 1fr 1fr; gap:12px;">
          <div style="display:flex; flex-direction:column; gap:6px;">
            <label style="font-size:11px; font-weight:700; color:var(--text-primary); text-transform:uppercase;">
              2. Transit Bus Node
            </label>
            <select id="modal-video-bus" class="select-control">
              <option value="Bus 1">Bus 1 (Srinagar City Express)</option>
              <option value="Bus 2">Bus 2 (Smart Corridor 2)</option>
              <option value="Bus 3">Bus 3 (NH-44 Bypass)</option>
              <option value="Bus 4">Bus 4 (Heritage Route)</option>
              <option value="Bus 5">Bus 5 (Inter-District Link)</option>
            </select>
          </div>

          <div style="display:flex; flex-direction:column; gap:6px;">
            <label style="font-size:11px; font-weight:700; color:var(--text-primary); text-transform:uppercase;">
              Vehicle Speed (km/h)
            </label>
            <input type="number" id="modal-video-speed" class="input-control" value="38" />
          </div>
        </div>

        <!-- GPS Geotag Section -->
        <div style="background:#F8FAFC; border:1px solid #CBD5E1; padding:14px; border-radius:8px; display:flex; flex-direction:column; gap:10px;">
          <div style="display:flex; justify-content:space-between; align-items:center;">
            <span style="font-size:11px; font-weight:700; color:#0F172A; text-transform:uppercase;">
              3. Mobile GPS Geotagging
            </span>
            <button id="modal-detect-gps-btn" type="button" class="btn btn-secondary btn-xs" style="padding:3px 8px;">
              <i data-lucide="crosshair"></i> Detect My Current GPS
            </button>
          </div>

          <div style="display:grid; grid-template-columns: 1fr 1fr; gap:10px;">
            <div>
              <label style="font-size:10px; color:#64748B;">Latitude (°N)</label>
              <input type="number" step="0.0001" id="modal-video-lat" class="input-control" value="34.0837" />
            </div>
            <div>
              <label style="font-size:10px; color:#64748B;">Longitude (°E)</label>
              <input type="number" step="0.0001" id="modal-video-lng" class="input-control" value="74.7973" />
            </div>
          </div>
          <div id="gps-status-msg" style="font-size:10.5px; color:#64748B; font-family:var(--font-mono);">
            Default Sector: Srinagar Lal Chowk Corridor (J&K)
          </div>
        </div>

        <div style="display:flex; justify-content:flex-end; gap:10px; margin-top:8px;">
          <button id="modal-cancel-btn" class="btn btn-secondary btn-sm">Cancel</button>
          <button id="modal-upload-submit-btn" class="btn btn-primary btn-sm">
            <i data-lucide="zap"></i> Run AI Model & Capture 4 Proofs
          </button>
        </div>
      </div>
    `;

    if (window.App && window.App.showModal) {
      window.App.showModal('Upload Geotagged Video from Phone / Dashcam', bodyHtml);
    }

    // Modal DOM handlers
    const modalWindow = document.getElementById('global-modal-window');
    if (!modalWindow) return;

    // Detect GPS button
    const detectBtn = modalWindow.querySelector('#modal-detect-gps-btn');
    const latInput = modalWindow.querySelector('#modal-video-lat');
    const lngInput = modalWindow.querySelector('#modal-video-lng');
    const statusMsg = modalWindow.querySelector('#gps-status-msg');

    if (detectBtn && navigator.geolocation) {
      detectBtn.addEventListener('click', () => {
        statusMsg.textContent = 'Acquiring mobile GPS fix…';
        navigator.geolocation.getCurrentPosition(
          (pos) => {
            latInput.value = pos.coords.latitude.toFixed(5);
            lngInput.value = pos.coords.longitude.toFixed(5);
            statusMsg.textContent = `📍 Geolocation fixed: ${pos.coords.latitude.toFixed(4)}°N, ${pos.coords.longitude.toFixed(4)}°E (Accurate to ${Math.round(pos.coords.accuracy)}m)`;
            statusMsg.style.color = '#16A34A';
          },
          (err) => {
            statusMsg.textContent = `GPS detection fallback to J&K Corridor: ${err.message}`;
            statusMsg.style.color = '#DC2626';
          },
          { timeout: 7000 }
        );
      });
    }

    modalWindow.querySelector('#modal-cancel-btn').addEventListener('click', () => {
      if (window.App && window.App.closeModal) window.App.closeModal();
    });

    const submitBtn = modalWindow.querySelector('#modal-upload-submit-btn');
    submitBtn.addEventListener('click', async () => {
      const fileInput = modalWindow.querySelector('#modal-video-file');
      if (!fileInput.files || fileInput.files.length === 0) {
        alert('Please choose a video file first.');
        return;
      }

      const file = fileInput.files[0];
      const busId = modalWindow.querySelector('#modal-video-bus').value;
      const speed = parseFloat(modalWindow.querySelector('#modal-video-speed').value) || 36.0;
      const lat = parseFloat(latInput.value) || 34.0837;
      const lng = parseFloat(lngInput.value) || 74.7973;

      submitBtn.disabled = true;
      submitBtn.innerHTML = `<i data-lucide="loader-2" class="animate-spin"></i> Processing Video…`;
      if (window.lucide) lucide.createIcons();

      if (window.App) window.App.closeModal();

      if (window.App) window.App.showToast({
        title: `Uploading & Analyzing Video · ${busId}`,
        desc: `Sampling dashcam frames and running YOLO pothole detection…`,
        severity: 'live'
      });

      try {
        const res = await DataLayer.uploadGeotaggedVideo(file, {
          busId,
          lat,
          lng,
          speed,
          timestamp: new Date().toISOString()
        });

        if (window.App) window.App.showToast({
          title: `✅ 4 PROOF IMAGES CAPTURED · ${res.complaint.id}`,
          desc: `${res.complaint.pothole_count} Potholes Verified (Max Risk: ${res.complaint.risk_score.toFixed(2)}). Complaint queued in Supervision.`,
          severity: 'high'
        });

        await loadFleetData();
      } catch (err) {
        console.error('Video upload error:', err);
        if (window.App) window.App.showToast({
          title: 'Video Processing Failed',
          desc: err.message,
          severity: 'high'
        });
      }
    });

    if (window.lucide) lucide.createIcons();
  }

  return {
    init,
    refresh: loadFleetData
  };
})();
