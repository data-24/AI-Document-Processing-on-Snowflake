"""
Rebuild the line-item ground truth for the 100 batch invoices without re-rendering them.

make_batch_invoices.py draws every random value from one random.Random(2026). Rendering uses
no randomness, and degrade() draws two rng.uniform() values for non-clean tiers (its dict literal
builds both tiers' tuples before indexing); its noise comes from numpy, a separate generator.
Replaying the same calls in the same order
therefore reproduces each invoice's line items exactly. The script checks itself against
batch_ground_truth.csv (invoice no, totals, item count) and refuses to write on any mismatch.

  python replay_batch_line_items.py   ->  ground_truth/batch_line_items_ground_truth.csv
"""
import csv, os, random, string

HERE = os.path.dirname(os.path.abspath(__file__))
BATCH = os.path.join(HERE, "..", "ground_truth")
N = 100
rng = random.Random(2026)

# Same constants as make_batch_invoices.py
SELLERS = ["Shree Ganesh Traders", "Bharat Agro Supplies", "Ganga Ceramics", "Annapurna Fertilisers",
           "Kisan Mitra Implements", "Doaba Seeds Co", "Yamuna Irrigation Works", "Pratap Pottery House"]
BUYERS = ["Harit Krishi Seva Kendra", "Green Fields FPO", "Sharma Agri Stores", "Kaveri Farm Inputs",
          "Rural Retail Hub", "Bulandshahr Kisan Samiti", "Meerut Agro Mart", "Hapur Growers Co-op"]
ITEMS = [("Ceramic insulator 11kV", "सिरेमिक इंसुलेटर", "8546", 385), ("Glazed pottery vase", "पॉटरी फूलदान", "6913", 540),
         ("Drip irrigation kit", "ड्रिप सिंचाई किट", "8424", 6250), ("Organic manure 50kg", "जैविक खाद", "3101", 720),
         ("Sprayer pump 16L", "स्प्रेयर पंप", "8424", 2150), ("Hybrid mustard seed 1kg", "सरसों बीज", "1207", 460),
         ("HDPE pipe 63mm (m)", "एचडीपीई पाइप", "3917", 118), ("Tarpaulin 12x15 ft", "तिरपाल", "6306", 1380)]


def gstin(state):
    L = string.ascii_uppercase
    return (state + "".join(rng.choice(L) for _ in range(5)) + f"{rng.randint(1000, 9999)}" + rng.choice(L)
            + str(rng.randint(1, 9)) + "Z" + rng.choice(L + string.digits))


truth = {r["file_name"]: r for r in csv.DictReader(open(os.path.join(BATCH, "batch_ground_truth.csv"), encoding="utf-8"))}
out, header_rows, bad = [], [], []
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
    seller, buyer = rng.choice(SELLERS), rng.choice(BUYERS)
    s_gst = gstin("09"); b_gst = gstin(rng.choice(["09", "09", "07", "06"]))
    inv_no = f"{rng.choice(['SGT', 'BAS', 'GC', 'AF', 'KMI'])}/2026-27/{rng.randint(1, 9999):04d}"
    if tier != "clean":
        rng.uniform(0, 1); rng.uniform(0, 1)    # degrade(): its dict literal evaluates BOTH tiers' skew draws
    f = f"inv_{k:04d}.pdf"; t = truth[f]
    if (t["invoice_no"], t["quality"], t["seller_gstin"], t["buyer_gstin"], t["taxable_value"], int(t["line_item_count"])) != \
       (inv_no, tier, s_gst, b_gst, f"{taxable:.2f}", len(lines)):
        bad.append(f)
    header_rows.append({"file_name": f, "seller": seller, "buyer": buyer, "sgst_amount": f"{cgst:.2f}"})
    for i, l in enumerate(lines, 1):
        out.append({"file_name": f, "line_no": i, "description": l["en"], "description_hi": l["hi"],
                    "hsn": l["hsn"], "qty": l["qty"], "rate": f"{l['rate']:.2f}", "amount": f"{l['amount']:.2f}"})

if bad:
    raise SystemExit(f"Replay does not match batch_ground_truth.csv for {len(bad)} invoices, e.g. {bad[:5]}; nothing written.")
with open(os.path.join(BATCH, "batch_line_items_ground_truth.csv"), "w", newline="", encoding="utf-8") as fh:
    w = csv.DictWriter(fh, fieldnames=list(out[0].keys())); w.writeheader(); w.writerows(out)
with open(os.path.join(BATCH, "batch_parties_ground_truth.csv"), "w", newline="", encoding="utf-8") as fh:
    w = csv.DictWriter(fh, fieldnames=list(header_rows[0].keys())); w.writeheader(); w.writerows(header_rows)
print(f"verified {N}/{N} invoices against batch_ground_truth.csv; wrote {len(out)} line items")
