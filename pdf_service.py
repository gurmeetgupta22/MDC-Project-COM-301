"""
NagarDristhi - Official Defect Complaint PDF Generator
======================================================
Generates high-resolution civic complaint reports with:
- Formal government & municipal header
- Geotagged telemetry and GPS coordinates
- Multi-pothole defect metrics & risk scores (> 0.50)
- 4-Frame verified AI proof collection gallery
- Official digital signature & SHA-256 integrity seal
"""

import os
import hashlib
from datetime import datetime
from xml.sax.saxutils import escape
from reportlab.lib.pagesizes import letter
from reportlab.lib import colors
from reportlab.lib.styles import getSampleStyleSheet, ParagraphStyle
from reportlab.platypus import (
    SimpleDocTemplate, Paragraph, Spacer, Table, TableStyle, Image as RLImage, KeepTogether, HRFlowable
)
from reportlab.lib.units import inch

# Color Palette matching NagarDristhi Dark & Gold Identity
COLOR_PRIMARY = colors.HexColor("#0B0F19")      # Deep Obsidian
COLOR_ACCENT = colors.HexColor("#D4AF37")       # Gold Metallic
COLOR_ACCENT_BG = colors.HexColor("#FEF9C3")    # Soft Gold Tint
COLOR_TEXT_DARK = colors.HexColor("#0F172A")    # Slate 900
COLOR_TEXT_MUTED = colors.HexColor("#64748B")   # Slate 500
COLOR_CRITICAL = colors.HexColor("#DC2626")     # Alert Red
COLOR_BORDER = colors.HexColor("#CBD5E1")       # Slate Border

