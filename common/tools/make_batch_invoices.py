"""
Synthetic GST invoice batch with ground truth, for accuracy-at-scale and throughput tests.
All parties, GSTINs and amounts are random and fictional.

  python make_batch_invoices.py            # 100 invoices (default)
  python make_batch_invoices.py 300        # any N

Writes sample_docs/batch/inv_0001.pdf ... and ground_truth/batch_ground_truth.csv
Quality tiers: clean (digital-looking render), scanned (noise, blur, skew), poor (heavy noise,
low resolution, stronger skew). Language: English-only or bilingual Hindi/English labels.
"""
import csv, io, os, random, string, sys
import numpy as np
from PIL import Image, ImageDraw, ImageFont, ImageFilter
from reportlab.lib.pagesizes import A4
from reportlab.lib.utils import ImageReader
from reportlab.pdfgen import canvas

HERE = os.path.dirname(os.path.abspath(__file__))
OUT = os.path.join(HERE, "..", "sample_docs", "batch"); os.makedirs(OUT, exist_ok=True)
GT_DIR = os.path.join(HERE, "..", "ground_truth"); os.makedirs(GT_DIR, exist_ok=True)
N = int(sys.argv[1]) if len(sys.argv) > 1 else 100
rng = random.Random(2026); np.random.seed(2026)
FR, FB = os.path.join(HERE, "fonts", "Poppins-Regular.ttf"), os.path.join(HERE, "fonts", "Poppins-Bold.ttf")
_fc = {}
def font(sz, bold=False):
    k = (sz, bold)
    if k not in _fc:
        _fc[k] = ImageFont.truetype(FB if bold else FR, sz, layout_engine=ImageFont.Layout.RAQM)
    return _fc[k]

SELLERS = ["Shree Ganesh Traders", "Bharat Agro Supplies", "Ganga Ceramics", "Annapurna Fertilisers",
           "Kisan Mitra Implements", "Doaba Seeds Co", "Yamuna Irrigation Works", "Pratap Pottery House"]
BUYERS = ["Harit Krishi Seva Kendra", "Green Fields FPO", "Sharma Agri Stores", "Kaveri Farm Inputs",
          "Rural Retail Hub", "Bulandshahr Kisan Samiti", "Meerut Agro Mart", "Hapur Growers Co-op"]
ITEMS = [("Ceramic insulator 11kV", "सिरेमिक इंसुलेटर", "8546", 385), ("Glazed pottery vase", "पॉटरी फूलदान", "6913", 540),
         ("Drip irrigation kit", "ड्रिप सिंचाई किट", "8424", 6250), ("Organic manure 50kg", "जैविक खाद", "3101", 720),
         ("Sprayer pump 16L", "स्प्रेयर पंप", "8424", 2150), ("Hybrid mustard seed 1kg", "सरसों बीज", "1207", 460),
         ("HDPE pipe 63mm (m)", "एचडीपीई पाइप", "3917", 118), ("Tarpaulin 12x15 ft", "तिरपाल", "6306", 1380)]
STATE = {"09": "Uttar Pradesh", "07": "Delhi", "06": "Haryana"}


def gstin(state):
    L = string.ascii_uppercase
    return (state + "".join(rng.choice(L) for _ in range(5)) + f"{rng.randint(1000, 9999)}" + rng.choice(L)
            + str(rng.randint(1, 9)) + "Z" + rng.choice(L + string.digits))


def inr(x):  # Indian grouping: 1,85,732.00
    s = f"{x:.2f}"; whole, dec = s.split(".")
    if len(whole) > 3:
        head, tail = whole[:-3], whole[-3:]
        head = ",".join([head[max(0, i - 2):i] for i in range(len(head), 0, -2)][::-1])
        whole = head + "," + tail
    return whole + "." + dec


def render(inv, bilingual):
    W, H = 1240, 1754; img = Image.new("L", (W, H), 252); d = ImageDraw.Draw(img); y = 80
    lab = (lambda hi, en: f"{hi} / {en}") if bilingual else (lambda hi, en: en)
    d.text((80, y), inv["seller"].upper(), font=font(38, True), fill=15); y += 60
    d.text((80, y), f"GSTIN: {inv['seller_gstin']}", font=font(22), fill=30); y += 70
    d.text((80, y), lab("कर बीजक", "TAX INVOICE"), font=font(34, True), fill=10); y += 70
    d.text((80, y), f"{lab('बीजक संख्या', 'Invoice No')}: {inv['invoice_no']}", font=font(22), fill=20)
    d.text((760, y), f"{lab('दिनांक', 'Date')}: {inv['date_printed']}", font=font(22), fill=20); y += 45
    d.text((80, y), f"{lab('क्रेता', 'Buyer')}: {inv['buyer']}", font=font(22), fill=20); y += 40
    d.text((80, y), f"Buyer GSTIN: {inv['buyer_gstin']}", font=font(22), fill=20); y += 70
    cols = [80, 140, 600, 720, 830, 970, 1160]; rh = 48
    heads = ["#", lab("विवरण", "Description"), "HSN", lab("मात्रा", "Qty"), lab("दर", "Rate"), lab("राशि", "Amount")]
    n = len(inv["lines"]); d.rectangle([cols[0], y, cols[-1], y + rh * (n + 1)], outline=0, width=2)
    for c in cols[1:-1]:
        d.line([c, y, c, y + rh * (n + 1)], fill=0, width=2)
    for i, h in enumerate(heads):
        d.text((cols[i] + 8, y + 10), h, font=font(18, True), fill=0)
    for r, ln in enumerate(inv["lines"], 1):
        d.line([cols[0], y + rh * r, cols[-1], y + rh * r], fill=0, width=1)
        desc = f"{ln['hi']} / {ln['en']}" if bilingual else ln["en"]
        for i, v in enumerate([str(r), desc, ln["hsn"], str(ln["qty"]), inr(ln["rate"]), inr(ln["amount"])]):
            d.text((cols[i] + 8, y + rh * r + 12), v, font=font(17), fill=10)
    y += rh * (n + 1) + 40
    for label, val, b in [(lab("कर योग्य राशि", "Taxable value"), inv["taxable"], False), ("CGST @ 9%", inv["cgst"], False),
                          ("SGST @ 9%", inv["sgst"], False), (lab("कुल देय", "Grand Total"), inv["total"], True)]:
        d.text((620, y), label, font=font(22, b), fill=10); d.text((960, y), "Rs " + inr(val), font=font(22, b), fill=10); y += 40
    return img


