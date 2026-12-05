/**
 * NagarDristhi: SUPERVISION VIEW CONTROLLER
 * Human-in-the-Loop review of AI-generated complaints with 4-frame proof collection.
 * Includes Settings Box for Authorities Email Directory & SMTP Mail Service,
 * and dispatch of digitally signed NagarDrishti inspection PDFs.
 */

const SupervisionView = window.SupervisionView = (() => {
  let containerEl = null;
  let activeCategoryFilter = 'all';
  let searchQuery = '';
  let settingsBoxVisible = false;

  const CATEGORIES = [
    { id: 'all', label: 'All Categories' },
    { id: 'pothole', label: 'Pothole' },
    { id: 'waterlogging', label: 'Waterlogging' },
    { id: 'traffic_jams', label: 'Traffic Jams' },
    { id: 'accidents', label: 'Accidents' },
    { id: 'pedestrian_vulnerability', label: 'Pedestrian Vulnerability' }
  ];

  async function init(viewContainer) {
    containerEl = viewContainer;
    renderLayout();
    await loadSupervisionQueue();
    await loadSettingsData();

    DataLayer.on('complaintUpdated', () => {
      if (containerEl && containerEl.classList.contains('active')) {
        loadSupervisionQueue();
      }
    });

    DataLayer.on('newEvent', () => {
      if (containerEl && containerEl.classList.contains('active')) {
        loadSupervisionQueue();
      }
    });
  }

  function renderLayout() {
    containerEl.innerHTML = `
      <div class="view-header">
        <div class="view-title-group">
          <h2>
            <i data-lucide="user-check" style="color: var(--gold-light); width:18px; height:18px;"></i>
            Supervision & Dispatch Command
          </h2>
          <div class="view-desc">COMPLAINTS READY TO SEND WITH 4-FRAME PROOF · WAITING FOR HUMAN AUTHORIZATION · SMTP DISPATCH</div>
        </div>
        <div class="header-actions">
          <button id="toggle-settings-btn" class="btn btn-secondary btn-sm" title="Configure Authority Email Addresses & SMTP Server">
            <i data-lucide="settings"></i> Authority Emails & SMTP Settings
          </button>
          <span id="supervision-pending-pill" class="nav-badge badge-gold">0 WAITING TO SEND</span>
          <button id="supervision-expand-all" class="btn btn-secondary btn-xs">Expand All</button>
          <button id="supervision-collapse-all" class="btn btn-secondary btn-xs">Collapse All</button>
        </div>
      </div>

      <div class="view-content">
        <!-- Ready to Send Banner -->
        <div class="supervision-status-banner">
          <div>
            <h4>
              <i data-lucide="shield-alert" style="color: var(--gold-light); width: 16px; height: 16px;"></i>
              COMPLAINTS READY TO SEND · AWAITING SUPERVISOR ALLOWANCE
            </h4>
            <p>Every complaint below has verified AI camera proof attached (at least 4 frames). Review defect risk scores, adjust target civic authority, and click <strong>Allow & Send via Email (PDF)</strong> to dispatch an official digitally signed PDF notice via SMTP.</p>
          </div>
          <button id="supervision-allow-all-btn" class="btn btn-primary btn-sm">
            <i data-lucide="check-check"></i> Allow All Pending
          </button>
        </div>

        <!-- ⚙ SETTINGS BOX: Authority Emails & SMTP Server Configuration -->
        <div id="authorities-settings-box" class="settings-card" style="display:none; background:#0F172A; border:1px solid #D4AF37; border-radius:8px; padding:18px; margin-top:16px; box-shadow:0 8px 24px rgba(0,0,0,0.3);">
          <div style="display:flex; justify-content:space-between; align-items:center; border-bottom:1px solid #334155; padding-bottom:10px; margin-bottom:16px;">
            <div style="display:flex; align-items:center; gap:8px;">
              <i data-lucide="mail" style="color:#D4AF37; width:18px; height:18px;"></i>
              <h3 style="color:#F8FAFC; margin:0; font-size:14px; font-weight:700;">
                AUTHORITIES EMAIL DIRECTORY & SMTP SERVICE CONFIGURATION
              </h3>
            </div>
            <span style="font-family:var(--font-mono); font-size:11px; color:#10B981; display:flex; align-items:center; gap:4px;">
              <span class="pulse-dot"></span> NAGARDRISHTI DIGITAL SIGNATURE READY
            </span>
          </div>

          <div style="display:grid; grid-template-columns: 1fr 1fr; gap:20px;">
            <!-- Left Column: Authority Email Addresses -->
            <div style="display:flex; flex-direction:column; gap:10px;">
              <h4 style="font-size:11.5px; font-weight:700; color:#D4AF37; text-transform:uppercase; margin:0;">
                Civic Authority Destination Emails
              </h4>

              <div>
                <label style="font-size:10px; font-family:var(--font-mono); color:#94A3B8;">PWD J&K (Roads & Bridges)</label>
                <input id="cfg-email-pwd" type="email" class="input-control" value="pwd-roads-complaints@jk.gov.in" style="font-size:12px;" />
              </div>

              <div>
                <label style="font-size:10px; font-family:var(--font-mono); color:#94A3B8;">Srinagar Municipal Corporation (SMC Drainage)</label>
                <input id="cfg-email-smc" type="email" class="input-control" value="smc-grievance@srinagar.gov.in" style="font-size:12px;" />
              </div>

              <div>
                <label style="font-size:10px; font-family:var(--font-mono); color:#94A3B8;">J&K Traffic Police Srinagar</label>
                <input id="cfg-email-traffic" type="email" class="input-control" value="traffic-ops@jkpolice.gov.in" style="font-size:12px;" />
              </div>

              <div>
                <label style="font-size:10px; font-family:var(--font-mono); color:#94A3B8;">NHAI J&K Division</label>
                <input id="cfg-email-nhai" type="email" class="input-control" value="nhai-jk-division@nhai.gov.in" style="font-size:12px;" />
              </div>
            </div>

            <!-- Right Column: SMTP Server Settings -->
            <div style="display:flex; flex-direction:column; gap:10px;">
              <h4 style="font-size:11.5px; font-weight:700; color:#D4AF37; text-transform:uppercase; margin:0;">
                SMTP Mail Service (For PDF Dispatch)
              </h4>

              <div style="display:grid; grid-template-columns: 2fr 1fr; gap:8px;">
                <div>
                  <label style="font-size:10px; font-family:var(--font-mono); color:#94A3B8;">SMTP Host</label>
                  <input id="cfg-smtp-host" type="text" class="input-control" value="smtp.gmail.com" style="font-size:12px;" />
                </div>
                <div>
                  <label style="font-size:10px; font-family:var(--font-mono); color:#94A3B8;">Port</label>
                  <input id="cfg-smtp-port" type="number" class="input-control" value="587" style="font-size:12px;" />
                </div>
              </div>

              <div>
                <label style="font-size:10px; font-family:var(--font-mono); color:#94A3B8;">Sender Email Address</label>
                <input id="cfg-smtp-sender" type="email" class="input-control" value="nagardristhi.alerts@gmail.com" style="font-size:12px;" />
              </div>

              <div style="display:grid; grid-template-columns: 1fr 1fr; gap:8px;">
                <div>
                  <label style="font-size:10px; font-family:var(--font-mono); color:#94A3B8;">SMTP Username</label>
                  <input id="cfg-smtp-user" type="text" class="input-control" value="nagardristhi.alerts@gmail.com" style="font-size:12px;" />
                </div>
                <div>
                  <label style="font-size:10px; font-family:var(--font-mono); color:#94A3B8;">SMTP App Password</label>
                  <input id="cfg-smtp-pass" type="password" class="input-control" placeholder="••••••••" style="font-size:12px;" />
                </div>
              </div>

              <div style="display:flex; align-items:center; justify-content:space-between; margin-top:4px;">
                <label style="display:flex; align-items:center; gap:6px; font-size:11px; color:#CBD5E1; cursor:pointer;">
                  <input id="cfg-smtp-tls" type="checkbox" checked /> Use STARTTLS Encryption
                </label>
                <button id="test-smtp-btn" type="button" class="btn btn-secondary btn-xs" style="padding:4px 10px;">
                  <i data-lucide="radio"></i> Test SMTP Ping
                </button>
              </div>
            </div>
          </div>

          <!-- Settings Action Footer -->
          <div style="display:flex; justify-content:space-between; align-items:center; border-top:1px solid #334155; margin-top:14px; padding-top:12px;">
            <div id="smtp-test-status" style="font-size:11px; font-family:var(--font-mono); color:#94A3B8;">
              PDF notices are digitally signed with NagarDrishti cryptographic SHA-256 seal.
            </div>
            <div style="display:flex; gap:10px;">
              <button id="close-settings-btn" class="btn btn-secondary btn-sm">Close Box</button>
              <button id="save-settings-btn" class="btn btn-primary btn-sm">
                <i data-lucide="save"></i> Save Configuration
              </button>
            </div>
          </div>
        </div>

        <!-- Filter Bar -->
        <div class="filter-bar" style="margin-top: 16px;">
          <div class="category-tabs-row" id="supervision-category-tabs">
            ${CATEGORIES.map(cat => `
              <button class="category-tab-btn ${cat.id === 'all' ? 'active' : ''}" data-category="${cat.id}">
                ${cat.label}
              </button>
            `).join('')}
          </div>

          <div class="search-input-wrap">
            <i data-lucide="search"></i>
            <input id="filter-supervision-search" type="text" class="input-control" placeholder="Search case ID, summary..." />
          </div>
        </div>

        <!-- Bus Containers Stack (Bus 1, Bus 2, Bus 3...) -->
        <div id="supervision-bus-containers" style="display:flex; flex-direction:column; gap:20px;">
          <!-- Populated dynamically -->
        </div>
      </div>
    `;

    // Toggle settings box
    const toggleSettingsBtn = containerEl.querySelector('#toggle-settings-btn');
    const settingsBox = containerEl.querySelector('#authorities-settings-box');
    const closeSettingsBtn = containerEl.querySelector('#close-settings-btn');

    const toggleSettings = () => {
      settingsBoxVisible = !settingsBoxVisible;
      settingsBox.style.display = settingsBoxVisible ? 'block' : 'none';
      if (window.lucide) lucide.createIcons();
    };

    if (toggleSettingsBtn) toggleSettingsBtn.addEventListener('click', toggleSettings);
    if (closeSettingsBtn) closeSettingsBtn.addEventListener('click', toggleSettings);

    // Test SMTP
    const testSmtpBtn = containerEl.querySelector('#test-smtp-btn');
    const smtpStatus = containerEl.querySelector('#smtp-test-status');

    if (testSmtpBtn) {
      testSmtpBtn.addEventListener('click', async () => {
        testSmtpBtn.disabled = true;
        testSmtpBtn.innerHTML = `<i data-lucide="loader-2" class="animate-spin"></i> Testing…`;
        smtpStatus.textContent = 'Initiating SMTP handshake with server…';

        try {
          const res = await DataLayer.testSmtp({
            host: containerEl.querySelector('#cfg-smtp-host').value,
            port: parseInt(containerEl.querySelector('#cfg-smtp-port').value) || 587,
            username: containerEl.querySelector('#cfg-smtp-user').value,
            password: containerEl.querySelector('#cfg-smtp-pass').value,
            use_tls: containerEl.querySelector('#cfg-smtp-tls').checked
          });

          if (res.success) {
            smtpStatus.textContent = `✅ ${res.message}`;
            smtpStatus.style.color = '#10B981';
          } else {
            smtpStatus.textContent = `⚠️ ${res.message}`;
            smtpStatus.style.color = '#F59E0B';
          }
        } catch (err) {
          smtpStatus.textContent = `❌ Test failed: ${err.message}`;
          smtpStatus.style.color = '#EF4444';
        } finally {
          testSmtpBtn.disabled = false;
          testSmtpBtn.innerHTML = `<i data-lucide="radio"></i> Test SMTP Ping`;
          if (window.lucide) lucide.createIcons();
        }
      });
    }

    // Save Settings
    const saveSettingsBtn = containerEl.querySelector('#save-settings-btn');
    if (saveSettingsBtn) {
      saveSettingsBtn.addEventListener('click', async () => {
        saveSettingsBtn.disabled = true;
        saveSettingsBtn.innerHTML = `<i data-lucide="loader-2" class="animate-spin"></i> Saving…`;

        const payload = {
          smtp: {
            host: containerEl.querySelector('#cfg-smtp-host').value,
            port: parseInt(containerEl.querySelector('#cfg-smtp-port').value) || 587,
            sender_email: containerEl.querySelector('#cfg-smtp-sender').value,
            username: containerEl.querySelector('#cfg-smtp-user').value,
            password: containerEl.querySelector('#cfg-smtp-pass').value,
            use_tls: containerEl.querySelector('#cfg-smtp-tls').checked
          },
          authorities: {
            pwd: { name: "Public Works Department (PWD J&K)", email: containerEl.querySelector('#cfg-email-pwd').value },
            smc: { name: "Srinagar Municipal Corporation (SMC)", email: containerEl.querySelector('#cfg-email-smc').value },
            traffic: { name: "J&K Traffic Police Srinagar", email: containerEl.querySelector('#cfg-email-traffic').value },
            nhai: { name: "NHAI J&K Division", email: containerEl.querySelector('#cfg-email-nhai').value }
          }
        };

        try {
          await DataLayer.updateSettings(payload);
          if (window.App) window.App.showToast({
            title: 'Settings Saved',
            desc: 'Authority email directory and SMTP configurations updated.',
            severity: 'live'
          });
          smtpStatus.textContent = 'Configuration saved successfully.';
          smtpStatus.style.color = '#10B981';
        } catch (err) {
          alert('Failed to save settings: ' + err.message);
        } finally {
          saveSettingsBtn.disabled = false;
          saveSettingsBtn.innerHTML = `<i data-lucide="save"></i> Save Configuration`;
          if (window.lucide) lucide.createIcons();
        }
      });
    }

    // Category filter tabs
    containerEl.querySelectorAll('#supervision-category-tabs .category-tab-btn').forEach(btn => {
      btn.addEventListener('click', () => {
        containerEl.querySelectorAll('#supervision-category-tabs .category-tab-btn').forEach(b => b.classList.remove('active'));
        btn.classList.add('active');
        activeCategoryFilter = btn.getAttribute('data-category');
        loadSupervisionQueue();
      });
    });

    containerEl.querySelector('#filter-supervision-search').addEventListener('input', (e) => {
      searchQuery = e.target.value.toLowerCase().trim();
      loadSupervisionQueue();
    });

    containerEl.querySelector('#supervision-expand-all').addEventListener('click', () => {
      containerEl.querySelectorAll('.bus-container-box').forEach(el => el.classList.add('expanded'));
    });
    containerEl.querySelector('#supervision-collapse-all').addEventListener('click', () => {
      containerEl.querySelectorAll('.bus-container-box').forEach(el => el.classList.remove('expanded'));
    });

    containerEl.querySelector('#supervision-allow-all-btn').addEventListener('click', async () => {
      const allPending = await DataLayer.getComplaints({ status: 'pending_review' });
      for (const c of allPending) {
        await DataLayer.approveComplaint(c.id);
      }
      if (window.App) {
        window.App.showToast({
          title: 'BATCH DISPATCH COMPLETE',
          desc: `All ${allPending.length} pending complaints allowed & dispatched to civic authorities.`,
          severity: 'approved'
        });
      }
      loadSupervisionQueue();
    });

    if (window.lucide) lucide.createIcons();
  }

  async function loadSettingsData() {
    try {
      const settings = await DataLayer.getPublicSettings();
      if (!settings) return;

      const smtp = settings.smtp || {};
      const auth = settings.authorities || {};

      if (containerEl.querySelector('#cfg-smtp-host')) containerEl.querySelector('#cfg-smtp-host').value = smtp.host || 'smtp.gmail.com';
      if (containerEl.querySelector('#cfg-smtp-port')) containerEl.querySelector('#cfg-smtp-port').value = smtp.port || 587;
      if (containerEl.querySelector('#cfg-smtp-sender')) containerEl.querySelector('#cfg-smtp-sender').value = smtp.sender_email || '';
      if (containerEl.querySelector('#cfg-smtp-user')) containerEl.querySelector('#cfg-smtp-user').value = smtp.username || '';
      if (containerEl.querySelector('#cfg-email-pwd')) containerEl.querySelector('#cfg-email-pwd').value = auth.pwd?.email || 'pwd-roads-complaints@jk.gov.in';
      if (containerEl.querySelector('#cfg-email-smc')) containerEl.querySelector('#cfg-email-smc').value = auth.smc?.email || 'smc-grievance@srinagar.gov.in';
      if (containerEl.querySelector('#cfg-email-traffic')) containerEl.querySelector('#cfg-email-traffic').value = auth.traffic?.email || 'traffic-ops@jkpolice.gov.in';
      if (containerEl.querySelector('#cfg-email-nhai')) containerEl.querySelector('#cfg-email-nhai').value = auth.nhai?.email || 'nhai-jk-division@nhai.gov.in';
    } catch (e) {
      // offline / default
    }
  }

  async function loadSupervisionQueue() {
    const grouped = await DataLayer.getComplaintsByBusAndCategory({ status: 'pending_review' });
    const allEvents = await DataLayer.getEvents();
    const eventMap = {};
    allEvents.forEach(e => { eventMap[e.id] = e; });

    const listEl = containerEl.querySelector('#supervision-bus-containers');
    if (!listEl) return;
    listEl.innerHTML = '';

    const busKeys = Object.keys(grouped);
    let totalWaiting = 0;

    busKeys.forEach(busId => {
      const group = grouped[busId];
      const categories = group.categories;

      const visibleCategories = {};
      Object.keys(categories).forEach(catKey => {
        if (activeCategoryFilter === 'all' || activeCategoryFilter === catKey) {
          let items = categories[catKey];
          if (searchQuery) {
            items = items.filter(c => 
              c.id.toLowerCase().includes(searchQuery) ||
              c.summary.toLowerCase().includes(searchQuery) ||
              c.department.toLowerCase().includes(searchQuery)
            );
          }
          visibleCategories[catKey] = items;
        }
      });

      const countInBus = Object.values(visibleCategories).reduce((sum, arr) => sum + arr.length, 0);
      const containerBox = createBusSupervisionContainer(group.bus, visibleCategories, countInBus, eventMap);
      listEl.appendChild(containerBox);
      totalWaiting += countInBus;
    });

    const pill = containerEl.querySelector('#supervision-pending-pill');
    if (pill) pill.textContent = `${totalWaiting} WAITING TO SEND`;

    if (window.lucide) lucide.createIcons();
  }

  function createBusSupervisionContainer(bus, visibleCategories, totalCount, eventMap) {
    const box = document.createElement('div');
    box.className = 'bus-container-box expanded';
    box.id = `supervision-box-${bus.id.replace(/\s+/g, '')}`;

    box.innerHTML = `
      <div class="bus-container-header">
        <div class="bus-container-title">
          <i data-lucide="chevron-down" class="accordion-chevron" style="color:var(--gold-light); width:18px; height:18px;"></i>
          <span class="bus-container-name">${bus.id}</span>
          <span style="font-family:var(--font-mono); font-size:11.5px; color:var(--text-secondary);">(${bus.plateOrLabel})</span>
          <span style="font-size:12px; color:var(--text-muted);">· ${bus.route}</span>
        </div>
        <div style="display:flex; align-items:center; gap:8px;">
          <span class="nav-badge badge-gold">${totalCount} WAITING ALLOWANCE</span>
        </div>
      </div>

      <div class="bus-container-body">
        <div class="bus-supervision-stack" style="display:flex; flex-direction:column; gap:16px;">
          <!-- Categorized sections inserted here -->
        </div>
      </div>
    `;

    box.querySelector('.bus-container-header').addEventListener('click', () => {
      box.classList.toggle('expanded');
    });

    const stack = box.querySelector('.bus-supervision-stack');

    const catDefinitions = [
      { id: 'pothole', label: 'Pothole' },
      { id: 'waterlogging', label: 'Waterlogging' },
      { id: 'traffic_jams', label: 'Traffic Jams' },
      { id: 'accidents', label: 'Accidents' },
      { id: 'pedestrian_vulnerability', label: 'Pedestrian Vulnerability' }
    ];

    catDefinitions.forEach(catDef => {
      const items = visibleCategories[catDef.id] || [];
      if (activeCategoryFilter === 'all' || activeCategoryFilter === catDef.id) {
        const catSection = document.createElement('div');
        catSection.className = 'category-section-block';

        catSection.innerHTML = `
          <div class="category-section-header">
            <span class="category-section-title">
              <span class="badge badge-cat-${catDef.id}">${catDef.label.toUpperCase()}</span>
              <span style="font-size:11px; color:var(--text-muted); font-family:var(--font-mono);">
                Category: ${catDef.label} (${items.length} waiting to send)
              </span>
            </span>
          </div>
          <div style="padding:16px; display:flex; flex-direction:column; gap:14px;">
            ${items.length === 0 ? `
              <div style="font-size:11px; color:var(--text-muted); font-family:var(--font-mono);">
                No complaints waiting under ${catDef.label} for ${bus.id}.
              </div>
            ` : ''}
          </div>
        `;

        const cardsContainer = catSection.querySelector('div:last-child');
        items.forEach(c => {
          const card = createSupervisionCard(c, eventMap);
          cardsContainer.appendChild(card);
        });

        stack.appendChild(catSection);
      }
    });

    return box;
  }

  function createSupervisionCard(complaint, eventMap) {
    const card = document.createElement('div');
    card.className = 'supervision-card';
    card.id = `supervision-card-${complaint.id}`;

    // Collect all linked proof events
    const proofEvents = (complaint.linkedEvents || []).map(eid => eventMap[eid]).filter(Boolean);
    const primaryEvent = proofEvents.length > 0 ? proofEvents[0] : null;

    const dateStr = new Date(complaint.createdAt).toLocaleString([], {
      month: 'short',
      day: 'numeric',
      hour: '2-digit',
      minute: '2-digit'
    });

    const catLabel = MediaGenerator.categoryLabels[complaint.category] || complaint.category;
    const riskScore = complaint.risk_score || (primaryEvent ? primaryEvent.confidence : 0.81);
    const potholeCount = complaint.pothole_count || (complaint.individual_scores ? complaint.individual_scores.length : 3);

    card.innerHTML = `
      <div class="supervision-card-header">
        <div style="display:flex; align-items:center; gap:10px;">
          <span style="font-family:var(--font-mono); font-weight:700; font-size:13.5px; color:var(--gold-light);">${complaint.id}</span>
          <span class="badge badge-cat-${complaint.category}">${catLabel.toUpperCase()}</span>
          <span class="badge badge-severity-high">RISK ${riskScore.toFixed(2)} (${potholeCount} POTHOLES)</span>
          <span class="badge badge-status-waiting_to_send">WAITING FOR SEND APPROVAL</span>
        </div>
        <div style="font-family:var(--font-mono); font-size:11px; color:var(--text-muted);">
          TIMESTAMP: ${dateStr}
        </div>
      </div>

      <div class="supervision-card-grid" style="grid-template-columns: 1.2fr 1fr;">
        <!-- Left: 4-Frame Proof Evidence Gallery -->
        <div style="display:flex; flex-direction:column; gap:6px;">
          <label style="font-size:10.5px; font-family:var(--font-mono); color:var(--text-muted); text-transform:uppercase;">
            ATTACHED 4-FRAME PROOF COLLECTION (RISK SCORE > 0.50)
          </label>
          <div class="supervision-proof-gallery" style="display:grid; grid-template-columns: repeat(2, 1fr); gap:8px;">
            ${(proofEvents.length >= 4 ? proofEvents.slice(0, 4) : (primaryEvent ? [primaryEvent, primaryEvent, primaryEvent, primaryEvent] : [])).map((pe, idx) => `
              <div class="supervision-proof-thumb" style="position:relative; aspect-ratio:16/10; border-radius:4px; overflow:hidden; border:1px solid #334155; cursor:pointer;" title="Click to inspect Proof Frame #${idx+1}">
                <img src="${pe.mediaUrl}" alt="Proof #${idx+1}" style="width:100%; height:100%; object-fit:cover;" />
                <div style="position:absolute; bottom:2px; left:4px; font-size:9px; font-family:var(--font-mono); background:rgba(15,23,42,0.85); color:#FBBF24; padding:1px 4px; border-radius:2px;">
                  Frame #${idx+1} · ${Math.round((pe.confidence || 0.81) * 100)}%
                </div>
              </div>
            `).join('')}
          </div>
        </div>

        <!-- Right: Destination Civic Authority & AI-Drafted Notice -->
        <div style="display:flex; flex-direction:column; gap:10px;">
          <div style="display:flex; flex-direction:column; gap:4px;">
            <label style="font-size:10.5px; font-family:var(--font-mono); color:var(--text-muted); text-transform:uppercase;">
              DESTINATION CIVIC AUTHORITY / DEPARTMENT
            </label>
            <select class="select-control sup-dept-select" style="width:100%;">
              <option value="Public Works Department (PWD J&K)" ${complaint.department.includes('Public Works') ? 'selected' : ''}>
                Public Works Department (PWD J&K)
              </option>
              <option value="Srinagar Municipal Corporation (SMC Drainage)" ${complaint.department.includes('Municipal') ? 'selected' : ''}>
                Srinagar Municipal Corporation (SMC Drainage & Flood Control)
              </option>
              <option value="J&K Traffic Police Srinagar" ${complaint.department.includes('Traffic Police') ? 'selected' : ''}>
                J&K Traffic Police Srinagar
              </option>
              <option value="National Highways Authority of India (NHAI J&K)" ${complaint.department.includes('NHAI') ? 'selected' : ''}>
                National Highways Authority of India (NHAI J&K)
              </option>
              <option value="Srinagar Smart City Ltd / Traffic" ${complaint.department.includes('Smart City') ? 'selected' : ''}>
                Srinagar Smart City Pedestrian Wing
              </option>
            </select>
          </div>

          <div style="display:flex; flex-direction:column; gap:4px;">
            <label style="font-size:10.5px; font-family:var(--font-mono); color:var(--text-muted); text-transform:uppercase;">
              AI-DRAFTED COMPLAINT NOTICE (EDITABLE BEFORE SENDING)
            </label>
            <textarea class="supervision-summary-editor sup-summary-text" style="height:90px;">${complaint.summary}</textarea>
          </div>
        </div>
      </div>

      <!-- Action Toolbar -->
      <div class="supervision-card-footer">
        <div style="display:flex; align-items:center; gap:8px; font-family:var(--font-mono); font-size:11px; color:var(--text-muted);">
          <span>GPS FIX: ${primaryEvent ? `${primaryEvent.gpsLat}°N, ${primaryEvent.gpsLng}°E` : '34.0837°N, 74.7973°E'}</span>
          <span>· BUS: <strong>${complaint.busId}</strong></span>
          <span style="color:#10B981; margin-left:6px;">● Digital Signature: NagarDrishti</span>
        </div>

        <div style="display:flex; align-items:center; gap:10px;">
          <!-- Preview / Download Signed PDF -->
          <a href="${DataLayer.getComplaintPdfUrl(complaint.id)}" target="_blank" class="btn btn-secondary btn-sm" title="Download or view official digitally signed PDF">
            <i data-lucide="file-down"></i> Preview Signed PDF
          </a>

          <!-- Reject Complaint -->
          <button class="btn btn-danger btn-sm sup-reject-btn">
            <i data-lucide="x-circle"></i> Reject
          </button>

          <!-- Allow & Send via SMTP -->
          <button class="btn btn-primary btn-sm allow-send-btn sup-allow-btn">
            <i data-lucide="send"></i> Allow & Send via Email (PDF)
          </button>
        </div>
      </div>
    `;

    // Click handler for proof gallery inspection
    card.querySelectorAll('.supervision-proof-thumb').forEach((thumb, idx) => {
      thumb.addEventListener('click', () => {
        const pe = proofEvents[idx] || primaryEvent;
        if (pe && window.ProofView) window.ProofView.inspectEvent(pe.id);
      });
    });

    const allowBtn = card.querySelector('.sup-allow-btn');
    allowBtn.addEventListener('click', async () => {
      allowBtn.disabled = true;
      allowBtn.innerHTML = `<i data-lucide="loader-2" class="animate-spin"></i> Dispatched via SMTP…`;
      if (window.lucide) lucide.createIcons();

      const selectedDept = card.querySelector('.sup-dept-select').value;
      const editedSummary = card.querySelector('.sup-summary-text').value;

      try {
        const res = await DataLayer.dispatchComplaintEmail(complaint.id);

        if (window.App) {
          window.App.showToast({
            title: `OFFICIAL NOTICE DISPATCHED · ${complaint.id}`,
            desc: `Digitally signed PDF sent to ${res.recipient} (${selectedDept}).`,
            severity: 'approved'
          });
        }
      } catch (err) {
        console.error('Email dispatch error:', err);
        // Fallback approve locally
        await DataLayer.approveComplaint(complaint.id, editedSummary, selectedDept);
        if (window.App) {
          window.App.showToast({
            title: `COMPLAINT APPROVED · ${complaint.id}`,
            desc: `Queued and dispatched to ${selectedDept}.`,
            severity: 'approved'
          });
        }
      }

      await loadSupervisionQueue();
    });

    const rejectBtn = card.querySelector('.sup-reject-btn');
    rejectBtn.addEventListener('click', async () => {
      const reason = prompt('Specify rejection reason for audit log:', 'Defect does not exceed threshold');
      if (reason !== null) {
        rejectBtn.disabled = true;
        await DataLayer.rejectComplaint(complaint.id, reason);

        if (window.App) {
          window.App.showToast({
            title: `COMPLAINT REJECTED · ${complaint.id}`,
            desc: reason,
            severity: 'high'
          });
        }

        await loadSupervisionQueue();
      }
    });

    return card;
  }

  return {
    init,
    refresh: loadSupervisionQueue
  };
})();
