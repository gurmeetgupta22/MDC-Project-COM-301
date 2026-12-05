/**
 * NagarDristhi: DATA LAYER & MOCK/SIMULATION SERVICE
 * =========================================================================
 * Single source of truth for the entire frontend application.
 * Buses: Bus 1, Bus 2, Bus 3, Bus 4, Bus 5
 * Geography: Jammu & Kashmir, India (Srinagar & Jammu transit corridors)
 * Categories: Pothole, Waterlogging, Traffic Jams, Accidents, Pedestrian Vulnerability
 * Backend Connection State: Controls "Backend Model Not Connected" status.
 * =========================================================================
 */

const DataLayer = window.DataLayer = (() => {
  // Connection state: false by default per requirement
  let backendModelConnected = false;

  // Event listeners registry
  const listeners = {
    newEvent: [],
    complaintUpdated: [],
    simulationToggled: [],
    backendConnectionChanged: [],
    busStatusChanged: []
  };

  function subscribe(eventName, callback) {
    if (listeners[eventName]) {
      listeners[eventName].push(callback);
    }
    return () => {
      if (listeners[eventName]) {
        listeners[eventName] = listeners[eventName].filter(cb => cb !== callback);
      }
    };
  }

  function emit(eventName, data) {
    if (listeners[eventName]) {
      listeners[eventName].forEach(cb => {
        try {
          cb(data);
        } catch (err) {
          console.error(`Error in ${eventName} subscriber:`, err);
        }
      });
    }
  }

  // --- 1. BUS FLEET SEED DATA (Jammu & Kashmir Transit Network) ---
  // Default to 'standby' as no live bus RTSP streams are active initially
  const buses = [
    {
      id: "Bus 1",
      plateOrLabel: "JK-01-AB-1021",
      route: "Srinagar City Express · Lal Chowk ⇄ Dal Gate ⇄ Boulevard",
      status: "standby",
      lat: 34.0837,
      lng: 74.7973,
      speed: 0,
      heading: 110,
      fps: 0.0,
      cameraStatus: "STANDBY · MediaMTX Ready",
      lastPing: new Date(Date.now() - 1000 * 3).toISOString()
    },
    {
      id: "Bus 2",
      plateOrLabel: "JK-01-CD-2044",
      route: "Smart Corridor 2 · Batamaloo ⇄ Jehangir Chowk ⇄ Dalgate",
      status: "standby",
      lat: 34.0780,
      lng: 74.7890,
      speed: 0,
      heading: 45,
      fps: 0.0,
      cameraStatus: "STANDBY · MediaMTX Ready",
      lastPing: new Date(Date.now() - 1000 * 5).toISOString()
    },
    {
      id: "Bus 3",
      plateOrLabel: "JK-01-EF-3088",
      route: "NH-44 Bypass · Pantha Chowk ⇄ Nowgam ⇄ Airport Road",
      status: "standby",
      lat: 34.0320,
      lng: 74.8620,
      speed: 0,
      heading: 260,
      fps: 0.0,
      cameraStatus: "STANDBY · MediaMTX Ready",
      lastPing: new Date(Date.now() - 1000 * 2).toISOString()
    },
    {
      id: "Bus 4",
      plateOrLabel: "JK-01-GH-4099",
      route: "Heritage Route · Hazratbal ⇄ Nigeen ⇄ Rainawari",
      status: "standby",
      lat: 34.1280,
      lng: 74.8420,
      speed: 0,
      heading: 190,
      fps: 0.0,
      cameraStatus: "STANDBY · MediaMTX Ready",
      lastPing: new Date(Date.now() - 1000 * 4).toISOString()
    },
    {
      id: "Bus 5",
      plateOrLabel: "JK-02-JK-5012",
      route: "Inter-District Link · Jammu Tawi ⇄ Bikram Chowk ⇄ Gandhinagar",
      status: "standby",
      lat: 32.7150,
      lng: 74.8650,
      speed: 0,
      heading: 15,
      fps: 0.0,
      cameraStatus: "STANDBY · MediaMTX Ready",
      lastPing: new Date(Date.now() - 1000 * 6).toISOString()
    }
  ];

  // Standard 5 Categories definition
  const CATEGORIES = [
    { id: 'pothole', label: 'Pothole' },
    { id: 'waterlogging', label: 'Waterlogging' },
    { id: 'traffic_jams', label: 'Traffic Jams' },
    { id: 'accidents', label: 'Accidents' },
    { id: 'pedestrian_vulnerability', label: 'Pedestrian Vulnerability' }
  ];

  // --- 2. DETECTION EVENTS (Populated strictly from real backend detections & proofs) ---
  const events = [];

  // --- 3. COMPLAINTS (Populated strictly from real backend complaints) ---
  const complaints = [];

  const delay = (ms = 60) => new Promise(res => setTimeout(res, ms));

  // --- 4. BACKEND CONNECTION STATE & APIS ---

  const BACKEND_URL = (() => {
    const params = new URLSearchParams(window.location.search);
    if (params.get("backend")) return params.get("backend").replace(/\/+$/, "");
    if (window.location.protocol.startsWith("http") && (window.location.port === "8000" || window.location.hostname.includes("trycloudflare.com") || window.location.hostname.includes("lhr.life") || window.location.hostname.includes("ngrok"))) {
      return window.location.origin;
    }
    return "http://localhost:8000";
  })(); // FastAPI server address (auto-detects public tunnel or localhost)

  function isBackendConnected() {
    return backendModelConnected;
  }

  function setBackendConnected(status) {
    const prev = backendModelConnected;
    backendModelConnected = !!status;
    if (prev !== backendModelConnected) {
      emit("backendConnectionChanged", { connected: backendModelConnected });
    }
    return backendModelConnected;
  }

  /**
   * Ping the FastAPI /health endpoint to verify backend is reachable.
   * Updates connection state automatically.
   */
  async function checkBackendConnection() {
    try {
      const res = await fetch(`${BACKEND_URL}/health`, { signal: AbortSignal.timeout(2500) });
      if (res.ok) {
        const data = await res.json();
        setBackendConnected(true);
        await syncActiveStreams();
        return true;
      }
    } catch (err) {
      // Offline / server not running
    }
    setBackendConnected(false);
    return false;
  }

  /**
   * Sync active mobile/MediaMTX streams and backend complaints/proofs with local state.
   */
  async function syncActiveStreams() {
    try {
      const res = await fetch(`${BACKEND_URL}/api/streams`);
      if (res.ok) {
        const data = await res.json();
        const activeList = data.streams || [];
        const activeMap = {};
        activeList.forEach(s => { activeMap[s.bus_id] = s; });

        let changed = false;
        buses.forEach(b => {
          if (activeMap[b.id]) {
            const stream = activeMap[b.id];
            const mediaPath = b.id.toLowerCase().replace(/[^a-z0-9_-]/g, '');
            const newUrl = stream.stream_url || `/api/mediamtx/live/${mediaPath}/whep`;
            if (b.status !== "online" || b.streamUrl !== newUrl) {
              b.status = "online";
              b.cameraStatus = stream.has_live_frames ? "LIVE MOBILE CAMERA" : "STREAMING (MediaMTX)";
              b.fps = 0.0;
              b.streamUrl = newUrl;
              changed = true;
            }
            if (stream.lat !== undefined) b.lat = stream.lat;
            if (stream.lng !== undefined) b.lng = stream.lng;
            if (stream.speed !== undefined) b.speed = stream.speed;
          } else {
            if (b.status !== "standby" && !b.isLocalVideoStreaming) {
              b.status = "standby";
              b.cameraStatus = "STANDBY · MediaMTX Ready";
              b.fps = 0.0;
              b.speed = 0;
              b.streamUrl = null;
              changed = true;
            }
          }
        });
        if (changed) {
          emit("busStatusChanged", { buses });
        }
      }

      // Sync new complaints & proofs created by live mobile stream or uploads
      const [cRes, pRes] = await Promise.all([
        fetch(`${BACKEND_URL}/api/complaints`).catch(() => null),
        fetch(`${BACKEND_URL}/api/proofs`).catch(() => null)
      ]);

      let syncedNew = false;
      if (pRes && pRes.ok) {
        const pData = await pRes.json();
        const existingEvtIds = new Set(events.map(e => e.id));
        (pData.proofs || []).forEach(p => {
          if (!existingEvtIds.has(p.id)) {
            events.unshift({
              ...p,
              mediaUrl: p.mediaUrl && p.mediaUrl.startsWith("/") ? `${BACKEND_URL}${p.mediaUrl}` : p.mediaUrl,
              isProofCollection: true
            });
            syncedNew = true;
          }
        });
      }

      if (cRes && cRes.ok) {
        const cData = await cRes.json();
        const existingCmpIds = new Set(complaints.map(c => c.id));
        (cData.complaints || []).forEach(c => {
          if (!existingCmpIds.has(c.id)) {
            const newC = { ...c, pdfUrl: `${BACKEND_URL}${c.pdf_url}` };
            complaints.unshift(newC);
            const bus = buses.find(b => b.id === c.busId) || buses[0];
            const linkedEvt = events.find(e => (c.linkedEvents || []).includes(e.id));
            if (linkedEvt) emit("newEvent", { bus, event: linkedEvt, complaint: newC });
            emit("complaintUpdated", { action: "created", complaint: newC });
            syncedNew = true;
          }
        });
      }
      if (syncedNew) {
        emit("complaintUpdated", { action: "synced" });
      }
    } catch (e) {
      // ignore
    }
  }

  // Automatic background keepalive / handshake check:
  // Immediately checks on load, then keeps status synced every 3.5s
  setTimeout(checkBackendConnection, 200);
  setInterval(checkBackendConnection, 3500);

  /**
   * Toggle backend: if already connected → disconnect.
   * If disconnected → try to connect via real /health ping.
   */
  async function toggleBackendConnection() {
    if (backendModelConnected) {
      setBackendConnected(false);
      return false;
    }
    return await checkBackendConnection();
  }

  /**
   * Upload video streamed/recorded from phone or dashcam with Geotag.
   * Runs YOLO inference, collects 4 proof images, files complaint with risk > 0.50.
   */
  async function uploadGeotaggedVideo(videoFile, metadata = {}) {
    const busId = metadata.busId || "Bus 1";
    const lat = metadata.lat !== undefined ? metadata.lat : 34.0837;
    const lng = metadata.lng !== undefined ? metadata.lng : 74.7973;
    const speed = metadata.speed !== undefined ? metadata.speed : 36.0;
    const heading = metadata.heading !== undefined ? metadata.heading : 110.0;
    const timestamp = metadata.timestamp || new Date().toISOString();

    const form = new FormData();
    form.append("file", videoFile);
    form.append("bus_id", busId);
    form.append("lat", lat);
    form.append("lng", lng);
    form.append("speed", speed);
    form.append("heading", heading);
    form.append("timestamp", timestamp);

    const res = await fetch(`${BACKEND_URL}/api/upload_stream_video`, {
      method: "POST",
      body: form
    });
    if (!res.ok) {
      const err = await res.json().catch(() => ({}));
      throw new Error(err.detail || err.error || `Server responded with ${res.status}`);
    }
    const data = await res.json();

    // Mark bus as online with uploaded feed
    const bus = buses.find(b => b.id === busId) || buses[0];
    bus.status = "online";
    bus.isLocalVideoStreaming = true;
    bus.cameraStatus = "STREAMING (Mobile Video)";
    bus.fps = 30.0;
    bus.lat = lat;
    bus.lng = lng;
    bus.speed = speed;

    // Inject 4+ proofs into events array
    if (data.proofs && data.proofs.length > 0) {
      data.proofs.forEach(p => {
        const proofEvent = {
          id: p.id,
          busId: p.busId,
          timestamp: p.timestamp,
          gpsLat: p.gpsLat,
          gpsLng: p.gpsLng,
          type: "pothole",
          severity: "high",
          confidence: p.confidence,
          mediaType: "image",
          mediaUrl: `${BACKEND_URL}${p.mediaUrl}`,
          thumbnailBase64: p.thumbnailBase64,
          status: "pending_review",
          notes: p.notes,
          isProofCollection: true
        };
        events.unshift(proofEvent);
      });
    }

    // Inject complaint into complaints array
    if (data.complaint) {
      const newC = {
        ...data.complaint,
        pdfUrl: `${BACKEND_URL}${data.complaint.pdf_url}`
      };
      complaints.unshift(newC);
      emit("newEvent", { bus, complaint: newC });
      emit("complaintUpdated", { action: "created", complaint: newC });
    }

    emit("busStatusChanged", { buses });
    return data;
  }

  /**
   * Run direct image analysis with 4 proofs (e.g. 3 potholes ground-truth).
   */
  async function analyzeImageWithProofs(imageFile, metadata = {}) {
    const busId = metadata.busId || "Bus 1";
    const lat = metadata.lat !== undefined ? metadata.lat : 34.0837;
    const lng = metadata.lng !== undefined ? metadata.lng : 74.7973;
    const speed = metadata.speed !== undefined ? metadata.speed : 32.0;

    const form = new FormData();
    form.append("file", imageFile);
    form.append("bus_id", busId);
    form.append("lat", lat);
    form.append("lng", lng);
    form.append("speed", speed);

    const res = await fetch(`${BACKEND_URL}/api/analyze_image_with_proofs`, {
      method: "POST",
      body: form
    });
    if (!res.ok) {
      const err = await res.json().catch(() => ({}));
      throw new Error(err.detail || err.error || `Server responded with ${res.status}`);
    }
    const data = await res.json();

    const bus = buses.find(b => b.id === busId) || buses[0];
    bus.status = "online";
    bus.isLocalVideoStreaming = true;
    bus.cameraStatus = "STREAMING (Edge Vision)";
    bus.fps = 25.0;

    if (data.proofs) {
      data.proofs.forEach(p => {
        events.unshift({
          id: p.id,
          busId: p.busId,
          timestamp: p.timestamp,
          gpsLat: p.gpsLat,
          gpsLng: p.gpsLng,
          type: "pothole",
          severity: "high",
          confidence: p.confidence,
          mediaType: "image",
          mediaUrl: `${BACKEND_URL}${p.mediaUrl}`,
          thumbnailBase64: p.thumbnailBase64,
          status: "pending_review",
          notes: p.notes,
          isProofCollection: true
        });
      });
    }

    if (data.complaint) {
      const newC = {
        ...data.complaint,
        pdfUrl: `${BACKEND_URL}${data.complaint.pdf_url}`
      };
      complaints.unshift(newC);
      emit("newEvent", { bus, complaint: newC });
      emit("complaintUpdated", { action: "created", complaint: newC });
    }

    emit("busStatusChanged", { buses });
    return data;
  }

  async function getStreamConfig() {
    const res = await fetch(`${BACKEND_URL}/api/stream/config`);
    return await res.json();
  }

  async function getPublicSettings() {
    const res = await fetch(`${BACKEND_URL}/api/settings`);
    return await res.json();
  }

  async function updateSettings(settings) {
    const res = await fetch(`${BACKEND_URL}/api/settings`, {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify(settings)
    });
    return await res.json();
  }

  async function testSmtp(cfg) {
    const res = await fetch(`${BACKEND_URL}/api/smtp/test`, {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify(cfg)
    });
    return await res.json();
  }

  async function dispatchComplaintEmail(complaintId, recipientEmail = null, customNotes = null) {
    const res = await fetch(`${BACKEND_URL}/api/complaints/${complaintId}/dispatch_email`, {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({ recipient_email: recipientEmail, custom_notes: customNotes })
    });
    const data = await res.json();
    if (!res.ok) {
      throw new Error(data.detail || data.message || "Failed to dispatch email");
    }
    const local = complaints.find(c => c.id === complaintId);
    if (local) {
      local.status = "sent";
      local.reviewedBy = "SUPERVISOR-JK-01";
      local.reviewedAt = new Date().toISOString();
      emit("complaintUpdated", { action: "sent", complaint: local });
    }
    return data;
  }

  function getComplaintPdfUrl(complaintId) {
    return `${BACKEND_URL}/api/complaints/${complaintId}/pdf`;
  }

  /**
   * Run YOLO inference on an image file via the FastAPI /predict/ endpoint.
   * Injects the real detections as a new live event into the dashboard.
   */
  async function runInference(imageFile, busId = "Bus 1", lat = null, lng = null) {
    if (!backendModelConnected) {
      const ok = await checkBackendConnection();
      if (!ok) {
        throw new Error("Backend not reachable at http://localhost:8000. Ensure uvicorn app:app is running.");
      }
    }

    const form = new FormData();
    form.append("file", imageFile);
    form.append("bus_id", busId);

    const res = await fetch(`${BACKEND_URL}/predict/`, { method: "POST", body: form });
    if (!res.ok) throw new Error(`Inference failed: ${res.status} ${res.statusText}`);
    const data = await res.json();

    // Inject detected items as live dashboard events
    const bus = buses.find(b => b.id === busId) || buses[0];
    const eventLat = lat ?? (bus.lat + (Math.random() - 0.5) * 0.003);
    const eventLng = lng ?? (bus.lng + (Math.random() - 0.5) * 0.003);

    // Create one event per unique category found
    const categoriesSeen = new Set();
    data.detections.forEach(det => {
      if (categoriesSeen.has(det.category)) return;
      categoriesSeen.add(det.category);

      const newEvent = {
        id: `EVT-LIVE-${String(events.length + 1).padStart(4, "0")}`,
        busId: bus.id,
        timestamp: new Date().toISOString(),
        gpsLat: Number(eventLat.toFixed(4)),
        gpsLng: Number(eventLng.toFixed(4)),
        type: det.category,
        severity: det.severity,
        confidence: det.confidence,
        mediaType: "image",
        mediaUrl: data.annotated_image,  // real annotated image from YOLO
        status: "pending_review",
        notes: `LIVE INFERENCE: ${det.class_name} detected at ${Math.round(det.confidence * 100)}% confidence on ${bus.route.split('·')[0].trim()}.`,
        isLiveInference: true
      };

      events.unshift(newEvent);

      // Create linked complaint
      const newComplaint = {
        id: `CMP-LIVE-${String(complaints.length + 1).padStart(4, "0")}`,
        busId: bus.id,
        category: det.category,
        createdAt: new Date().toISOString(),
        department: det.category === "pothole" ? "Public Works Department (PWD J&K)" :
                    det.category === "waterlogging" ? "SMC Drainage & Flood Control" :
                    det.category === "traffic_jams" ? "J&K Traffic Police Operations" :
                    det.category === "accidents" ? "J&K Traffic Police Enforcement" :
                    "Srinagar Smart City Pedestrian Wing",
        summary: `LIVE YOLO DETECTION: ${det.class_name} identified with ${Math.round(det.confidence * 100)}% neural certainty. Location: ${eventLat.toFixed(4)}°N, ${eventLng.toFixed(4)}°E. Awaiting supervisor review.`,
        linkedEvents: [newEvent.id],
        status: "pending_review",
        reviewedBy: null,
        reviewedAt: null,
        priority: det.severity === "high" ? "CRITICAL" : det.severity === "medium" ? "HIGH" : "MEDIUM"
      };
      complaints.unshift(newComplaint);

      emit("newEvent", { event: newEvent, bus, complaint: newComplaint });
    });

    return data;
  }

  /**
   * Run YOLO video inference on dashcam / road footage via FastAPI /predict_video/.
   * @param {File|Blob} videoFile - uploaded video
   * @param {number} conf - confidence threshold (default 0.25)
   * @param {number} sampleFps - frames per second to sample (default 3)
   */
  async function runVideoInference(videoFile, conf = 0.25, sampleFps = 3) {
    const form = new FormData();
    form.append("file", videoFile);
    const res = await fetch(`${BACKEND_URL}/predict_video/?conf=${conf}&sample_fps=${sampleFps}`, {
      method: "POST",
      body: form
    });
    if (!res.ok) {
      const err = await res.json().catch(() => ({}));
      throw new Error(err.error || `Server responded with status ${res.status}`);
    }
    return await res.json();
  }

  // --- 5. PUBLIC ASYNC API CONTRACT ---

  async function getBuses() {
    await delay();
    return JSON.parse(JSON.stringify(buses));
  }

  async function getCategories() {
    return [...CATEGORIES];
  }

  async function getLiveFeed(busId) {
    await delay(30);
    const bus = buses.find(b => b.id === busId);
    if (!bus) throw new Error(`Bus ${busId} not found`);
    const recentEvents = events.filter(e => e.busId === busId);
    return {
      bus: JSON.parse(JSON.stringify(bus)),
      recentEvents: JSON.parse(JSON.stringify(recentEvents.slice(-5))),
      backendConnected: backendModelConnected
    };
  }

  async function getEvents(filters = {}) {
    await delay();
    let result = [...events];

    if (filters.busId && filters.busId !== "all") {
      result = result.filter(e => e.busId === filters.busId);
    }
    if (filters.category && filters.category !== "all") {
      result = result.filter(e => e.type === filters.category);
    }
    if (filters.severity && filters.severity !== "all") {
      result = result.filter(e => e.severity === filters.severity);
    }

    result.sort((a, b) => new Date(b.timestamp) - new Date(a.timestamp));
    return JSON.parse(JSON.stringify(result));
  }

  /**
   * Returns events grouped by Bus ID, then subdivided into the 5 Categories
   */
  async function getEventsByBusAndCategory(filters = {}) {
    const allEvents = await getEvents(filters);
    const grouped = {};

    buses.forEach(b => {
      grouped[b.id] = {
        bus: b,
        categories: {
          pothole: [],
          waterlogging: [],
          traffic_jams: [],
          accidents: [],
          pedestrian_vulnerability: []
        },
        totalCount: 0
      };
    });

    allEvents.forEach(evt => {
      if (!grouped[evt.busId]) {
        grouped[evt.busId] = {
          bus: { id: evt.busId, plateOrLabel: evt.busId, status: "unknown" },
          categories: {
            pothole: [],
            waterlogging: [],
            traffic_jams: [],
            accidents: [],
            pedestrian_vulnerability: []
          },
          totalCount: 0
        };
      }
      const catKey = evt.type;
      if (grouped[evt.busId].categories[catKey]) {
        grouped[evt.busId].categories[catKey].push(evt);
        grouped[evt.busId].totalCount++;
      }
    });

    return grouped;
  }

  async function getComplaints(filters = {}) {
    await delay();
    let result = [...complaints];

    if (filters.status && filters.status !== "all") {
      result = result.filter(c => c.status === filters.status);
    }
    if (filters.busId && filters.busId !== "all") {
      result = result.filter(c => c.busId === filters.busId);
    }
    if (filters.category && filters.category !== "all") {
      result = result.filter(c => c.category === filters.category);
    }

    result.sort((a, b) => new Date(b.createdAt) - new Date(a.createdAt));
    return JSON.parse(JSON.stringify(result));
  }

  /**
   * Returns complaints grouped by Bus ID, then subdivided into the 5 Categories
   */
  async function getComplaintsByBusAndCategory(filters = {}) {
    const allComplaints = await getComplaints(filters);
    const grouped = {};

    buses.forEach(b => {
      grouped[b.id] = {
        bus: b,
        categories: {
          pothole: [],
          waterlogging: [],
          traffic_jams: [],
          accidents: [],
          pedestrian_vulnerability: []
        },
        totalCount: 0
      };
    });

    allComplaints.forEach(c => {
      if (!grouped[c.busId]) {
        grouped[c.busId] = {
          bus: { id: c.busId, plateOrLabel: c.busId, status: "unknown" },
          categories: {
            pothole: [],
            waterlogging: [],
            traffic_jams: [],
            accidents: [],
            pedestrian_vulnerability: []
          },
          totalCount: 0
        };
      }
      const catKey = c.category;
      if (grouped[c.busId].categories[catKey]) {
        grouped[c.busId].categories[catKey].push(c);
        grouped[c.busId].totalCount++;
      }
    });

    return grouped;
  }

  async function getComplaintById(id) {
    await delay(20);
    const complaint = complaints.find(c => c.id === id);
    if (!complaint) return null;
    const linkedEventDetails = events.filter(e => complaint.linkedEvents.includes(e.id));
    return {
      complaint: JSON.parse(JSON.stringify(complaint)),
      events: JSON.parse(JSON.stringify(linkedEventDetails))
    };
  }

  async function approveComplaint(id, updatedSummary = null, department = null, supervisorId = "SUPERVISOR-JK-01") {
    await delay(100);
    const complaint = complaints.find(c => c.id === id);
    if (!complaint) throw new Error(`Complaint ${id} not found`);

    complaint.status = "sent"; // Dispatched / Allowed to send
    if (updatedSummary) complaint.summary = updatedSummary;
    if (department) complaint.department = department;
    complaint.reviewedBy = supervisorId;
    complaint.reviewedAt = new Date().toISOString();

    complaint.linkedEvents.forEach(evtId => {
      const evt = events.find(e => e.id === evtId);
      if (evt) evt.status = "sent";
    });

    const updated = JSON.parse(JSON.stringify(complaint));
    emit("complaintUpdated", { action: "sent", complaint: updated });
    return updated;
  }

  async function rejectComplaint(id, reason = "Threshold not reached") {
    await delay(80);
    const complaint = complaints.find(c => c.id === id);
    if (!complaint) throw new Error(`Complaint ${id} not found`);

    complaint.status = "rejected";
    complaint.rejectReason = reason;
    complaint.reviewedBy = "SUPERVISOR-JK-01";
    complaint.reviewedAt = new Date().toISOString();

    const updated = JSON.parse(JSON.stringify(complaint));
    emit("complaintUpdated", { action: "rejected", complaint: updated });
    return updated;
  }

  /**
   * GIS Heatmap clusters for Jammu & Kashmir
   */
  async function getHeatmapClusters(filters = {}) {
    await delay();
    let evts = [...events];
    if (filters.category && filters.category !== "all") {
      evts = evts.filter(e => e.type === filters.category);
    }
    if (filters.severity && filters.severity !== "all") {
      evts = evts.filter(e => e.severity === filters.severity);
    }

    const clusters = [];
    const threshold = 0.015;

    evts.forEach(evt => {
      let matched = clusters.find(cl => {
        const dLat = Math.abs(cl.lat - evt.gpsLat);
        const dLng = Math.abs(cl.lng - evt.gpsLng);
        return dLat < threshold && dLng < threshold;
      });

      if (!matched) {
        matched = {
          id: `cluster-${clusters.length + 1}`,
          name: getJKLocationName(evt.gpsLat, evt.gpsLng),
          lat: evt.gpsLat,
          lng: evt.gpsLng,
          events: [],
          buses: new Set(),
          maxSeverity: "low",
          categoriesCount: {}
        };
        clusters.push(matched);
      }

      matched.events.push(evt);
      matched.buses.add(evt.busId);
      matched.categoriesCount[evt.type] = (matched.categoriesCount[evt.type] || 0) + 1;

      if (evt.severity === "high") {
        matched.maxSeverity = "high";
      } else if (evt.severity === "medium" && matched.maxSeverity !== "high") {
        matched.maxSeverity = "medium";
      }
    });

    return clusters.map(c => ({
      ...c,
      busCount: c.buses.size,
      buses: Array.from(c.buses),
      eventCount: c.events.length,
      complaintCount: complaints.filter(comp => comp.linkedEvents.some(eid => c.events.some(ce => ce.id === eid))).length
    }));
  }

  function getJKLocationName(lat, lng) {
    if (lat < 33.5) return "Jammu Tawi & Bikram Chowk Sector";
    if (lat > 34.11) return "Hazratbal & Nigeen Lake Corridor";
    if (lat > 34.08) return "Dal Gate & Boulevard Road, Srinagar";
    if (lat > 34.06) return "Lal Chowk & Batamaloo Central, Srinagar";
    return "NH-44 Pantha Chowk & Bypass, Srinagar";
  }

  async function getLiveStats() {
    await delay(10);
    const onlineBuses = buses.filter(b => b.status === "online").length;
    const pendingComplaints = complaints.filter(c => c.status === "pending_review").length;
    const highSeverityEvents = events.filter(e => e.severity === "high").length;
    return {
      onlineBuses,
      totalBuses: buses.length,
      pendingComplaints,
      highSeverityEvents,
      totalEvents: events.length,
      backendConnected: backendModelConnected
    };
  }

  // --- 6. LIVE STREAM TELEMETRY HELPERS ---
  async function getStreamTelemetry(busId) {
    try {
      const res = await fetch(`${BACKEND_URL}/api/stream/telemetry/${encodeURIComponent(busId)}`);
      if (res.ok) return await res.json();
    } catch (_) {}
    return null;
  }

  function injectNewDetection() {
    // Disabled: dashboard uses real backend detections only
    return null;
  }

  return {
    isBackendConnected,
    setBackendConnected,
    toggleBackendConnection,
    checkBackendConnection,
    runInference,
    runVideoInference,
    uploadGeotaggedVideo,
    analyzeImageWithProofs,
    getStreamConfig,
    getStreamTelemetry,
    getPublicSettings,
    updateSettings,
    testSmtp,
    dispatchComplaintEmail,
    getComplaintPdfUrl,
    syncActiveStreams,
    BACKEND_URL,
    getBuses,
    getCategories,
    getLiveFeed,
    getEvents,
    getEventsByBusAndCategory,
    getComplaints,
    getComplaintsByBusAndCategory,
    getComplaintById,
    approveComplaint,
    rejectComplaint,
    getHeatmapClusters,
    getLiveStats,
    injectNewDetection,
    subscribe,
    on: subscribe
  };
})();
