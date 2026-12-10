"""
Extra documents for the AI_EXTRACT POC (synthetic, fictional values).

  python make_extract_docs.py   ->  sample_docs/extract/
    long_contract_300p.pdf          300 pages; key facts on pages 1, 150 and 290 (1-based).
                                    Tests the 1,000-page AI_EXTRACT limit (old limit 125) and
                                    FL_FILTER_PAGES with AI_EXTRACT.
    purchase_order_multi_table.pdf  one page, two tables (ordered items vs delivered items).
                                    Tests steering table extraction with 'description'.
    extract_ground_truth.csv        expected answers
"""
import csv, os, random
from reportlab.lib import colors
from reportlab.lib.pagesizes import A4
from reportlab.lib.styles import getSampleStyleSheet
from reportlab.lib.units import mm
from reportlab.platypus import PageBreak, Paragraph, SimpleDocTemplate, Spacer, Table, TableStyle

HERE = os.path.dirname(os.path.abspath(__file__))
OUT = os.path.join(HERE, "..", "sample_docs", "extract"); os.makedirs(OUT, exist_ok=True)
GT_DIR = os.path.join(HERE, "..", "ground_truth"); os.makedirs(GT_DIR, exist_ok=True)
rng = random.Random(4242)
ss = getSampleStyleSheet()
GT = []
def gt(f, field, expected, note=""):
    GT.append({"file_name": f, "field": field, "expected": expected, "note": note})

WORDS = ("the parties agree that services shall be delivered in accordance with the schedule and any "
         "variation must be approved in writing by both parties before it takes effect under this agreement").split()
def filler(n):
    return " ".join(rng.choice(WORDS) for _ in range(n)).capitalize() + "."

# ---------------------------------------------------------------- long contract, 300 pages
f = "long_contract_300p.pdf"
facts = {1: ("Contract number", "MSA-2026-48213"), 150: ("Penalty per day of delay", "INR 12,500"),
         290: ("Governing law", "Courts of Lucknow, Uttar Pradesh")}
story = []
for p in range(1, 301):
    story.append(Paragraph(f"Master Services Agreement - Page {p} of 300", ss["Heading3"]))
    if p in facts:
        k, v = facts[p]
        story.append(Paragraph(f"<b>{k}:</b> {v}", ss["BodyText"]))
    for _ in range(6):
        story.append(Paragraph(filler(40), ss["BodyText"]))
    if p < 300:
        story.append(PageBreak())
SimpleDocTemplate(os.path.join(OUT, f), pagesize=A4, topMargin=18 * mm, bottomMargin=18 * mm).build(story)
gt(f, "contract_number", "MSA-2026-48213", "page 1")
gt(f, "penalty_per_day", "INR 12,500", "page 150")
gt(f, "governing_law", "Courts of Lucknow, Uttar Pradesh", "page 290")

# ---------------------------------------------------------------- purchase order with two tables
f = "purchase_order_multi_table.pdf"
ordered = [["Item", "Qty ordered", "Unit price (INR)"],
           ["Drip irrigation kit", "40", "6,250.00"], ["Sprayer pump 16L", "25", "2,150.00"],
           ["HDPE pipe 63mm (m)", "600", "118.00"], ["Tarpaulin 12x15 ft", "30", "1,380.00"]]
delivered = [["Item", "Qty delivered", "Delivery date"],
             ["Drip irrigation kit", "38", "14-10-2026"], ["Sprayer pump 16L", "25", "14-10-2026"],
             ["HDPE pipe 63mm (m)", "450", "21-10-2026"]]
style = TableStyle([("GRID", (0, 0), (-1, -1), .5, colors.grey), ("BACKGROUND", (0, 0), (-1, 0), colors.HexColor("#dde8f3"))])
story = [Paragraph("Purchase Order PO-2026-7741", ss["Title"]), Paragraph("Buyer: Green Fields FPO", ss["BodyText"]),
         Spacer(1, 8), Paragraph("Table A - Items ordered", ss["Heading3"]), Table(ordered, style=style),
         Spacer(1, 14), Paragraph("Table B - Items delivered so far", ss["Heading3"]), Table(delivered, style=style)]
SimpleDocTemplate(os.path.join(OUT, f), pagesize=A4).build(story)
gt(f, "po_number", "PO-2026-7741")
gt(f, "ordered_rows", "4", "Table A data rows")
gt(f, "delivered_rows", "3", "Table B data rows")
for r in ordered[1:]:
    gt(f, "ordered_item", f"{r[0]}|{r[1]}", "Table A item|qty")
for r in delivered[1:]:
    gt(f, "delivered_item", f"{r[0]}|{r[1]}", "Table B item|qty")

with open(os.path.join(GT_DIR, "extract_ground_truth.csv"), "w", newline="", encoding="utf-8") as fh:
    w = csv.DictWriter(fh, fieldnames=["file_name", "field", "expected", "note"]); w.writeheader(); w.writerows(GT)
print("wrote", len(GT), "checks to", GT_DIR)