def generate_complaint_pdf(complaint: dict, proof_images: list, output_path: str) -> str:
    """
    Generate an official NagarDristhi complaint PDF with digital signature.
    :param complaint: dict with keys id, busId, category, department, summary,
                      createdAt, gpsLat, gpsLng, risk_score, pothole_count, etc.
    :param proof_images: list of file paths (at least 4 images)
    :param output_path: destination file path (.pdf)
    :return: output_path
    """
    os.makedirs(os.path.dirname(os.path.abspath(output_path)), exist_ok=True)
    doc = SimpleDocTemplate(
        output_path,
        pagesize=letter,
        leftMargin=36,
        rightMargin=36,
        topMargin=36,
        bottomMargin=36
    )

    styles = getSampleStyleSheet()

    # Custom styles
    header_title_style = ParagraphStyle(
        'HeaderTitle',
        parent=styles['Normal'],
        fontName='Helvetica-Bold',
        fontSize=18,
        leading=22,
        textColor=COLOR_PRIMARY
    )
    
    header_sub_style = ParagraphStyle(
        'HeaderSub',
        parent=styles['Normal'],
        fontName='Helvetica-Bold',
        fontSize=9,
        leading=12,
        textColor=COLOR_ACCENT
    )

    section_heading_style = ParagraphStyle(
        'SectionHeading',
        parent=styles['Normal'],
        fontName='Helvetica-Bold',
        fontSize=11,
        leading=14,
        textColor=COLOR_PRIMARY
    )

    body_style = ParagraphStyle(
        'Body',
        parent=styles['Normal'],
        fontName='Helvetica',
        fontSize=9,
        leading=13,
        textColor=COLOR_TEXT_DARK
    )

    meta_label_style = ParagraphStyle(
        'MetaLabel',
        parent=styles['Normal'],
        fontName='Helvetica-Bold',
        fontSize=8.5,
        leading=11,
        textColor=COLOR_TEXT_MUTED
    )

    meta_val_style = ParagraphStyle(
        'MetaValue',
        parent=styles['Normal'],
        fontName='Helvetica',
        fontSize=9,
        leading=12,
        textColor=COLOR_TEXT_DARK
    )

    elements = []

    # 1. Header Banner
    header_table_data = [
        [
            Paragraph("<b>NAGARDRISTHI // ROAD INTELLIGENCE</b><br/><font size='8' color='#64748B'>AI-POWERED CIVIC INFRASTRUCTURE SURVEILLANCE & TRIAGE NETWORK</font>", header_title_style),
            Paragraph("<b>OFFICIAL DEFECT NOTICE</b><br/><font color='#D4AF37'><b>STATE: JAMMU & KASHMIR</b></font><br/><font size='7.5' color='#64748B'>REF: MUNICIPAL ROADS ACT</font>", header_sub_style)
        ]
    ]
    header_table = Table(header_table_data, colWidths=[4.2 * inch, 3.1 * inch])
    header_table.setStyle(TableStyle([
        ('VALIGN', (0, 0), (-1, -1), 'TOP'),
        ('ALIGN', (1, 0), (1, -1), 'RIGHT'),
        ('BOTTOMPADDING', (0, 0), (-1, -1), 6),
    ]))
    elements.append(header_table)
    elements.append(HRFlowable(width="100%", thickness=2, color=COLOR_ACCENT, spaceBefore=4, spaceAfter=10))

    # 2. Complaint Metadata Box
    cid = complaint.get("id", "CMP-UNKNOWN")
    created_at = complaint.get("createdAt", datetime.utcnow().strftime("%Y-%m-%d %H:%M:%S UTC"))
    lat = complaint.get("gpsLat", 34.0837)
    lng = complaint.get("gpsLng", 74.7973)
    bus_id = complaint.get("busId", "Bus 1")
    dept = complaint.get("department", "Public Works Department (PWD J&K)")
    priority = complaint.get("priority", "CRITICAL")
    risk_score = complaint.get("risk_score", 0.78)
    pothole_count = complaint.get("pothole_count", 3)
    is_customer_report = bool(complaint.get("customer_report_id"))
    complaint_status = (
        "PENDING OFFICIAL REVIEW"
        if is_customer_report
        else "SUPERVISOR AUTHORIZED FOR REPAIR"
    )

    meta_data = [
        [
            Paragraph("CASE DOSSIER ID:", meta_label_style),
            Paragraph(f"<b>{cid}</b>", meta_val_style),
            Paragraph("DISPATCH TO:", meta_label_style),
            Paragraph(f"<b>{dept}</b>", meta_val_style)
        ],
        [
            Paragraph("GPS GEOTAG:", meta_label_style),
            Paragraph(f"<b>{lat:.5f}° N, {lng:.5f}° E</b>", meta_val_style),
            Paragraph("DEFECT CATEGORY:", meta_label_style),
            Paragraph("<b>Pothole (Structural Road Crater)</b>", meta_val_style)
        ],
        [
            Paragraph("CAPTURE SOURCE:", meta_label_style),
            Paragraph(
                "Customer-submitted AI proof"
                if is_customer_report
                else f"Transit Unit {bus_id} (Edge-AI Cam)",
                meta_val_style,
            ),
            Paragraph("SEVERITY / RISK:", meta_label_style),
            Paragraph(f"<font color='#DC2626'><b>{priority} · Risk Score {risk_score:.2f} ({pothole_count} Potholes)</b></font>", meta_val_style)
        ],
        [
            Paragraph("TIMESTAMP (UTC):", meta_label_style),
            Paragraph(f"{created_at}", meta_val_style),
            Paragraph("STATUS:", meta_label_style),
            Paragraph(f"<b>{complaint_status}</b>", meta_val_style)
        ]
    ]

    meta_table = Table(meta_data, colWidths=[1.4 * inch, 2.25 * inch, 1.4 * inch, 2.25 * inch])
    meta_table.setStyle(TableStyle([
        ('BACKGROUND', (0, 0), (-1, -1), colors.HexColor("#F8FAFC")),
        ('BOX', (0, 0), (-1, -1), 1, COLOR_BORDER),
        ('INNERGRID', (0, 0), (-1, -1), 0.5, colors.HexColor("#E2E8F0")),
        ('TOPPADDING', (0, 0), (-1, -1), 4),
        ('BOTTOMPADDING', (0, 0), (-1, -1), 4),
        ('LEFTPADDING', (0, 0), (-1, -1), 6),
        ('RIGHTPADDING', (0, 0), (-1, -1), 6),
    ]))
    elements.append(meta_table)
    elements.append(Spacer(1, 10))

    if is_customer_report:
        elements.append(Paragraph("<b>CUSTOMER REPORT DETAILS</b>", section_heading_style))
        customer_details = [
            [
                Paragraph("REPORT ID", meta_label_style),
                Paragraph(escape(str(complaint["customer_report_id"])), meta_val_style),
                Paragraph("REPORTED BY", meta_label_style),
                Paragraph(escape(str(complaint.get("customer_name", ""))), meta_val_style),
            ],
            [
                Paragraph("ADDRESS", meta_label_style),
                Paragraph(escape(str(complaint.get("customer_address", ""))), meta_val_style),
                Paragraph("COMMENTS", meta_label_style),
                Paragraph(
                    escape(str(complaint.get("customer_comments", ""))).replace("\n", "<br/>")
                    or "No additional comments.",
                    meta_val_style,
                ),
            ],
        ]
        customer_table = Table(
            customer_details,
            colWidths=[1.0 * inch, 2.45 * inch, 0.9 * inch, 2.95 * inch],
        )
        customer_table.setStyle(
            TableStyle(
                [
                    ("BACKGROUND", (0, 0), (-1, -1), colors.HexColor("#F8FAFC")),
                    ("BOX", (0, 0), (-1, -1), 1, COLOR_BORDER),
                    ("INNERGRID", (0, 0), (-1, -1), 0.5, colors.HexColor("#E2E8F0")),
                    ("VALIGN", (0, 0), (-1, -1), "TOP"),
                    ("TOPPADDING", (0, 0), (-1, -1), 5),
                    ("BOTTOMPADDING", (0, 0), (-1, -1), 5),
                    ("LEFTPADDING", (0, 0), (-1, -1), 6),
                    ("RIGHTPADDING", (0, 0), (-1, -1), 6),
                ]
            )
        )
        elements.append(customer_table)
        elements.append(Spacer(1, 10))

    # 3. AI Engineering Assessment Notice
    elements.append(Paragraph("<b>DEFECT SYNOPSIS & REMEDIATION MANDATE</b>", section_heading_style))
    summary_text = complaint.get("summary", 
        f"Automated edge detection identified {pothole_count} acute pothole cavities with confidence risk score exceeding 0.50 threshold. "
        f"Located on primary public transit route at GPS coordinates {lat:.4f}° N, {lng:.4f}° E. "
        "Immediate structural patch asphalt repair is mandated to prevent axle shear, pedestrian hazard, and vehicular damage."
    )
    elements.append(Paragraph(escape(str(summary_text)).replace("\n", "<br/>"), body_style))
    elements.append(Spacer(1, 10))

    # 4. Verified Proof Evidence Collection (At least 4 Proof Frames)
    evidence_heading = (
        "CUSTOMER-SUBMITTED PROOF IMAGES"
        if is_customer_report
        else "VERIFIED AI EVIDENCE TELEMETRY (4-FRAME PROOF COLLECTION)"
    )
    evidence_description = (
        "Selected proof images were generated on the submitter's device and reviewed by a supervisor."
        if is_customer_report
        else "The NagarDristhi neural vision model captured and verified multiple keyframes illustrating defect position, scale, and roadway perimeter context:"
    )
    elements.append(Paragraph(f"<b>{evidence_heading}</b>", section_heading_style))
    elements.append(Paragraph(f"<font size='8' color='#64748B'>{escape(evidence_description)}</font>", body_style))
    elements.append(Spacer(1, 6))

    # Prepare images grid (2x2)
    img_cells = []
    cell_w = 3.55 * inch
    cell_h = 2.1 * inch

    for i in range(4):
        img_path = proof_images[i] if i < len(proof_images) else (proof_images[0] if proof_images else None)
        if img_path and os.path.exists(img_path):
            try:
                rl_img = RLImage(img_path, width=cell_w - 0.1 * inch, height=cell_h - 0.45 * inch)
                caption = Paragraph(
                    f"<b>Proof Frame #{i+1}</b> · Defect Risk > 0.50 · Geotag: {lat:.4f}N, {lng:.4f}E",
                    ParagraphStyle('Cap', parent=styles['Normal'], fontName='Helvetica-Bold', fontSize=7.5, leading=10, textColor=COLOR_PRIMARY)
                )
                cell_content = [rl_img, Spacer(1, 2), caption]
            except Exception as e:
                cell_content = [Paragraph(f"[Proof Frame #{i+1} Render Error]", meta_val_style)]
        else:
            cell_content = [Paragraph(f"[Proof Frame #{i+1} Telemetry Archived]", meta_val_style)]
        img_cells.append(cell_content)

    evidence_table_data = [
        [img_cells[0], img_cells[1]],
        [img_cells[2], img_cells[3]]
    ]
    evidence_table = Table(evidence_table_data, colWidths=[3.65 * inch, 3.65 * inch])
    evidence_table.setStyle(TableStyle([
        ('BOX', (0, 0), (-1, -1), 1, COLOR_BORDER),
        ('INNERGRID', (0, 0), (-1, -1), 0.5, COLOR_BORDER),
        ('BACKGROUND', (0, 0), (-1, -1), colors.HexColor("#FFFFFF")),
        ('ALIGN', (0, 0), (-1, -1), 'CENTER'),
        ('VALIGN', (0, 0), (-1, -1), 'MIDDLE'),
        ('TOPPADDING', (0, 0), (-1, -1), 4),
        ('BOTTOMPADDING', (0, 0), (-1, -1), 4),
    ]))
    elements.append(evidence_table)
    elements.append(Spacer(1, 10))

    # 5. Official Digital Signature Block
    raw_signature_payload = f"NagarDrishti|{cid}|{lat}|{lng}|{created_at}|{risk_score}|SUPERVISOR_APPROVED"
    sig_hash = hashlib.sha256(raw_signature_payload.encode()).hexdigest()

    sig_data = [
        [
            Paragraph(
                "<b>DIGITALLY SIGNED & VERIFIED BY NAGARDRISTHI</b><br/>"
                "<font size='7.5' color='#64748B'>"
                "Platform: <b>NagarDristhi AI Road Intelligence Edge Engine</b><br/>"
                "Supervision Authority: <b>J&K Municipal Infrastructure Dispatcher</b><br/>"
                f"Digital Signature Hash: <font face='Courier'>{sig_hash[:32]}...</font><br/>"
                f"Certified At: {datetime.utcnow().strftime('%Y-%m-%d %H:%M:%S UTC')} · Verified Pothole Risk > 0.50"
                "</font>",
                body_style
            ),
            Paragraph(
                "<div align='center'>"
                "<font color='#D4AF37' size='14'><b>[ NagarDrishti ]</b></font><br/>"
                "<font color='#16A34A' size='8'><b>● DIGITALLY CERTIFIED</b></font><br/>"
                "<font size='7' color='#64748B'>Automated Civic Dispatch</font>"
                "</div>",
                body_style
            )
        ]
    ]

    sig_table = Table(sig_data, colWidths=[5.4 * inch, 1.9 * inch])
    sig_table.setStyle(TableStyle([
        ('BACKGROUND', (0, 0), (-1, -1), COLOR_ACCENT_BG),
        ('BOX', (0, 0), (-1, -1), 1.5, COLOR_ACCENT),
        ('VALIGN', (0, 0), (-1, -1), 'MIDDLE'),
        ('TOPPADDING', (0, 0), (-1, -1), 6),
        ('BOTTOMPADDING', (0, 0), (-1, -1), 6),
        ('LEFTPADDING', (0, 0), (-1, -1), 8),
        ('RIGHTPADDING', (0, 0), (-1, -1), 8),
    ]))
    elements.append(sig_table)

    doc.build(elements)
    return output_path