def degrade(img, tier):
    if tier == "clean":
        return img
    skew, noise, blur, down = {"scanned": (rng.uniform(-1.5, 1.5), 10, 0.8, 1.0),
                               "poor": (rng.uniform(-3.5, 3.5), 22, 1.3, 0.55)}[tier]
    img = img.rotate(skew, resample=Image.BICUBIC, fillcolor=235)
    a = np.array(img).astype(np.float32) + np.random.normal(0, noise, img.size[::-1])
    a -= np.linspace(0, 25, img.size[0])[None, :]
    img = Image.fromarray(np.clip(a, 0, 255).astype(np.uint8)).filter(ImageFilter.GaussianBlur(blur))
    if down < 1:
        w, h = img.size; img = img.resize((int(w * down), int(h * down))).resize((w, h))
    return img


rows = []
for k in range(1, N + 1):
    tier = rng.choices(["clean", "scanned", "poor"], [35, 40, 25])[0]
    bilingual = rng.random() < 0.5
    picks = rng.sample(ITEMS, rng.randint(2, 6)); lines = []
    for en, hi, hsn, base in picks:
        qty = rng.randint(1, 150); rate = round(base * rng.uniform(0.85, 1.15), 2)
        lines.append({"en": en, "hi": hi, "hsn": hsn, "qty": qty, "rate": rate, "amount": round(qty * rate, 2)})
    taxable = round(sum(l["amount"] for l in lines), 2); cgst = round(taxable * 0.09, 2)
    dd, mm, yy = rng.randint(1, 28), rng.randint(1, 12), 2026
    fmt = rng.choice(["{d:02d}-{m:02d}-{y}", "{d:02d}/{m:02d}/{y}", "{d} {mon} {y}"])
    mon = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"][mm - 1]
    inv = {"seller": rng.choice(SELLERS), "buyer": rng.choice(BUYERS), "seller_gstin": gstin("09"),
           "buyer_gstin": gstin(rng.choice(["09", "09", "07", "06"])),
           "invoice_no": f"{rng.choice(['SGT', 'BAS', 'GC', 'AF', 'KMI'])}/2026-27/{rng.randint(1, 9999):04d}",
           "date_printed": fmt.format(d=dd, m=mm, y=yy, mon=mon), "date_iso": f"{yy}-{mm:02d}-{dd:02d}",
           "lines": lines, "taxable": taxable, "cgst": cgst, "sgst": cgst, "total": round(taxable + 2 * cgst, 2)}
    img = degrade(render(inv, bilingual), tier)
    f = f"inv_{k:04d}.pdf"; b = io.BytesIO(); img.convert("RGB").save(b, "JPEG", quality=55 if tier != "clean" else 80); b.seek(0)
    c = canvas.Canvas(os.path.join(OUT, f), pagesize=A4); c.drawImage(ImageReader(b), 0, 0, *A4); c.showPage(); c.save()
    rows.append({"file_name": f, "quality": tier, "language": "hi_en" if bilingual else "en",
                 "invoice_no": inv["invoice_no"], "invoice_date": inv["date_iso"], "date_as_printed": inv["date_printed"],
                 "seller_gstin": inv["seller_gstin"], "buyer_gstin": inv["buyer_gstin"],
                 "taxable_value": f"{taxable:.2f}", "cgst_amount": f"{cgst:.2f}", "grand_total": f"{inv['total']:.2f}",
                 "line_item_count": len(lines)})

with open(os.path.join(GT_DIR, "batch_ground_truth.csv"), "w", newline="", encoding="utf-8") as fh:
    w = csv.DictWriter(fh, fieldnames=list(rows[0].keys())); w.writeheader(); w.writerows(rows)
from collections import Counter
print(N, "invoices", dict(Counter(r["quality"] for r in rows)), dict(Counter(r["language"] for r in rows)))
