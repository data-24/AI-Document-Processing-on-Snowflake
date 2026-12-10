"""
Generates the three test documents for the AI_PARSE_DOCUMENT POC.
All companies, people and numbers are invented.

  1. scanned_invoice_hi_en.pdf : bilingual Hindi/English GST invoice, rasterised with
                                  noise, blur and skew so it reads like a bad office scan
                                  (exercises OCR mode, Hindi support and table recovery)
  2. quarterly_report.pdf       : 3 pages - two-column prose, a page of charts + a table,
                                  a page with an architecture diagram
                                  (exercises LAYOUT, extract_images, AGENTIC, FL_FILTER_PAGES)
  3. receipt_photo.jpg          : phone-photo style receipt, uneven light and perspective
                                  (exercises image-file input, billed as one page)
"""
import io, os, random
import numpy as np
from PIL import Image, ImageDraw, ImageFont, ImageFilter
import matplotlib
matplotlib.use("Agg")
import matplotlib.pyplot as plt
from reportlab.lib.pagesizes import A4
from reportlab.lib.units import mm
from reportlab.lib.utils import ImageReader
from reportlab.pdfgen import canvas
from reportlab.platypus import Frame, Paragraph, Table, TableStyle
from reportlab.lib.styles import getSampleStyleSheet
from reportlab.lib import colors

OUT = os.path.join(os.path.dirname(__file__), "..", "sample_docs", "demo"); os.makedirs(OUT, exist_ok=True)
os.makedirs(OUT, exist_ok=True)
GF = "/usr/share/fonts/truetype/google-fonts/"
F_REG, F_BOLD = GF + "Poppins-Regular.ttf", GF + "Poppins-Bold.ttf"  # Poppins has Devanagari
random.seed(7); np.random.seed(7)


def font(size, bold=False):
    return ImageFont.truetype(F_BOLD if bold else F_REG, size, layout_engine=ImageFont.Layout.RAQM)


