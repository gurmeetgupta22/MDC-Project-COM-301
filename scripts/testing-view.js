/**
 * NAGARDRISTHI: MODEL TESTING VIEW CONTROLLER
 * Evaluates trained YOLOv11 model (best.pt) on images and car dashcam video footage.
 */

const TestingView = window.TestingView = (() => {
  let containerEl = null;
  let activeTab = 'image'; // 'image' | 'video'
  let currentConf = 0.25;
  let lastImageDetectionResult = null;

  async function init(viewContainer) {
    containerEl = viewContainer;
    renderLayout();
    setupEventListeners();
    loadSampleImagesList();
  }

  function renderLayout() {
    const isConnected = DataLayer.isBackendConnected();
    containerEl.innerHTML = `
      <div class="view-header">
        <div class="view-title-group">
          <h2>
            <i data-lucide="scan" style="color: var(--gold-light); width:18px; height:18px;"></i>
            Model Testing & Dashcam Studio
          </h2>
          <div class="view-desc">CUSTOM YOLOV11 POTHOLE MODEL EVALUATOR · REAL-TIME INFERENCE & CAR DASHCAM VIDEO TRIAGE</div>
        </div>
        <div class="header-actions">
          <div class="badge-model-status ${isConnected ? 'online' : 'offline'}" id="testing-model-status">
            <span class="pulse-dot ${isConnected ? '' : 'pulse-disconnected'}"></span>
            <span id="testing-model-status-text">${isConnected ? 'YOLOv11: best.pt Online' : 'Model Backend Offline'}</span>
          </div>
        </div>
      </div>

      <div class="view-content" style="padding: 16px 20px;">
        <!-- Testing Mode Switcher Tabs -->
        <div class="testing-tab-row">
          <button class="testing-tab-btn active" id="tab-btn-image" data-tab="image">
            <i data-lucide="image"></i> Single Image Testing
          </button>
          <button class="testing-tab-btn" id="tab-btn-video" data-tab="video">
            <i data-lucide="video"></i> Car Dashcam Video Analysis
            <span class="live-pill" style="font-size:9px; margin-left:6px; background:var(--gold-primary); color:#000;">FEATURE</span>
          </button>
        </div>

        <!-- ──────────────────────────────────────────────────────────── -->
        <!-- MODE 1: IMAGE TESTING PANE -->
        <!-- ──────────────────────────────────────────────────────────── -->
        <div id="pane-image-testing" class="testing-pane active">
          <div class="testing-grid">
            <!-- Controls & Upload Sidebar -->
            <div class="testing-control-card">
              <h3 class="testing-card-title"><i data-lucide="upload-cloud"></i> Input Image</h3>
              
              <div class="drop-zone" id="img-drop-zone">
                <i data-lucide="upload" style="width:32px; height:32px; color:var(--gold-light); margin-bottom:8px;"></i>
                <div style="font-weight:600; font-size:13px; color:var(--text-primary);">Click or Drag Image Here</div>
                <div style="font-size:11px; color:var(--text-muted); margin-top:4px;">JPG, PNG, WEBP (Road / Dashcam photo)</div>
                <input type="file" id="test-img-file-input" accept="image/*" style="display:none;" />
              </div>

              <!-- Quick Sample Picker -->
              <div style="margin-top:14px;">
                <div style="font-size:10.5px; font-weight:700; color:var(--gold-light); margin-bottom:6px; text-transform:uppercase;">
                  Quick Test from Dataset
                </div>
                <div class="sample-btn-group" id="quick-samples-list">
                  <button class="btn btn-secondary btn-xs quick-sample-btn" data-index="0">Sample 1</button>
                  <button class="btn btn-secondary btn-xs quick-sample-btn" data-index="1">Sample 2</button>
                  <button class="btn btn-secondary btn-xs quick-sample-btn" data-index="2">Sample 3</button>
                </div>
              </div>

              <!-- Slider for Confidence -->
              <div style="margin-top:16px;">
                <div style="display:flex; justify-content:space-between; font-size:11px; margin-bottom:6px;">
                  <span style="color:var(--text-secondary);">Confidence Threshold:</span>
                  <span id="conf-val-label" style="font-family:var(--font-mono); color:var(--gold-light); font-weight:700;">25%</span>
                </div>
                <input type="range" id="conf-slider" min="10" max="80" value="25" style="width:100%; accent-color:var(--gold-primary);" />
              </div>

              <!-- Run Button -->
              <button id="btn-run-img-test" class="btn btn-primary" style="width:100%; margin-top:16px; justify-content:center;">
                <i data-lucide="play"></i> Run Detection
              </button>
            </div>

            <!-- Visual Results Display Pane -->
            <div class="testing-results-card">
              <div class="results-header">
                <span class="results-title"><i data-lucide="layers"></i> Neural Visualizer</span>
                <span id="img-results-kpi" class="nav-badge badge-gold">AWAITING INPUT</span>
              </div>

              <div class="visualizer-container" id="visualizer-container">
                <div class="visualizer-empty" id="visualizer-placeholder">
                  <i data-lucide="eye" style="width:48px; height:48px; color:var(--border-strong); margin-bottom:12px;"></i>
                  <div style="font-size:13px; color:var(--text-secondary); font-weight:600;">No detection run yet</div>
                  <div style="font-size:11px; color:var(--text-muted); margin-top:4px;">Upload an image or pick a test sample on the left to inspect bounding boxes</div>
                </div>

                <div class="visualizer-content" id="visualizer-content" style="display:none;">
                  <div class="visualizer-preview-box" id="annotated-output-box" title="Click to open image in full lightbox">
                    <img id="annotated-output-img" src="" alt="YOLO Annotated Detections" />
                    <div class="image-click-hint">
                      <i data-lucide="maximize-2" style="width:12px; height:12px;"></i>
                      <span>Click to Enlarge</span>
                    </div>
                  </div>
                  
                  <div class="detections-detail-bar" id="detections-detail-bar">
                    <!-- Populated dynamically -->
                  </div>
                </div>
              </div>
            </div>
          </div>
        </div>

        <!-- ──────────────────────────────────────────────────────────── -->
        <!-- MODE 2: DASHCAM VIDEO TESTING PANE -->
        <!-- ──────────────────────────────────────────────────────────── -->
        <div id="pane-video-testing" class="testing-pane">
          <div class="testing-grid">
            <!-- Video Upload & Settings -->
            <div class="testing-control-card">
              <h3 class="testing-card-title"><i data-lucide="video"></i> Dashcam Video Input</h3>
              
              <div class="drop-zone" id="video-drop-zone">
                <i data-lucide="film" style="width:32px; height:32px; color:var(--gold-light); margin-bottom:8px;"></i>
                <div style="font-weight:600; font-size:13px; color:var(--text-primary);">Click or Drag Video Here</div>
                <div style="font-size:11px; color:var(--text-muted); margin-top:4px;">MP4, MOV, AVI, WEBM (Car Dashcam)</div>
                <input type="file" id="test-video-file-input" accept="video/*" style="display:none;" />
              </div>

              <div id="selected-video-filename" style="margin-top:10px; font-size:11px; color:var(--gold-light); word-break:break-all; display:none;">
                <i data-lucide="file-video"></i> <span></span>
              </div>

              <!-- Quick Demo Video Button -->
              <button id="btn-load-sample-video" class="btn btn-secondary btn-xs" style="width:100%; margin-top:10px; justify-content:center;">
                <i data-lucide="play-circle"></i> Load Sample Dashcam Clip (8s demo)
              </button>

              <!-- Sampling Speed Options -->
              <div style="margin-top:16px;">
                <div style="font-size:11px; color:var(--text-secondary); margin-bottom:6px;">Frame Sampling Rate:</div>
                <select id="video-sample-rate" class="filter-select" style="width:100%;">
                  <option value="2">2 FPS (Fastest · Quick Scan)</option>
                  <option value="3" selected>3 FPS (Recommended · High Accuracy)</option>
                  <option value="5">5 FPS (Dense · Catch Every Micro-Pothole)</option>
                </select>
              </div>

              <!-- Video Confidence -->
              <div style="margin-top:14px;">
                <div style="display:flex; justify-content:space-between; font-size:11px; margin-bottom:6px;">
                  <span style="color:var(--text-secondary);">Detection Confidence:</span>
                  <span id="video-conf-label" style="font-family:var(--font-mono); color:var(--gold-light); font-weight:700;">25%</span>
                </div>
                <input type="range" id="video-conf-slider" min="15" max="75" value="25" style="width:100%; accent-color:var(--gold-primary);" />
              </div>

              <button id="btn-run-video-test" class="btn btn-primary" style="width:100%; margin-top:16px; justify-content:center;">
                <i data-lucide="sparkles"></i> Analyze Dashcam Footage
              </button>

              <div id="video-analysis-spinner" style="display:none; text-align:center; margin-top:14px;">
                <div class="pulse-dot" style="margin:0 auto 8px; width:12px; height:12px;"></div>
                <div style="font-size:11.5px; color:var(--gold-light); font-weight:600;">Analyzing video frames via YOLOv11…</div>
                <div style="font-size:10px; color:var(--text-muted); margin-top:2px;">Detecting potholes along vehicle trajectory</div>
              </div>
            </div>

            <!-- Video Results & Keyframe Timeline -->
            <div class="testing-results-card">
              <div class="results-header">
                <span class="results-title"><i data-lucide="activity"></i> Dashcam Pothole Telemetry Report</span>
                <span id="video-results-kpi" class="nav-badge badge-gold">NO VIDEO ANALYZED</span>
              </div>

              <div id="video-report-container" class="video-report-box">
                <div class="visualizer-empty" id="video-empty-placeholder">
                  <i data-lucide="camera" style="width:48px; height:48px; color:var(--border-strong); margin-bottom:12px;"></i>
                  <div style="font-size:13px; color:var(--text-secondary); font-weight:600;">No Dashcam Video Processed</div>
                  <div style="font-size:11px; color:var(--text-muted); margin-top:4px;">Upload any road drive recording to see timestamped pothole detections & keyframes</div>
                </div>

                <div id="video-report-content" style="display:none;">
                  <!-- Summary KPI Bar -->
                  <div class="video-kpi-grid" id="video-kpi-grid"></div>

                  <!-- Timeline of detections -->
                  <div style="margin-top:16px;">
                    <h4 style="font-size:11.5px; text-transform:uppercase; color:var(--gold-light); margin-bottom:8px; font-weight:700;">
                      <i data-lucide="clock" style="width:12px; height:12px;"></i> Detection Timeline
                    </h4>
                    <div class="video-timeline-chips" id="video-timeline-chips"></div>
                  </div>

                  <!-- Keyframe Gallery -->
                  <div style="margin-top:16px;">
                    <h4 style="font-size:11.5px; text-transform:uppercase; color:var(--gold-light); margin-bottom:8px; font-weight:700;">
                      <i data-lucide="image"></i> Captured Pothole Keyframes
                    </h4>
                    <div class="keyframe-grid" id="keyframe-grid"></div>
                  </div>
                </div>
              </div>
            </div>
          </div>
        </div>
      </div>
    `;

    if (window.lucide) lucide.createIcons();
  }

  function setupEventListeners() {
    // Tab switching
    containerEl.querySelector('#tab-btn-image').addEventListener('click', () => switchTab('image'));
    containerEl.querySelector('#tab-btn-video').addEventListener('click', () => switchTab('video'));

    // Image file picker
    const imgDropZone = containerEl.querySelector('#img-drop-zone');
    const imgInput = containerEl.querySelector('#test-img-file-input');
    imgDropZone.addEventListener('click', () => imgInput.click());
    imgInput.addEventListener('change', (e) => {
      const file = e.target.files[0];
      if (file) handleImageFile(file);
    });

    // Image drag & drop
    imgDropZone.addEventListener('dragover', (e) => { e.preventDefault(); imgDropZone.classList.add('dragover'); });
    imgDropZone.addEventListener('dragleave', () => imgDropZone.classList.remove('dragover'));
    imgDropZone.addEventListener('drop', (e) => {
      e.preventDefault();
      imgDropZone.classList.remove('dragover');
      if (e.dataTransfer.files[0]) handleImageFile(e.dataTransfer.files[0]);
    });

    // Confidence sliders
    const confSlider = containerEl.querySelector('#conf-slider');
    const confLabel = containerEl.querySelector('#conf-val-label');
    confSlider.addEventListener('input', (e) => {
      currentConf = e.target.value / 100;
      confLabel.textContent = `${e.target.value}%`;
    });

    const videoConfSlider = containerEl.querySelector('#video-conf-slider');
    const videoConfLabel = containerEl.querySelector('#video-conf-label');
    videoConfSlider.addEventListener('input', (e) => {
      videoConfLabel.textContent = `${e.target.value}%`;
    });

    // Run Image Test
    containerEl.querySelector('#btn-run-img-test').addEventListener('click', () => {
      if (window.selectedImageFile) {
        runImageDetection(window.selectedImageFile);
      } else {
        if (window.App) window.App.showToast({ title: 'Select Image First', desc: 'Upload a photo or pick a sample button above.', severity: 'medium' });
      }
    });

    // Click on annotated image outcome to open in full lightbox
    const annotatedBox = containerEl.querySelector('#annotated-output-box');
    if (annotatedBox) {
      annotatedBox.addEventListener('click', () => {
        if (lastImageDetectionResult && lastImageDetectionResult.annotated_image) {
          openSingleImageLightbox(lastImageDetectionResult);
        }
      });
    }

    // Video file picker & drag drop
    const videoDropZone = containerEl.querySelector('#video-drop-zone');
    const videoInput = containerEl.querySelector('#test-video-file-input');
    const videoNameEl = containerEl.querySelector('#selected-video-filename');

    videoDropZone.addEventListener('click', () => videoInput.click());
    videoInput.addEventListener('change', (e) => {
      const file = e.target.files[0];
      if (file) {
        window.selectedVideoFile = file;
        videoNameEl.style.display = 'block';
        videoNameEl.querySelector('span').textContent = `Selected: ${file.name} (${(file.size / (1024*1024)).toFixed(1)} MB)`;
      }
    });

    videoDropZone.addEventListener('dragover', (e) => { e.preventDefault(); videoDropZone.classList.add('dragover'); });
    videoDropZone.addEventListener('dragleave', () => videoDropZone.classList.remove('dragover'));
    videoDropZone.addEventListener('drop', (e) => {
      e.preventDefault();
      videoDropZone.classList.remove('dragover');
      if (e.dataTransfer.files[0]) {
        const file = e.dataTransfer.files[0];
        window.selectedVideoFile = file;
        videoNameEl.style.display = 'block';
        videoNameEl.querySelector('span').textContent = `Selected: ${file.name} (${(file.size / (1024*1024)).toFixed(1)} MB)`;
      }
    });

    // Load built-in sample dashcam clip
    const loadSampleVideoBtn = containerEl.querySelector('#btn-load-sample-video');
    if (loadSampleVideoBtn) {
      loadSampleVideoBtn.addEventListener('click', async () => {
        try {
          loadSampleVideoBtn.innerHTML = `<span class="pulse-dot"></span> Loading…`;
          const res = await fetch('/demo_dashcam.mp4');
          if (!res.ok) throw new Error('Could not fetch sample video');
          const blob = await res.blob();
          const file = new File([blob], 'demo_dashcam.mp4', { type: 'video/mp4' });
          window.selectedVideoFile = file;
          videoNameEl.style.display = 'block';
          videoNameEl.querySelector('span').textContent = `Loaded Sample: demo_dashcam.mp4 (${(file.size / (1024*1024)).toFixed(1)} MB)`;
          if (window.App) window.App.showToast({ title: 'Sample Video Ready', desc: 'Click "Analyze Dashcam Footage" to test real-time detections.', severity: 'live' });
        } catch (e) {
          if (window.App) window.App.showToast({ title: 'Error', desc: e.message, severity: 'high' });
        } finally {
          loadSampleVideoBtn.innerHTML = `<i data-lucide="play-circle"></i> Load Sample Dashcam Clip (8s demo)`;
          if (window.lucide) lucide.createIcons();
        }
      });
    }

    // Run Video Analysis
    containerEl.querySelector('#btn-run-video-test').addEventListener('click', runVideoAnalysis);

    // Sync status with DataLayer
    DataLayer.on('backendConnectionChanged', ({ connected }) => {
      const statusBadge = containerEl.querySelector('#testing-model-status');
      const statusText = containerEl.querySelector('#testing-model-status-text');
      if (statusBadge && statusText) {
        statusBadge.className = `badge-model-status ${connected ? 'online' : 'offline'}`;
        statusText.textContent = connected ? 'YOLOv11: best.pt Online' : 'Model Backend Offline';
      }
    });
  }

  function switchTab(tab) {
    activeTab = tab;
    containerEl.querySelectorAll('.testing-tab-btn').forEach(btn => {
      btn.classList.toggle('active', btn.dataset.tab === tab);
    });
    containerEl.querySelector('#pane-image-testing').classList.toggle('active', tab === 'image');
    containerEl.querySelector('#pane-video-testing').classList.toggle('active', tab === 'video');
  }

  function handleImageFile(file) {
    window.selectedImageFile = file;
    // Show preview immediately in drop zone
    const dropZone = containerEl.querySelector('#img-drop-zone');
    dropZone.innerHTML = `
      <div style="font-size:12px; color:var(--gold-light); font-weight:700;"><i data-lucide="check-circle"></i> Ready: ${file.name}</div>
      <div style="font-size:10.5px; color:var(--text-muted); margin-top:2px;">Size: ${(file.size / 1024).toFixed(1)} KB · Click "Run Detection"</div>
    `;
    if (window.lucide) lucide.createIcons();
    // Auto-trigger detection
    runImageDetection(file);
  }

  async function loadSampleImagesList() {
    try {
      const res = await fetch(`${DataLayer.BACKEND_URL}/samples/list`);
      if (res.ok) {
        const data = await res.json();
        if (data.samples && data.samples.length > 0) {
          window.availableSamples = data.samples;
          const container = containerEl.querySelector('#quick-samples-list');
          container.innerHTML = data.samples.slice(0, 4).map((name, i) => `
            <button class="btn btn-secondary btn-xs quick-sample-btn" data-filename="${name}">
              Pothole #${i+1}
            </button>
          `).join('');

          container.querySelectorAll('.quick-sample-btn').forEach(btn => {
            btn.addEventListener('click', async () => {
              const fname = btn.dataset.filename;
              const imgRes = await fetch(`${DataLayer.BACKEND_URL}/samples/get/${fname}`);
              const blob = await imgRes.blob();
              const file = new File([blob], fname, { type: 'image/jpeg' });
              handleImageFile(file);
            });
          });
        }
      }
    } catch (e) {
      // Offline fallback
    }
  }

  async function runImageDetection(file) {
    const runBtn = containerEl.querySelector('#btn-run-img-test');
    const placeholder = containerEl.querySelector('#visualizer-placeholder');
    const content = containerEl.querySelector('#visualizer-content');
    const outputImg = containerEl.querySelector('#annotated-output-img');
    const detailBar = containerEl.querySelector('#detections-detail-bar');
    const kpiBadge = containerEl.querySelector('#img-results-kpi');

    runBtn.disabled = true;
    runBtn.innerHTML = `<span class="pulse-dot" style="display:inline-block; margin-right:6px;"></span> Processing…`;

    try {
      const form = new FormData();
      form.append('file', file);
      form.append('bus_id', 'Test-Vehicle');

      const res = await fetch(`${DataLayer.BACKEND_URL}/predict/`, {
        method: 'POST',
        body: form
      });

      if (!res.ok) throw new Error(`HTTP Error ${res.status}`);
      const data = await res.json();
      lastImageDetectionResult = data;

      placeholder.style.display = 'none';
      content.style.display = 'block';

      // Set annotated image
      outputImg.src = data.annotated_image;

      // Update KPI
      const potholeCount = data.detections.filter(d => d.class_name.toLowerCase().includes('pothole')).length;
      kpiBadge.textContent = `${potholeCount} POTHOLE(S) DETECTED`;
      kpiBadge.className = potholeCount > 0 ? 'nav-badge badge-gold' : 'nav-badge';

      // Detail bar
      if (data.detections.length === 0) {
        detailBar.innerHTML = `<div style="color:var(--text-muted); font-size:12px;">No potholes detected above threshold. Road surface appears clear.</div>`;
      } else {
        detailBar.innerHTML = `
          <div style="display:flex; flex-wrap:wrap; gap:8px;">
            ${data.detections.map(d => `
              <div class="detection-pill ${d.severity}">
                <span class="det-name">${d.class_name.toUpperCase()}</span>
                <span class="det-conf">${Math.round(d.confidence * 100)}%</span>
                <span class="det-box">[${d.bbox.join(', ')}]</span>
              </div>
            `).join('')}
          </div>
        `;
      }

      if (window.App) window.App.showToast({
        title: `✅ Inference Complete`,
        desc: `Identified ${potholeCount} pothole(s) with custom YOLOv11m weights.`,
        severity: potholeCount > 0 ? 'live' : 'medium'
      });

    } catch (err) {
      if (window.App) window.App.showToast({
        title: 'Inference Failed',
        desc: err.message,
        severity: 'high'
      });
    } finally {
      runBtn.disabled = false;
      runBtn.innerHTML = `<i data-lucide="play"></i> Run Detection`;
      if (window.lucide) lucide.createIcons();
    }
  }

  async function runVideoAnalysis() {
    if (!window.selectedVideoFile) {
      if (window.App) window.App.showToast({ title: 'No Video Selected', desc: 'Select or drag a dashcam video file first.', severity: 'medium' });
      return;
    }

    const runBtn = containerEl.querySelector('#btn-run-video-test');
    const spinner = containerEl.querySelector('#video-analysis-spinner');
    const placeholder = containerEl.querySelector('#video-empty-placeholder');
    const content = containerEl.querySelector('#video-report-content');
    const kpiBadge = containerEl.querySelector('#video-results-kpi');
    const sampleRate = containerEl.querySelector('#video-sample-rate').value;
    const confVal = containerEl.querySelector('#video-conf-slider').value / 100;

    runBtn.disabled = true;
    runBtn.innerHTML = `<span class="pulse-dot" style="display:inline-block; margin-right:6px;"></span> Analyzing...`;
    spinner.style.display = 'block';

    try {
      const data = await DataLayer.runVideoInference(window.selectedVideoFile, confVal, sampleRate);

      placeholder.style.display = 'none';
      content.style.display = 'block';

      kpiBadge.textContent = `${data.total_pothole_instances} POTHOLES FOUND`;
      kpiBadge.className = data.hazard_level === 'CRITICAL' || data.hazard_level === 'HIGH' ? 'nav-badge badge-gold' : 'nav-badge';

      // Populate KPI Grid
      const kpiGrid = containerEl.querySelector('#video-kpi-grid');
      kpiGrid.innerHTML = `
        <div class="video-kpi-card">
          <div class="kpi-label">TOTAL POTHOLES</div>
          <div class="kpi-value accent-gold">${data.total_pothole_instances}</div>
        </div>
        <div class="video-kpi-card">
          <div class="kpi-label">HAZARD LEVEL</div>
          <div class="kpi-value ${data.hazard_level === 'CRITICAL' ? 'accent-danger' : 'accent-gold'}">${data.hazard_level}</div>
        </div>
        <div class="video-kpi-card">
          <div class="kpi-label">FRAMES ANALYZED</div>
          <div class="kpi-value">${data.frames_analyzed} / ${data.total_frames}</div>
        </div>
        <div class="video-kpi-card">
          <div class="kpi-label">VIDEO DURATION</div>
          <div class="kpi-value">${data.duration_seconds}s</div>
        </div>
      `;

      // Timeline chips
      const chipsEl = containerEl.querySelector('#video-timeline-chips');
      if (data.timeline.length === 0) {
        chipsEl.innerHTML = `<span style="color:var(--text-muted); font-size:12px;">No road hazards found across this footage. Road surface clean.</span>`;
      } else {
        chipsEl.innerHTML = data.timeline.map((item, idx) => `
          <button class="timeline-chip ${item.potholes > 1 ? 'critical' : ''}" data-idx="${idx}">
            <i data-lucide="alert-triangle"></i>
            <span>${item.time}</span>
            <span class="chip-count">(${item.potholes} pothole${item.potholes > 1 ? 's' : ''})</span>
          </button>
        `).join('');
      }

      // Keyframes
      const keyframeGrid = containerEl.querySelector('#keyframe-grid');
      if (data.top_keyframes.length === 0) {
        keyframeGrid.innerHTML = `<div style="color:var(--text-muted); font-size:12px;">No keyframe snapshots captured.</div>`;
      } else {
        keyframeGrid.innerHTML = data.top_keyframes.map((kf, kfIdx) => `
          <div class="keyframe-card" data-kf-idx="${kfIdx}" title="Click to open image in full lightbox">
            <div class="keyframe-img-box">
              <img src="${kf.thumbnail}" alt="Keyframe at ${kf.time}" />
              <span class="keyframe-timestamp">${kf.time}</span>
              <span class="keyframe-badge">${kf.potholes} Pothole${kf.potholes > 1 ? 's' : ''}</span>
              <div class="keyframe-zoom-overlay">
                <i data-lucide="maximize-2" style="width:18px; height:18px;"></i>
                <span>Click to View Image</span>
              </div>
            </div>
            <div class="keyframe-info" style="display:flex; justify-content:space-between; align-items:center;">
              <span>Confidence: ${Math.round(kf.max_confidence * 100)}%</span>
              <span style="color:var(--gold-light); font-size:10.5px; display:inline-flex; align-items:center; gap:3px;">
                <i data-lucide="external-link" style="width:11px; height:11px;"></i> Open
              </span>
            </div>
          </div>
        `).join('');

        // Attach click listeners to keyframe cards
        keyframeGrid.querySelectorAll('.keyframe-card').forEach(card => {
          card.addEventListener('click', () => {
            const idx = parseInt(card.dataset.kfIdx, 10);
            const kf = data.top_keyframes[idx];
            if (kf) openKeyframeLightbox(kf, data.filename);
          });
        });
      }

      // Attach click listeners to timeline chips to open matching keyframe
      chipsEl.querySelectorAll('.timeline-chip').forEach(chip => {
        chip.addEventListener('click', () => {
          const idx = parseInt(chip.dataset.idx, 10);
          const item = data.timeline[idx];
          if (!item) return;
          const matchingKf = (data.top_keyframes && data.top_keyframes.length > 0)
            ? (data.top_keyframes.find(k => Math.abs(k.second - item.second) < 2.0) || data.top_keyframes[0])
            : null;
          if (matchingKf) {
            openKeyframeLightbox(matchingKf, data.filename);
          }
        });
      });

      if (window.App) window.App.showToast({
        title: `🎥 Dashcam Analysis Complete`,
        desc: `Detected ${data.total_pothole_instances} potholes over ${data.duration_seconds}s footage. Hazard: ${data.hazard_level}`,
        severity: data.hazard_level === 'CRITICAL' ? 'high' : 'live'
      });

    } catch (err) {
      if (window.App) window.App.showToast({
        title: 'Video Analysis Error',
        desc: err.message,
        severity: 'high'
      });
    } finally {
      runBtn.disabled = false;
      runBtn.innerHTML = `<i data-lucide="sparkles"></i> Analyze Dashcam Footage`;
      spinner.style.display = 'none';
      if (window.lucide) lucide.createIcons();
    }
  }

  function openKeyframeLightbox(kf, videoFilename) {
    if (!window.App || !window.App.showModal) return;

    const potholeText = `${kf.potholes} Pothole${kf.potholes > 1 ? 's' : ''}`;
    const confText = `${Math.round((kf.max_confidence || 0) * 100)}%`;
    const cleanTime = (kf.time || '00:00').replace(':', 'm') + 's';
    const downloadFilename = `dashcam-pothole-${cleanTime}.jpg`;

    const metaItems = [
      { label: 'Keyframe Timestamp', value: `${kf.time} (${kf.second || 0}s)` },
      { label: 'Potholes Detected', value: potholeText, accent: 'accent-danger' },
      { label: 'Max Confidence', value: confText, accent: 'accent-gold' },
      { label: 'Footage Source', value: videoFilename || 'Dashcam Recording' }
    ];

    const contentHtml = `
      <div class="lightbox-modal-content">
        <div class="lightbox-img-wrapper" title="Click image to zoom in / out">
          <img src="${kf.thumbnail}" alt="Keyframe at ${kf.time}" id="lightbox-full-img" />
        </div>
        <div class="lightbox-meta-bar">
          <div class="lightbox-meta-info">
            ${metaItems.map(m => `
              <div class="lightbox-stat">
                <span class="stat-lbl">${m.label}</span>
                <span class="stat-val ${m.accent || ''}">${m.value}</span>
              </div>
            `).join('')}
          </div>
          <div class="lightbox-actions">
            <a href="${kf.thumbnail}" download="${downloadFilename}" class="btn btn-secondary btn-sm" style="display:inline-flex; align-items:center; gap:6px; text-decoration:none;">
              <i data-lucide="download" style="width:13px; height:13px;"></i> Download Frame
            </a>
            <button class="btn btn-primary btn-sm" id="lightbox-modal-close-btn" style="display:inline-flex; align-items:center; gap:6px;">
              <i data-lucide="check" style="width:13px; height:13px;"></i> Done
            </button>
          </div>
        </div>
      </div>
    `;

    window.App.showModal({
      title: `<i data-lucide="camera" style="color:var(--gold-primary);"></i> Dashcam Pothole Telemetry · ${kf.time}`,
      content: contentHtml,
      onOpen: (modalEl) => {
        const img = modalEl.querySelector('#lightbox-full-img');
        if (img) {
          img.addEventListener('click', () => img.classList.toggle('zoomed'));
        }
        const closeBtn = modalEl.querySelector('#lightbox-modal-close-btn');
        if (closeBtn) {
          closeBtn.addEventListener('click', () => window.App.closeModal());
        }
      }
    });
  }

  function openSingleImageLightbox(result) {
    if (!window.App || !window.App.showModal || !result) return;

    const potholes = (result.detections || []).filter(d => (d.class_name || '').toLowerCase().includes('pothole')).length;
    const maxConf = (result.detections || []).reduce((max, d) => Math.max(max, d.confidence || 0), 0);
    const downloadFilename = `pothole-detected-${Date.now()}.jpg`;

    const metaItems = [
      { label: 'Vehicle ID', value: result.bus_id || 'Test-Vehicle' },
      { label: 'Potholes Identified', value: `${potholes} Pothole${potholes === 1 ? '' : 's'}`, accent: potholes > 0 ? 'accent-danger' : 'accent-gold' },
      { label: 'Top Confidence', value: `${Math.round(maxConf * 100)}%`, accent: 'accent-gold' },
      { label: 'Total Detections', value: `${result.total_objects || result.detections.length}` }
    ];

    const contentHtml = `
      <div class="lightbox-modal-content">
        <div class="lightbox-img-wrapper" title="Click image to zoom in / out">
          <img src="${result.annotated_image}" alt="Annotated Pothole Detections" id="lightbox-full-img" />
        </div>
        <div class="lightbox-meta-bar">
          <div class="lightbox-meta-info">
            ${metaItems.map(m => `
              <div class="lightbox-stat">
                <span class="stat-lbl">${m.label}</span>
                <span class="stat-val ${m.accent || ''}">${m.value}</span>
              </div>
            `).join('')}
          </div>
          <div class="lightbox-actions">
            <a href="${result.annotated_image}" download="${downloadFilename}" class="btn btn-secondary btn-sm" style="display:inline-flex; align-items:center; gap:6px; text-decoration:none;">
              <i data-lucide="download" style="width:13px; height:13px;"></i> Download Image
            </a>
            <button class="btn btn-primary btn-sm" id="lightbox-modal-close-btn" style="display:inline-flex; align-items:center; gap:6px;">
              <i data-lucide="check" style="width:13px; height:13px;"></i> Done
            </button>
          </div>
        </div>
      </div>
    `;

    window.App.showModal({
      title: `<i data-lucide="layers" style="color:var(--gold-primary);"></i> Annotated Pothole Inspection`,
      content: contentHtml,
      onOpen: (modalEl) => {
        const img = modalEl.querySelector('#lightbox-full-img');
        if (img) {
          img.addEventListener('click', () => img.classList.toggle('zoomed'));
        }
        const closeBtn = modalEl.querySelector('#lightbox-modal-close-btn');
        if (closeBtn) {
          closeBtn.addEventListener('click', () => window.App.closeModal());
        }
      }
    });
  }

  function refresh() {
    if (!containerEl || !containerEl.innerHTML.trim()) {
      renderLayout();
      setupEventListeners();
    }
    const isConnected = DataLayer.isBackendConnected();
    const statusBadge = containerEl ? containerEl.querySelector('#testing-model-status') : null;
    const statusText = containerEl ? containerEl.querySelector('#testing-model-status-text') : null;
    if (statusBadge && statusText) {
      statusBadge.className = `badge-model-status ${isConnected ? 'online' : 'offline'}`;
      statusText.textContent = isConnected ? 'YOLOv11: best.pt Online' : 'Model Backend Offline';
    }
    if (window.lucide) lucide.createIcons();
  }

  return {
    init,
    refresh
  };
})();
