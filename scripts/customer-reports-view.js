/**
 * Customer-submitted pothole reports for human review.
 */
const CustomerReportsView = window.CustomerReportsView = (() => {
  let pane;
  let isRefreshing = false;

  async function init(viewPane) {
    pane = viewPane;
    render();
    await refresh();
    setInterval(() => {
      if (pane.classList.contains('active')) refresh();
    }, 5000);
  }

  function render() {
    pane.innerHTML = `
      <div class="view-header">
        <div class="view-title-group">
          <h2><i data-lucide="file-check-2" style="color:var(--gold-light);width:18px;height:18px;"></i> Customer Reports</h2>
          <div class="view-desc">ON-DEVICE AI PROOFS · HUMAN REVIEW · COMPLAINTS FILED ONLY AFTER VALIDATION</div>
        </div>
        <button id="customer-reports-refresh" class="btn btn-secondary btn-sm" type="button">
          <i data-lucide="refresh-cw"></i> Refresh
        </button>
      </div>
      <div class="view-content customer-reports-content">
        <section class="customer-reports-results">
          <div class="customer-reports-results-heading">
            <h3>Submitted reports</h3>
            <span id="customer-reports-count"></span>
          </div>
          <div id="customer-reports-list" class="customer-reports-list" aria-live="polite"></div>
        </section>
      </div>
    `;

    pane.querySelector('#customer-reports-refresh').addEventListener('click', refresh);
    if (window.lucide) lucide.createIcons();
  }

  async function refresh() {
    const list = pane?.querySelector('#customer-reports-list');
    if (!list || isRefreshing) return;
    isRefreshing = true;
    list.replaceChildren(makeMessage('Loading customer reports…'));

    try {
      const reports = await DataLayer.getCustomerReports();
      list.replaceChildren();
      pane.querySelector('#customer-reports-count').textContent =
        `${reports.length} ${reports.length === 1 ? 'REPORT' : 'REPORTS'}`;
      if (reports.length === 0) {
        list.append(makeMessage('No customer reports submitted yet.'));
        return;
      }
      reports.forEach(report => list.append(renderReport(report)));
    } catch (error) {
      list.replaceChildren(makeMessage(error.message || 'Could not load customer reports.'));
    } finally {
      isRefreshing = false;
    }
  }

  function renderReport(report) {
    const card = document.createElement('article');
    card.className = 'customer-report-card';

    const top = document.createElement('div');
    top.className = 'customer-report-card-top';
    const identity = document.createElement('div');
    const title = document.createElement('h4');
    title.textContent = report.customer_name || 'Customer report';
    const metadata = document.createElement('p');
    metadata.textContent = `${report.id} · ${formatDate(report.created_at)}`;
    identity.append(title, metadata);
    const badge = document.createElement('span');
    badge.className = `customer-report-status status-${report.status || 'pending_review'}`;
    badge.textContent = statusLabel(report.status);
    top.append(identity, badge);
    card.append(top);

    const details = document.createElement('div');
    details.className = 'customer-report-details';
    details.append(
      makeDetail('Address', report.address || 'Not provided'),
      makeDetail('Comments', report.comments || 'No additional comments'),
      makeDetail(
        'On-device analysis',
        `${Number(report.detection_count) || 0} detections · ` +
          `${Number(report.frames_analyzed) || 0} frames · ` +
          `${(Number(report.max_confidence) * 100 || 0).toFixed(0)}% peak confidence`
      )
    );
    if (Number.isFinite(Number(report.lat)) && Number.isFinite(Number(report.lng))) {
      const location = makeDetail(
        'Pinned location',
        `${Number(report.lat).toFixed(5)}, ${Number(report.lng).toFixed(5)}`
      );
      const mapLink = document.createElement('a');
      mapLink.href = `https://maps.google.com/?q=${encodeURIComponent(`${report.lat},${report.lng}`)}`;
      mapLink.target = '_blank';
      mapLink.rel = 'noopener noreferrer';
      mapLink.textContent = 'Open map';
      location.append(mapLink);
      details.append(location);
    }
    card.append(details);

    const proofs = Array.isArray(report.proofs) ? report.proofs : [];
    if (proofs.length) {
      const proofGrid = document.createElement('div');
      proofGrid.className = 'customer-report-proofs';
      proofs.forEach(proof => {
        const link = document.createElement('a');
        link.href = new URL(proof.mediaUrl, DataLayer.BACKEND_URL).toString();
        link.target = '_blank';
        link.rel = 'noopener noreferrer';
        link.title = `${(Number(proof.confidence) * 100).toFixed(0)}% confidence at ${Number(proof.frame_second).toFixed(1)} seconds`;
        const image = document.createElement('img');
        image.src = link.href;
        image.alt = `Customer report proof, ${(Number(proof.confidence) * 100).toFixed(0)}% confidence`;
        image.loading = 'lazy';
        link.append(image);
        proofGrid.append(link);
      });
      card.append(proofGrid);
    }

    const actions = document.createElement('div');
    actions.className = 'customer-report-actions';
    if (report.status === 'pending_review') {
      actions.append(
        makeAction('Mark valid', 'btn-primary', button =>
          runAction(button, () => DataLayer.reviewCustomerReport(report.id, 'valid'))
        ),
        makeAction('Reject report', 'btn-secondary', button =>
          runAction(button, () => DataLayer.reviewCustomerReport(report.id, 'rejected'))
        )
      );
    } else if (report.status === 'validated') {
      actions.append(
        makeAction('File complaint & generate PDF', 'btn-primary', button =>
          runAction(button, () => DataLayer.fileCustomerReportComplaint(report.id))
        )
      );
    } else if (report.complaint_pdf_url) {
      const pdfLink = document.createElement('a');
      pdfLink.className = 'btn btn-secondary btn-sm';
      pdfLink.href = new URL(report.complaint_pdf_url, DataLayer.BACKEND_URL).toString();
      pdfLink.target = '_blank';
      pdfLink.rel = 'noopener noreferrer';
      pdfLink.textContent = 'View filed complaint PDF';
      actions.append(pdfLink);
    }
    if (actions.childElementCount) card.append(actions);
    return card;
  }

  function makeDetail(label, value) {
    const item = document.createElement('div');
    item.className = 'customer-report-detail';
    const caption = document.createElement('span');
    caption.textContent = label;
    const content = document.createElement('p');
    content.textContent = value;
    item.append(caption, content);
    return item;
  }

  function makeAction(label, style, onClick) {
    const button = document.createElement('button');
    button.className = `btn ${style} btn-sm`;
    button.type = 'button';
    button.textContent = label;
    button.addEventListener('click', () => onClick(button));
    return button;
  }

  async function runAction(button, action) {
    button.disabled = true;
    try {
      await action();
      await refresh();
    } catch (error) {
      button.disabled = false;
      const message = document.createElement('p');
      message.className = 'customer-report-action-error';
      message.textContent = error.message || 'Could not update this report.';
      button.closest('.customer-report-card').append(message);
    }
  }

  function statusLabel(status) {
    return {
      pending_review: 'PENDING REVIEW',
      validated: 'VALIDATED',
      rejected: 'REJECTED',
      complaint_filed: 'COMPLAINT FILED',
    }[status] || 'PENDING REVIEW';
  }

  function makeMessage(text) {
    const message = document.createElement('p');
    message.className = 'customer-report-empty';
    message.textContent = text;
    return message;
  }

  function formatDate(value) {
    const date = new Date(value);
    return Number.isNaN(date.getTime()) ? '' : date.toLocaleString();
  }

  return { init, refresh };
})();