# --------------------------------------------------------------------------- 1. scanned invoice
def scanned_invoice():
    W, H = 2480, 3508  # A4 at 300 DPI
    img = Image.new("L", (W, H), 250)
    d = ImageDraw.Draw(img)
    y = 160
    d.text((160, y), "श्री गणेश ट्रेडर्स  /  SHREE GANESH TRADERS", font=font(70, True), fill=20); y += 120
    d.text((160, y), "प्लॉट 14, औद्योगिक क्षेत्र, खुर्जा, बुलंदशहर (उ.प्र.) 203131", font=font(42), fill=30); y += 70
    d.text((160, y), "GSTIN: 09ABCDE1234F1Z5    Phone: 98765 43210", font=font(42), fill=30); y += 120
    d.text((160, y), "कर बीजक  /  TAX INVOICE", font=font(64, True), fill=10); y += 120
    d.text((160, y), "बीजक संख्या / Invoice No:  SGT/2026-27/0418", font=font(44), fill=25)
    d.text((1450, y), "दिनांक / Date:  18-11-2026", font=font(44), fill=25); y += 75
    d.text((160, y), "क्रेता / Buyer:  हरित कृषि सेवा केंद्र, गाज़ियाबाद", font=font(44), fill=25); y += 75
    d.text((160, y), "Buyer GSTIN: 09PQRSX9876K1Z2      Place of Supply: Uttar Pradesh (09)", font=font(40), fill=25); y += 120

    cols = [160, 300, 1150, 1450, 1650, 1900, 2320]
    heads = ["क्र.", "विवरण / Description", "HSN", "मात्रा", "दर (₹)", "राशि (₹)"]
    rows = [
        ["1", "सिरेमिक इंसुलेटर / Ceramic insulator 11kV", "8546", "120", "385.00", "46,200.00"],
        ["2", "पॉटरी फूलदान / Pottery vase (glazed)", "6913", "60", "540.00", "32,400.00"],
        ["3", "ड्रिप सिंचाई किट / Drip irrigation kit", "8424", "8", "6,250.00", "50,000.00"],
        ["4", "जैविक खाद 50kg / Organic manure bag", "3101", "40", "720.00", "28,800.00"],
    ]
    rh = 95
    d.rectangle([cols[0], y, cols[-1], y + rh * (len(rows) + 1)], outline=0, width=4)
    for c in cols[1:-1]:
        d.line([c, y, c, y + rh * (len(rows) + 1)], fill=0, width=3)
    for i, h in enumerate(heads):
        d.text((cols[i] + 18, y + 22), h, font=font(38, True), fill=0)
    for r, row in enumerate(rows, start=1):
        d.line([cols[0], y + rh * r, cols[-1], y + rh * r], fill=0, width=3)
        for i, v in enumerate(row):
            d.text((cols[i] + 18, y + rh * r + 24), v, font=font(34), fill=10)
    y += rh * (len(rows) + 1) + 60
    for label, val in [("कर योग्य राशि / Taxable value", "1,57,400.00"),
                       ("CGST @ 9%", "14,166.00"), ("SGST @ 9%", "14,166.00"),
                       ("कुल देय / Grand Total", "1,85,732.00")]:
        d.text((1150, y), label, font=font(42, "Total" in label), fill=10)
        d.text((1950, y), "₹ " + val, font=font(42, "Total" in label), fill=10); y += 70
    y += 30
    d.text((160, y), "शब्दों में: एक लाख पचासी हज़ार सात सौ बत्तीस रुपये मात्र", font=font(40), fill=20); y += 160
    d.text((1700, y), "अधिकृत हस्ताक्षरकर्ता", font=font(38), fill=30)
    d.line([1650, y - 20, 2250, y - 20], fill=40, width=3)

    # --- make it look like a poor scan
    img = img.rotate(1.3, resample=Image.BICUBIC, fillcolor=235, expand=False)
    arr = np.array(img).astype(np.float32)
    arr += np.random.normal(0, 14, arr.shape)                       # sensor noise
    grad = np.linspace(0, 30, W)[None, :]                           # uneven exposure
    arr -= grad
    for _ in range(2500):                                           # dust specks
        x, yy = np.random.randint(0, W), np.random.randint(0, H)
        arr[yy:yy + 3, x:x + 3] = np.random.randint(40, 140)
    img = Image.fromarray(np.clip(arr, 0, 255).astype(np.uint8)).filter(ImageFilter.GaussianBlur(1.1))
    img = img.resize((W // 2, H // 2)).resize((W, H))               # resolution loss (~150 DPI)
    buf = io.BytesIO(); img.save(buf, "JPEG", quality=45); buf.seek(0)

    c = canvas.Canvas(os.path.join(OUT, "scanned_invoice_hi_en.pdf"), pagesize=A4)
    c.drawImage(ImageReader(buf), 0, 0, *A4); c.showPage(); c.save()


# --------------------------------------------------------------------------- 2. quarterly report
def chart_png(kind):
    fig, ax = plt.subplots(figsize=(6, 3.4), dpi=200)
    if kind == "bar":
        regions = ["North", "West", "South", "East"]
        q2, q3 = [42.5, 38.1, 29.4, 17.8], [47.9, 36.2, 34.6, 21.3]
        x = np.arange(4)
        ax.bar(x - 0.2, q2, 0.4, label="Q2 FY27", color="#9bb7d4")
        ax.bar(x + 0.2, q3, 0.4, label="Q3 FY27", color="#1f4e79")
        ax.set_xticks(x, regions); ax.set_ylabel("Revenue (INR crore)")
        ax.set_title("Revenue by region, Q2 vs Q3 FY27"); ax.legend()
        for i, v in enumerate(q3):
            ax.text(i + 0.2, v + 0.6, f"{v}", ha="center", fontsize=8)
    else:
        months = ["Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]
        ax.plot(months, [3.1, 2.9, 2.6, 2.2, 1.9, 1.7], marker="o", label="Claim rejection rate %", color="#c0392b")
        ax.plot(months, [6.8, 6.1, 5.2, 4.4, 3.9, 3.5], marker="s", label="Avg processing time (days)", color="#1f4e79")
        ax.set_title("Claims operations trend, H2 2026"); ax.legend(fontsize=8); ax.grid(alpha=.3)
    fig.tight_layout(); b = io.BytesIO(); fig.savefig(b, format="png"); plt.close(fig); b.seek(0)
    return b


def diagram_png():
    fig, ax = plt.subplots(figsize=(7, 3), dpi=200); ax.axis("off")
    boxes = [("S3 /\nSharePoint", .06), ("Snowflake\nStage", .27), ("AI_PARSE_\nDOCUMENT", .48),
             ("AI_EXTRACT\n+ chunks", .69), ("Cortex Search\n/ Agent", .90)]
    for t, x in boxes:
        ax.add_patch(plt.Rectangle((x - .085, .35), .17, .3, fc="#e8f0f8", ec="#1f4e79", lw=1.5))
        ax.text(x, .5, t, ha="center", va="center", fontsize=8.5)
    for (_, a), (_, b) in zip(boxes, boxes[1:]):
        ax.annotate("", (b - .085, .5), (a + .085, .5), arrowprops=dict(arrowstyle="->", lw=1.4))
    ax.text(.5, .12, "Figure 3: Document intelligence flow", ha="center", fontsize=9, style="italic")
    b = io.BytesIO(); fig.savefig(b, format="png", bbox_inches="tight"); plt.close(fig); b.seek(0)
    return b


def quarterly_report():
    ss = getSampleStyleSheet(); body = ss["BodyText"]; body.fontSize = 9.5; body.leading = 13
    h = ss["Heading2"]
    path = os.path.join(OUT, "quarterly_report.pdf")
    c = canvas.Canvas(path, pagesize=A4); W, H = A4

    # page 1: title + two columns
    c.setFont("Helvetica-Bold", 18); c.drawString(20 * mm, H - 25 * mm, "Meridian Agro Insurance Ltd.")
    c.setFont("Helvetica", 11); c.drawString(20 * mm, H - 32 * mm, "Q3 FY27 Operations Review  |  Internal  |  November 2026")
    left = [Paragraph("1. Executive summary", h),
            Paragraph("Revenue grew 9.5% quarter on quarter to INR 140.0 crore, led by the North region, "
                      "where the crop-cover bundle sold through cooperative banks gained traction. Claims "
                      "processing time fell from 5.2 to 3.5 days after the scanned-claim intake moved to an "
                      "automated pipeline in September.", body),
            Paragraph("2. Regional performance", h),
            Paragraph("North and South grew fastest. West declined 5% because two broker contracts lapsed in "
                      "August; renewal talks resume in January. East remains the smallest region but posted "
                      "the highest growth rate at 19.7%.", body)]
    right = [Paragraph("3. Claims operations", h),
             Paragraph("Rejection rate dropped to 1.7% in December, the lowest on record. Most rejections now "
                       "come from illegible land-record copies rather than missing fields. The team recommends "
                       "a re-scan request flow at the village-agent level.", body),
             Paragraph("4. Risks", h),
             Paragraph("Monsoon variability for the rabi season, reinsurance renewal pricing in April, and "
                       "dependence on two cooperative-bank partners for 38% of new policies.", body)]
    Frame(20 * mm, 40 * mm, 82 * mm, H - 80 * mm, showBoundary=0).addFromList(left, c)
    Frame(108 * mm, 40 * mm, 82 * mm, H - 80 * mm, showBoundary=0).addFromList(right, c)
    c.setFont("Helvetica", 8); c.drawString(20 * mm, 15 * mm, "Page 1"); c.showPage()

    # page 2: two charts + table
    c.setFont("Helvetica-Bold", 14); c.drawString(20 * mm, H - 22 * mm, "5. Performance in charts")
    c.drawImage(ImageReader(chart_png("bar")), 20 * mm, H - 120 * mm, 170 * mm, 95 * mm)
    c.drawImage(ImageReader(chart_png("line")), 20 * mm, H - 220 * mm, 170 * mm, 95 * mm)
    data = [["Region", "Q2 FY27 (INR cr)", "Q3 FY27 (INR cr)", "QoQ %"],
            ["North", "42.5", "47.9", "12.7"], ["West", "38.1", "36.2", "-5.0"],
            ["South", "29.4", "34.6", "17.7"], ["East", "17.8", "21.3", "19.7"],
            ["Total", "127.8", "140.0", "9.5"]]
    t = Table(data, colWidths=[35 * mm] * 4)
    t.setStyle(TableStyle([("GRID", (0, 0), (-1, -1), .5, colors.grey),
                           ("BACKGROUND", (0, 0), (-1, 0), colors.HexColor("#1f4e79")),
                           ("TEXTCOLOR", (0, 0), (-1, 0), colors.white),
                           ("FONTNAME", (0, -1), (-1, -1), "Helvetica-Bold"), ("FONTSIZE", (0, 0), (-1, -1), 9)]))
    t.wrapOn(c, W, H); t.drawOn(c, 20 * mm, 22 * mm)
    c.setFont("Helvetica", 8); c.drawString(20 * mm, 12 * mm, "Page 2"); c.showPage()

    # page 3: diagram
    c.setFont("Helvetica-Bold", 14); c.drawString(20 * mm, H - 22 * mm, "6. Target architecture for claim intake")
    c.drawImage(ImageReader(diagram_png()), 15 * mm, H - 110 * mm, 180 * mm, 80 * mm)
    p = Paragraph("Scanned claim forms land in object storage, are parsed in place, key fields are extracted "
                  "into the claims table, and the full text is chunked into a Cortex Search service that the "
                  "claims-assistant agent queries.", body)
    Frame(20 * mm, H - 160 * mm, 170 * mm, 40 * mm).addFromList([p], c)
    c.setFont("Helvetica", 8); c.drawString(20 * mm, 15 * mm, "Page 3"); c.showPage(); c.save()


# --------------------------------------------------------------------------- 3. receipt photo
def receipt_photo():
    w, h = 900, 1500
    r = Image.new("L", (w, h), 245); d = ImageDraw.Draw(r); y = 60
    for line, sz, b in [("CHAI POINT CAFE", 54, True), ("Sector 62, Noida", 32, False),
                        ("GSTIN 09LMNOP4321Q1Z8", 30, False), ("-" * 34, 32, False),
                        ("Masala Chai x2        120.00", 34, False), ("Veg Sandwich x1      160.00", 34, False),
                        ("Samosa x3              90.00", 34, False), ("-" * 34, 32, False),
                        ("Subtotal              370.00", 34, False), ("CGST 2.5%               9.25", 34, False),
                        ("SGST 2.5%               9.25", 34, False), ("TOTAL     Rs 388.50", 46, True),
                        ("Paid: UPI   24-11-2026 09:14", 32, False), ("Thank you! Visit again", 32, False)]:
        d.text((60, y), line, font=font(sz, b), fill=15); y += sz + 40
    bg = Image.new("L", (1400, 1900), 90)
    r = r.rotate(-4, expand=True, fillcolor=90)
    bg.paste(r, (230, 150))
    arr = np.array(bg).astype(np.float32)
    yy, xx = np.mgrid[0:arr.shape[0], 0:arr.shape[1]]
    arr *= 0.65 + 0.45 * np.exp(-(((xx - 500) / 700) ** 2 + ((yy - 600) / 900) ** 2))   # flash hotspot / shadow
    arr += np.random.normal(0, 8, arr.shape)
    img = Image.fromarray(np.clip(arr, 0, 255).astype(np.uint8)).filter(ImageFilter.GaussianBlur(1.4)).convert("RGB")
    img.save(os.path.join(OUT, "receipt_photo.jpg"), quality=60)


if __name__ == "__main__":
    scanned_invoice(); quarterly_report(); receipt_photo()
    print("written to", os.path.abspath(OUT)); print(os.listdir(OUT))
