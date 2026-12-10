"""
Edge-case test set for AI_PARSE_DOCUMENT.
Every file comes with machine-checkable ground truth in ground_truth/edge_ground_truth.csv:

  check_type   meaning
  ----------   -------------------------------------------------------------------------
  contains     normalised output text must contain `expected` (sentinel codes are random
               strings, so they can't be guessed; a hit means the text was really read)
  cer          character error rate of the whole output vs `expected` text
  image_count  number of images returned with extract_images
  billed_pages expected metadata.processedPageCount
  row_count    number of data rows recovered in Markdown tables (LAYOUT)

Usage:  python make_edge_docs.py            # all edge docs (~20 files)
        python make_edge_docs.py --big      # also a >100 MB PDF (not shipped in the zip)
"""
import csv, io, os, random, string, sys
import numpy as np
from PIL import Image, ImageDraw, ImageFont, ImageFilter
import matplotlib
matplotlib.use("Agg")
import matplotlib.pyplot as plt
from reportlab.lib.pagesizes import A4
from reportlab.lib.units import mm
from reportlab.lib.utils import ImageReader
from reportlab.pdfgen import canvas
from reportlab.pdfbase import pdfmetrics
from reportlab.pdfbase.ttfonts import TTFont
from reportlab.platypus import SimpleDocTemplate, LongTable, TableStyle, Paragraph, Spacer
from reportlab.lib.styles import getSampleStyleSheet
from reportlab.lib import colors

HERE = os.path.dirname(os.path.abspath(__file__))
FONTS = os.path.join(HERE, "fonts")
OUT = os.path.join(HERE, "..", "sample_docs", "edge")
GT_DIR = os.path.join(HERE, "..", "ground_truth"); os.makedirs(GT_DIR, exist_ok=True)
os.makedirs(OUT, exist_ok=True)
rng = random.Random(42); np.random.seed(42)
GT = []   # rows for edge_ground_truth.csv


def gt(file, check_id, check_type, expected, note=""):
    GT.append({"file_name": file, "check_id": check_id, "check_type": check_type,
               "expected": str(expected), "note": note})


SAFE = "ACDEFHJKMNPRTUVWXY34679"   # no look-alikes (0/O, 1/I/L, 5/S, 8/B, 2/Z, G/6)

def code(prefix):  # unguessable sentinel, e.g. FSH-QK7W3; prefixes are letters only for the same reason
    return f"{prefix}-" + "".join(rng.choice(SAFE) for _ in range(5))


def F(name, size, index=0):
    for p in (os.path.join(FONTS, name), name):
        if os.path.exists(p):
            return ImageFont.truetype(p, size, index=index, layout_engine=ImageFont.Layout.RAQM)
    raise FileNotFoundError(name)


CJK = next((p for p in ["/usr/share/fonts/opentype/noto/NotoSansCJK-Regular.ttc",
                        "/System/Library/Fonts/PingFang.ttc", "C:/Windows/Fonts/msyh.ttc"] if os.path.exists(p)), None)

for n in ["GreatVibes", "Fraktur", "Caveat", "NotoSans"]:
    pdfmetrics.registerFont(TTFont(n, os.path.join(FONTS, f"{n}.ttf")))


def page_from_image(c, img, quality=70):
    b = io.BytesIO(); img.convert("RGB").save(b, "JPEG", quality=quality); b.seek(0)
    c.drawImage(ImageReader(b), 0, 0, *A4); c.showPage()


def degrade(img, noise=10, blur=0.8, skew=0.0):
    img = img.convert("L")
    if skew:
        img = img.rotate(skew, resample=Image.BICUBIC, fillcolor=240)
    a = np.array(img).astype(np.float32) + np.random.normal(0, noise, img.size[::-1])
    return Image.fromarray(np.clip(a, 0, 255).astype(np.uint8)).filter(ImageFilter.GaussianBlur(blur))


def blank(w=1654, h=2339, color=255):  # A4 @ 200 DPI
    return Image.new("RGB", (w, h), (color,) * 3)


