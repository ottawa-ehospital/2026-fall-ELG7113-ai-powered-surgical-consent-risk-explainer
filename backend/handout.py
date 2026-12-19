"""
Builds the patient handout PDF from a clinician-APPROVED explanation.
Needs:  pip install reportlab
"""
import io
import re

from reportlab.lib import colors
from reportlab.lib.enums import TA_LEFT
from reportlab.lib.pagesizes import letter
from reportlab.lib.styles import ParagraphStyle
from reportlab.lib.units import inch
from reportlab.platypus import (HRFlowable, KeepTogether, ListFlowable, ListItem,
                                Paragraph, SimpleDocTemplate, Spacer)

BLUE = colors.HexColor("#1E4ED8")
INK = colors.HexColor("#0F172A")
MUTED = colors.HexColor("#64748B")
LINE = colors.HexColor("#E2E8F0")


def clean(text):
    """Make text safe for the built-in PDF fonts and for the Paragraph mini-markup."""
    text = (text or "").replace("’", "'").replace("‘", "'")
    text = text.replace("“", '"').replace("”", '"').replace("–", "-").replace("—", "-")
    text = text.encode("cp1252", "replace").decode("cp1252")
    return text.replace("&", "&amp;").replace("<", "&lt;").replace(">", "&gt;")


def build_pdf(d):
    """d is the dict the API returns for one approved explanation."""
    buf = io.BytesIO()
    doc = SimpleDocTemplate(
        buf, pagesize=letter, leftMargin=0.9 * inch, rightMargin=0.9 * inch,
        topMargin=0.8 * inch, bottomMargin=0.9 * inch,
        title=f"{d['procedure_name']} - patient handout", author="Consent Explainer",
    )
    title = ParagraphStyle("t", fontName="Times-Bold", fontSize=24, leading=28, textColor=INK, spaceAfter=6)
    meta = ParagraphStyle("m", fontName="Helvetica", fontSize=10, leading=14, textColor=MUTED)
    h = ParagraphStyle("h", fontName="Helvetica-Bold", fontSize=13.5, leading=17, textColor=BLUE,
                       spaceBefore=16, spaceAfter=4)
    body = ParagraphStyle("b", fontName="Times-Roman", fontSize=11.5, leading=16, textColor=INK, alignment=TA_LEFT)
    small = ParagraphStyle("s", fontName="Helvetica", fontSize=9, leading=12.5, textColor=MUTED)
    note = ParagraphStyle("n", fontName="Times-Italic", fontSize=11.5, leading=16, textColor=MUTED)

    story = [
        Paragraph(clean(d["procedure_name"]), title),
        Paragraph(f"Prepared for: {clean(d['profile'])}", meta),
        Paragraph(
            clean(d.get("review_line") or
                  f"Reviewed and approved by {d.get('reviewer') or ''} on "
                  f"{(d.get('reviewed_at') or '')[:10]}"), meta),
        Spacer(1, 8),
        HRFlowable(width="100%", thickness=0.8, color=LINE),
    ]

    used = set()
    for sec in d["sections"]:
        items = [i for i in sec["items"] if i["text"].strip()]
        if not items:
            continue
        numbered = sec["title"].lower().startswith("questions")
        flow = []
        for it in items:
            text = clean(it["text"])
            cites = [c for c in it.get("cites", [])]
            used.update(cites)
            if cites:
                text += ' <font name="Helvetica" size="8" color="#64748B">[' + ", ".join(map(str, cites)) + "]</font>"
            is_notice = re.search(r"not covered in the provided|no details in this patient|do not mention", it["text"], re.I)
            flow.append(ListItem(Paragraph(text, note if is_notice else body), spaceAfter=3))
        lst = ListFlowable(
            flow, bulletType="1" if numbered else "bullet", start=None if not numbered else 1,
            bulletFontName="Helvetica", bulletFontSize=9.5, bulletColor=BLUE,
            leftIndent=18, bulletDedent=14,
        )
        story.append(KeepTogether([Paragraph(clean(sec["title"]), h), lst]))

    srcs = [s for s in d["sources"] if s["id"] in used]
    if srcs:
        story += [Spacer(1, 14), HRFlowable(width="100%", thickness=0.8, color=LINE),
                  Paragraph("Sources used", h)]
        for s in srcs:
            story.append(Paragraph(f"[{s['id']}] {clean(s['source'])}", small))

    story += [
        Spacer(1, 18),
        Paragraph(
            clean(d.get("closing") or
                  "This handout was drafted by an AI system from the sources listed above and approved by a "
                  "clinician. It does not replace a conversation with your surgeon. Ask your surgeon about "
                  "anything that is unclear or that does not fit your situation."), small),
    ]

    def footer(canvas, doc_):
        canvas.saveState()
        canvas.setFont("Helvetica", 8.5)
        canvas.setFillColor(MUTED)
        canvas.drawString(0.9 * inch, 0.5 * inch, f"Case #{d['id']}")
        canvas.drawRightString(letter[0] - 0.9 * inch, 0.5 * inch, f"Page {doc_.page}")
        canvas.restoreState()

    doc.build(story, onFirstPage=footer, onLaterPages=footer)
    return buf.getvalue()