def small_chart(seed, title):
    r = random.Random(seed)
    fig, ax = plt.subplots(figsize=(4, 2.6), dpi=150)
    cats = ["A", "B", "C", "D"]; vals = [r.randint(10, 90) for _ in cats]
    ax.bar(cats, vals, color="#1f4e79"); ax.set_title(title, fontsize=9)
    for i, v in enumerate(vals):
        ax.text(i, v + 1, str(v), ha="center", fontsize=7)
    fig.tight_layout(); b = io.BytesIO(); fig.savefig(b, format="png"); plt.close(fig); b.seek(0)
    return b, vals


# ============================================================================ 1. DOCX
def make_docx():
    import docx
    from docx.shared import Inches
    f = "policy_document.docx"; d = docx.Document()
    s1 = code("DOCX"); d.add_heading("Crop Shield Policy Wording", 0)
    d.add_paragraph(f"Policy reference {s1}. This document sets out the cover, exclusions and the premium schedule.")
    d.add_heading("Premium schedule", 1)
    rows = [("Wheat", "1,850", "2.0%"), ("Mustard", "1,420", "2.5%"), ("Sugarcane", "3,960", "5.0%"), ("Potato", "2,780", "5.0%")]
    t = d.add_table(rows=1, cols=3); t.style = "Table Grid"
    for i, h in enumerate(["Crop", "Premium per acre (INR)", "Farmer share"]):
        t.rows[0].cells[i].text = h
    for r in rows:
        cells = t.add_row().cells
        for i, v in enumerate(r):
            cells[i].text = v
    d.add_heading("Claims trend", 1)
    b, vals = small_chart(1, "Claims by quarter")
    d.add_picture(b, width=Inches(4))
    s2 = code("DOCX"); d.add_paragraph(f"Exclusions apply as per clause 7. Annex code {s2}.")
    d.save(os.path.join(OUT, f))
    gt(f, "docx_sentinel_1", "contains", s1); gt(f, "docx_sentinel_2", "contains", s2)
    gt(f, "docx_table_cell", "contains", "Sugarcane 3,960", "table row survives")
    gt(f, "docx_image_count", "image_count", 1, "extract_images on Word")
    gt(f, "docx_chart_value", "contains", str(max(vals)), "AGENTIC should read chart value")


# ============================================================================ 2. PPTX
def make_pptx():
    from pptx import Presentation
    from pptx.util import Inches, Pt
    f = "product_deck.pptx"; p = Presentation(); p.slide_width, p.slide_height = Inches(13.33), Inches(7.5)
    s = [code("PPTX") for _ in range(3)]
    sl = p.slides.add_slide(p.slide_layouts[0]); sl.shapes.title.text = "Farm Credit Q3 Review"
    sl.placeholders[1].text = f"Board pack  |  {s[0]}"
    sl = p.slides.add_slide(p.slide_layouts[1]); sl.shapes.title.text = "Highlights"
    tf = sl.placeholders[1].text_frame
    for t in ["Disbursements up 14% QoQ", "NPA held at 2.1%", f"New districts onboarded: 6 ({s[1]})"]:
        tf.add_paragraph().text = t
    sl = p.slides.add_slide(p.slide_layouts[5]); sl.shapes.title.text = "Disbursement by district"
    b, vals = small_chart(2, "Disbursement (INR cr)")
    sl.shapes.add_picture(b, Inches(0.5), Inches(1.6), width=Inches(6))
    tb = sl.shapes.add_table(4, 2, Inches(7), Inches(1.8), Inches(5), Inches(2)).table
    for r, (a, v) in enumerate([("District", "Loans"), ("Bulandshahr", "1,204"), ("Aligarh", "987"), ("Meerut", s[2])]):
        tb.cell(r, 0).text, tb.cell(r, 1).text = a, v
    p.save(os.path.join(OUT, f))
    for i, x in enumerate(s):
        gt(f, f"pptx_sentinel_{i+1}", "contains", x)
    gt(f, "pptx_table_cell", "contains", "Bulandshahr 1,204")
    gt(f, "pptx_billed", "billed_pages", 3, "one page per slide")
    gt(f, "pptx_image_count", "image_count", 1, "docs list PDF/Word for image extraction; PPTX is a probe")


# ============================================================================ 3. HTML + TXT (billed per 3,000 chars)
LOREM = ("Village-level agents collect claim forms, photograph land records and upload them at the end of each day. "
         "Supervisors review flagged items the next morning. ")

def make_html_txt():
    f = "web_article.html"; s1, s2 = code("HTML"), code("HTML")
    body = "".join(f"<p>{LOREM}</p>\n" for _ in range(30))
    html = (f"<!doctype html><html><head><meta charset='utf-8'><title>Claims intake</title></head><body>"
            f"<h1>Claims intake guide</h1><p>Ref {s1}</p>\n{body}"
            f"<table><tr><th>Step</th><th>Owner</th></tr><tr><td>Upload</td><td>Agent</td></tr>"
            f"<tr><td>Review</td><td>Supervisor {s2}</td></tr></table></body></html>")
    open(os.path.join(OUT, f), "w", encoding="utf-8").write(html)
    n = len(html)
    gt(f, "html_sentinel_1", "contains", s1); gt(f, "html_sentinel_2", "contains", s2)
    gt(f, "html_billed", "billed_pages", -(-n // 3000), f"{n} raw chars incl. markup / 3000, rounded up; tests whether markup counts")

    f = "meeting_notes.txt"; s3 = code("TXT")
    txt = f"Meeting notes {s3}\n\n" + "\n".join(LOREM for _ in range(48))
    open(os.path.join(OUT, f), "w", encoding="utf-8").write(txt)
    gt(f, "txt_sentinel", "contains", s3)
    gt(f, "txt_billed", "billed_pages", -(-len(txt) // 3000), f"{len(txt)} chars / 3000, rounded up")


# ============================================================================ 4. Image formats + multi-frame TIFF
def make_images():
    src = os.path.join(HERE, "..", "sample_docs", "receipt_photo.jpg")
    im = Image.open(src)
    im.save(os.path.join(OUT, "receipt_photo.png"))
    im.convert("L").save(os.path.join(OUT, "receipt_scan.tiff"), compression="tiff_lzw")
    for f in ["receipt_photo.png", "receipt_scan.tiff"]:
        gt(f, f"{f}_total", "contains", "388.50"); gt(f, f"{f}_billed", "billed_pages", 1)

    f = "multipage_scan.tiff"; frames, s = [], [code("TIF") for _ in range(3)]
    for i, x in enumerate(s):
        p = blank(1240, 1754); d = ImageDraw.Draw(p)
        d.text((120, 200), f"Frame {i+1} of 3", font=F("NotoSans.ttf", 60), fill=0)
        d.text((120, 320), f"Reference {x}", font=F("NotoSans.ttf", 60), fill=0)
        frames.append(p.convert("L"))
    frames[0].save(os.path.join(OUT, f), save_all=True, append_images=frames[1:], compression="tiff_lzw")
    for i, x in enumerate(s):
        gt(f, f"tiff_frame_{i+1}", "contains", x, "are frames 2-3 read, or only frame 1?")
    gt(f, "tiff_billed", "billed_pages", 1, "docs: each image file = 1 page; does a 3-frame TIFF bill 1 or 3?")


# ============================================================================ 5. Handwriting (English + Hindi)
def make_handwriting():
    f = "handwritten_claim_form.png"
    img = blank(); d = ImageDraw.Draw(img); y = 140
    d.text((120, y), "CROP LOSS CLAIM FORM  /  फसल हानि दावा प्रपत्र", font=F("Poppins-Bold.ttf", 54), fill=0); y += 160
    fields = [("hw_name", "Farmer name", "Ramesh Chand Sharma", "Caveat.ttf"),
              ("hw_village", "Village", "Jahangirabad", "Caveat.ttf"),
              ("hw_khasra", "Khasra number", "412/7", "Caveat.ttf"),
              ("hw_area", "Area affected (acres)", "3.5", "Caveat.ttf"),
              ("hw_crop", "Crop", "Mustard", "Caveat.ttf"),
              ("hw_date", "Date of loss", "02/11/2026", "Caveat.ttf"),
              ("hw_mobile", "Mobile", "9811 204 337", "Caveat.ttf"),
              ("hw_cause_hindi", "कारण / Cause", "ओलावृष्टि से फसल नष्ट", "Kalam.ttf")]
    for _id, label, val, fnt in fields:
        d.text((120, y), label + ":", font=F("Poppins-Regular.ttf", 40), fill=40)
        x = 760
        for ch in val:                                   # per-character jitter = "handwriting"
            if fnt == "Kalam.ttf":
                break
            g = Image.new("L", (90, 120), 0); ImageDraw.Draw(g).text((10, 10), ch, font=F(fnt, 74), fill=255)
            g = g.rotate(rng.uniform(-7, 7), resample=Image.BICUBIC)
            img.paste((20, 30, 120), (x, y - 20 + rng.randint(-6, 6)), g)
            x += int(F(fnt, 74).getlength(ch)) + rng.randint(-2, 3)
        if fnt == "Kalam.ttf":
            d.text((760, y - 15), val, font=F(fnt, 64), fill=(20, 30, 120))
        d.line([750, y + 60, 1550, y + 60], fill=150, width=2); y += 150
    degrade(img, noise=6, blur=0.6, skew=0.7).save(os.path.join(OUT, f))
    for _id, label, val, _ in fields:
        gt(f, _id, "contains", val, "handwritten value: " + label)


# ============================================================================ 6. Image count limits
def make_image_limit_docs():
    f = "sixty_images.pdf"; c = canvas.Canvas(os.path.join(OUT, f), pagesize=A4)
    for page in range(3):
        c.setFont("Helvetica-Bold", 12); c.drawString(20 * mm, 285 * mm, f"Inspection photos, sheet {page+1}")
        for k in range(20):
            n = page * 20 + k + 1
            im = Image.new("RGB", (120, 90), tuple(rng.randint(60, 220) for _ in range(3)))
            ImageDraw.Draw(im).text((10, 25), f"#{n}", font=F("NotoSans.ttf", 34), fill=(0, 0, 0))
            b = io.BytesIO(); im.save(b, "PNG"); b.seek(0)
            col, row = k % 4, k // 4
            c.drawImage(ImageReader(b), (15 + col * 47) * mm, (230 - row * 50) * mm, 40 * mm, 30 * mm)
        c.showPage()
    c.save()
    gt(f, "img60_count", "image_count", 50, "60 embedded; documented max is 50 per document")

    f = "tiny_images.pdf"; c = canvas.Canvas(os.path.join(OUT, f), pagesize=A4)
    c.drawString(20 * mm, 280 * mm, "Two normal images and four 3x3-pixel images")
    for i in range(2):
        b, _ = small_chart(10 + i, f"Normal {i+1}")
        c.drawImage(ImageReader(b), (20 + i * 90) * mm, 200 * mm, 80 * mm, 52 * mm)
    for i in range(4):
        b = io.BytesIO(); Image.new("RGB", (3, 3), (200, 0, 0)).save(b, "PNG"); b.seek(0)
        c.drawImage(ImageReader(b), (20 + i * 30) * mm, 150 * mm, 3, 3)
    c.showPage(); c.save()
    gt(f, "tiny_count", "image_count", 2, "images under 4x4 px should be skipped")


# ============================================================================ 7. Rotated scans
def make_rotated():
    f = "rotated_pages.pdf"; c = canvas.Canvas(os.path.join(OUT, f), pagesize=A4)
    for ang in [0, 90, 180, 270]:
        s = code("ROT" + {0: "UP", 90: "RT", 180: "DN", 270: "LT"}[ang])
        # draw upright on a canvas whose shape becomes A4 portrait after rotation (no distortion)
        p = blank(2339, 1654) if ang in (90, 270) else blank(); d = ImageDraw.Draw(p)
        d.text((150, 300), f"Inspection report, rotation test", font=F("NotoSans.ttf", 56), fill=0)
        d.text((150, 420), f"Reference {s}", font=F("NotoSans.ttf", 56), fill=0)
        d.text((150, 540), "Total assessed loss INR 48,250", font=F("NotoSans.ttf", 56), fill=0)
        p = p.rotate(ang, expand=True, fillcolor=(255, 255, 255))
        page_from_image(c, degrade(p, noise=6, blur=0.5))
        gt(f, f"rot_{ang}", "contains", s, f"page scanned at {ang} degrees")
    c.save()


# ============================================================================ 8. Font size floor (digital + scanned)
def make_font_sizes():
    sizes = [4, 5, 6, 7, 8, 10, 12]
    for variant in ["digital", "scanned"]:
        f = f"font_sizes_{variant}.pdf"; codes = {s: code("FS" + "DEFHKMN"[i]) for i, s in enumerate(sizes)}
        buf = io.BytesIO(); c = canvas.Canvas(buf, pagesize=A4)
        c.setFont("Helvetica-Bold", 14); c.drawString(20 * mm, 280 * mm, "Font size floor test")
        y = 265 * mm
        for s in sizes:
            c.setFont("Helvetica", s); c.drawString(20 * mm, y, f"{s} pt sample line: account reference {codes[s]} closes on 31-03-2027")
            y -= 18 * mm
        c.showPage(); c.save()
        if variant == "digital":
            open(os.path.join(OUT, f), "wb").write(buf.getvalue())
        else:   # rasterise at 200 DPI so there is no text layer to fall back on
            rasterise_pdf(buf.getvalue(), os.path.join(OUT, f), dpi=200)
        for s in sizes:
            gt(f, f"fs_{s:02d}", "contains", codes[s], f"{s} pt; docs recommend >= 8 pt")


def rasterise_pdf(pdf_bytes, out_path, dpi=200, noise=5):
    """Render a PDF to images (no text layer) and re-wrap as an image-only PDF."""
    import subprocess, tempfile, glob
    with tempfile.TemporaryDirectory() as td:
        src = os.path.join(td, "in.pdf"); open(src, "wb").write(pdf_bytes)
        subprocess.run(["pdftoppm", "-r", str(dpi), "-png", src, os.path.join(td, "p")], check=True)
        c = canvas.Canvas(out_path, pagesize=A4)
        for p in sorted(glob.glob(os.path.join(td, "p*.png"))):
            page_from_image(c, degrade(Image.open(p), noise=noise, blur=0.4), quality=80)
        c.save()


# ============================================================================ 9. Decorative / script fonts
def make_decorative():
    fonts = [("Helvetica", "control"), ("GreatVibes", "script"), ("Fraktur", "blackletter"), ("Caveat", "handwriting font")]
    for variant in ["digital", "scanned"]:
        f = f"decorative_fonts_{variant}.pdf"; buf = io.BytesIO(); c = canvas.Canvas(buf, pagesize=A4)
        c.setFont("Helvetica-Bold", 14); c.drawString(20 * mm, 280 * mm, "Decorative font test")
        y = 255 * mm
        for fn, kind in fonts:
            pol = f"{rng.randint(10000, 99999)}"
            c.setFont(fn, 22); c.drawString(20 * mm, y, f"Policy number {pol} renews in March")
            c.setFont("Helvetica", 8); c.drawString(20 * mm, y - 6 * mm, f"({kind})")
            gt(f, f"deco_{kind.split()[0]}", "contains", f"Policy number {pol}", kind)
            y -= 35 * mm
        c.showPage(); c.save()
        if variant == "digital":
            open(os.path.join(OUT, f), "wb").write(buf.getvalue())
        else:
            rasterise_pdf(buf.getvalue(), os.path.join(OUT, f))


# ============================================================================ 10. Languages (one file each, raster)
LANGS = {
    "en": ("NotoSans.ttf", 0, "Claims must be filed within seventy two hours of the loss event.\nThe surveyor visits the field within five working days.\nPayment is made directly to the registered bank account."),
    "hi": ("Poppins-Regular.ttf", 0, "नुकसान की घटना के बहत्तर घंटे के भीतर दावा दर्ज करना होगा।\nसर्वेक्षक पाँच कार्य दिवसों के भीतर खेत का दौरा करता है।\nभुगतान सीधे पंजीकृत बैंक खाते में किया जाता है।"),
    "zh": (CJK, 2, "损失事件发生后七十二小时内必须提交索赔。\n查勘员在五个工作日内到田间查看。\n赔款直接支付到登记的银行账户。"),
    "ru": ("NotoSans.ttf", 0, "Заявление необходимо подать в течение семидесяти двух часов после события.\nОценщик посещает поле в течение пяти рабочих дней.\nВыплата производится на зарегистрированный банковский счёт."),
    "uk": ("NotoSans.ttf", 0, "Заяву потрібно подати протягом сімдесяти двох годин після події.\nОцінювач відвідує поле протягом п'яти робочих днів.\nВиплата здійснюється на зареєстрований банківський рахунок."),
    "tr": ("NotoSans.ttf", 0, "Hasar olayından sonraki yetmiş iki saat içinde başvuru yapılmalıdır.\nEksper beş iş günü içinde tarlayı ziyaret eder.\nÖdeme doğrudan kayıtlı banka hesabına yapılır."),
    "ro": ("NotoSans.ttf", 0, "Cererea trebuie depusă în termen de șaptezeci și două de ore de la eveniment.\nEvaluatorul vizitează terenul în cinci zile lucrătoare.\nPlata se face direct în contul bancar înregistrat."),
    "bn": ("FreeSerif.ttf", 0, "ক্ষতির ঘটনার বাহাত্তর ঘণ্টার মধ্যে দাবি জমা দিতে হবে।\nজরিপকারী পাঁচ কার্যদিবসের মধ্যে মাঠ পরিদর্শন করেন।"),
    "ar": ("FreeSerif.ttf", 0, "يجب تقديم المطالبة خلال اثنتين وسبعين ساعة من وقوع الحادث.\nيزور المساح الحقل خلال خمسة أيام عمل."),
}
SUPPORTED = {"en", "hi", "zh", "ru", "uk", "tr", "ro"}   # bn, ar are controls not on the documented list

def make_languages():
    for lang, (font, idx, text) in LANGS.items():
        if font is None:
            print("skip zh: no CJK font found"); continue
        f = f"lang_{lang}.pdf"; img = blank(); d = ImageDraw.Draw(img); y = 220
        for line in text.split("\n"):
            d.text((120, y), line, font=F(font, 46, idx), fill=0, direction="rtl" if lang == "ar" else None,
                   anchor=None); y += 110
        c = canvas.Canvas(os.path.join(OUT, f), pagesize=A4); page_from_image(c, degrade(img, noise=5, blur=0.4)); c.save()
        gt(f, f"lang_{lang}_cer", "cer", text.replace("\n", " "),
           "documented language" if lang in SUPPORTED else "NOT on documented list (control)")


# ============================================================================ 11. Table spanning pages
def make_long_table():
    f = "multipage_table.pdf"; rows = [["Policy no", "District", "Crop", "Sum insured (INR)", "Status"]]
    for i in range(1, 151):
        rows.append([f"CS-{100000 + i * 37}", rng.choice(["Bulandshahr", "Aligarh", "Meerut", "Hapur", "Agra"]),
                     rng.choice(["Wheat", "Mustard", "Potato", "Sugarcane"]), f"{rng.randint(20, 400) * 1000:,}",
                     rng.choice(["Active", "Lapsed", "Claimed"])])
    doc = SimpleDocTemplate(os.path.join(OUT, f), pagesize=A4, topMargin=15 * mm, bottomMargin=15 * mm)
    t = LongTable(rows, repeatRows=1)
    t.setStyle(TableStyle([("GRID", (0, 0), (-1, -1), .4, colors.grey), ("FONTSIZE", (0, 0), (-1, -1), 8),
                           ("BACKGROUND", (0, 0), (-1, 0), colors.HexColor("#1f4e79")),
                           ("TEXTCOLOR", (0, 0), (-1, 0), colors.white)]))
    doc.build([Paragraph("Policy register (150 rows)", getSampleStyleSheet()["Heading2"]), t])
    for i in (1, 75, 150):
        gt(f, f"table_row_{i}", "contains", f"{rows[i][0]} {rows[i][1]}", f"row {i}")
    gt(f, "table_rows", "row_count", 150, "data rows recovered across all pages (header repeats excluded)")


# ============================================================================ 12. Page-count limit
def make_page_limit():
    for n, f in [(2000, "pages_2000_at_limit.pdf"), (2001, "pages_2001_over_limit.pdf")]:
        c = canvas.Canvas(os.path.join(OUT, f), pagesize=A4); first = last = None
        for i in range(n):
            s = f"PG{i+1:04d}-{rng.randint(1000, 9999)}"
            first = first or s; last = s
            c.setFont("Helvetica", 14); c.drawString(25 * mm, 270 * mm, f"Page {i+1} of {n}  reference {s}")
            c.setFont("Helvetica", 10); c.drawString(25 * mm, 255 * mm, LOREM[:110]); c.showPage()
        c.save()
        gt(f, "first_page", "contains", first); gt(f, "last_page", "contains", last)
        gt(f, "billed", "billed_pages", n)


# ============================================================================ 13. Broken / unsupported inputs
def make_bad_inputs():
    from pypdf import PdfReader, PdfWriter
    src = os.path.join(HERE, "..", "sample_docs", "quarterly_report.pdf")
    raw = open(src, "rb").read(); open(os.path.join(OUT, "corrupt_truncated.pdf"), "wb").write(raw[: len(raw) * 2 // 5])
    w = PdfWriter(); [w.add_page(p) for p in PdfReader(src).pages]; w.encrypt(user_password="kipi123")
    with open(os.path.join(OUT, "password_protected.pdf"), "wb") as fh:
        w.write(fh)
    open(os.path.join(OUT, "empty.txt"), "w").close()
    c = canvas.Canvas(os.path.join(OUT, "blank_page.pdf"), pagesize=A4); c.showPage(); c.save()
    c = canvas.Canvas(os.path.join(OUT, "oversize_page.pdf"), pagesize=(2600, 2600))   # > 2400 pt limit
    s = code("BIG"); c.setFont("Helvetica", 60); c.drawString(200, 2300, f"Oversize page {s}"); c.showPage(); c.save()
    gt("oversize_page.pdf", "oversize_sentinel", "contains", s, "2600x2600 pt page; documented max 2400x2400")
    import openpyxl
    wb = openpyxl.Workbook(); wb.active.append(["a", "b"]); wb.active.append([1, 2]); wb.save(os.path.join(OUT, "unsupported.xlsx"))


def make_big():
    f = os.path.join(OUT, "over_100mb.pdf"); c = canvas.Canvas(f, pagesize=A4); total = 0
    while total < 106 * 1024 * 1024:
        a = (np.random.rand(1400, 1000, 3) * 255).astype(np.uint8)
        b = io.BytesIO(); Image.fromarray(a).save(b, "PNG"); total += b.tell(); b.seek(0)
        c.drawImage(ImageReader(b), 0, 0, *A4); c.showPage()
    c.save(); print("over_100mb.pdf", os.path.getsize(f) // (1024 * 1024), "MB")


if __name__ == "__main__":
    make_docx(); make_pptx(); make_html_txt(); make_images(); make_handwriting()
    make_image_limit_docs(); make_rotated(); make_font_sizes(); make_decorative()
    make_languages(); make_long_table(); make_page_limit(); make_bad_inputs()
    if "--big" in sys.argv:
        make_big()
    with open(os.path.join(GT_DIR, "edge_ground_truth.csv"), "w", newline="", encoding="utf-8") as fh:
        w = csv.DictWriter(fh, fieldnames=["file_name", "check_id", "check_type", "expected", "note"]); w.writeheader(); w.writerows(GT)
    print(len(GT), "ground-truth checks;", len(os.listdir(OUT)), "files in", os.path.abspath(OUT))
