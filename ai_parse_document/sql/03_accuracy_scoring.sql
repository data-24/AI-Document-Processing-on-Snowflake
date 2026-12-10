-- =====================================================================================
-- AI_PARSE_DOCUMENT POC  |  03  Accuracy on the bad scan, against known ground truth
-- Two metrics:
--   1. Field accuracy : can AI_EXTRACT get the 8 business fields right from each mode's text?
--   2. CER            : character error rate of the raw text vs what was actually printed
--                       (punctuation, whitespace and Markdown stripped first)
-- Run 02 first.
-- =====================================================================================
USE ROLE PARSE_POC_ROLE; USE WAREHOUSE PARSE_POC_WH; USE SCHEMA PARSE_POC.DOCS;
ALTER SESSION SET USE_CACHED_RESULT = FALSE;   -- every run is a real run (timing + billing)

-- ---- Ground truth: exactly what make_sample_docs.py printed on the invoice -----------
CREATE OR REPLACE TABLE GT_FIELDS (field STRING, expected STRING);
INSERT INTO GT_FIELDS VALUES
  ('invoice_no',     'SGT/2026-27/0418'),
  ('invoice_date',   '18-11-2026'),
  ('seller_gstin',   '09ABCDE1234F1Z5'),
  ('buyer_gstin',    '09PQRSX9876K1Z2'),
  ('taxable_value',  '157400.00'),
  ('cgst_amount',    '14166.00'),
  ('grand_total',    '185732.00'),
  ('line_item_count','4');

CREATE OR REPLACE TABLE GT_TEXT (file_name STRING, text STRING);
INSERT INTO GT_TEXT VALUES ('scanned_invoice_hi_en.pdf', $$
श्री गणेश ट्रेडर्स / SHREE GANESH TRADERS
प्लॉट 14, औद्योगिक क्षेत्र, खुर्जा, बुलंदशहर (उ.प्र.) 203131
GSTIN: 09ABCDE1234F1Z5 Phone: 98765 43210
कर बीजक / TAX INVOICE
बीजक संख्या / Invoice No: SGT/2026-27/0418
दिनांक / Date: 18-11-2026
क्रेता / Buyer: हरित कृषि सेवा केंद्र, गाज़ियाबाद
Buyer GSTIN: 09PQRSX9876K1Z2 Place of Supply: Uttar Pradesh (09)
क्र. विवरण / Description HSN मात्रा दर (₹) राशि (₹)
1 सिरेमिक इंसुलेटर / Ceramic insulator 11kV 8546 120 385.00 46,200.00
2 पॉटरी फूलदान / Pottery vase (glazed) 6913 60 540.00 32,400.00
3 ड्रिप सिंचाई किट / Drip irrigation kit 8424 8 6,250.00 50,000.00
4 जैविक खाद 50kg / Organic manure bag 3101 40 720.00 28,800.00
कर योग्य राशि / Taxable value ₹ 1,57,400.00
CGST @ 9% ₹ 14,166.00
SGST @ 9% ₹ 14,166.00
कुल देय / Grand Total ₹ 1,85,732.00
शब्दों में: एक लाख पचासी हज़ार सात सौ बत्तीस रुपये मात्र
अधिकृत हस्ताक्षरकर्ता
$$);

-- NORM() is defined in 01_setup.sql

-- =====================================================================================
-- 1. Field accuracy: the same AI_EXTRACT prompt run on each mode's text,
--    plus a baseline where AI_EXTRACT reads the PDF directly
-- =====================================================================================
-- The prompt object is repeated as a literal on purpose (constant responseFormat is the documented form).
CREATE OR REPLACE TABLE EXTRACT_RESULTS AS
WITH latest AS (
  SELECT * FROM PARSE_TEXT WHERE file_name = 'scanned_invoice_hi_en.pdf' AND tag = 'modes'
  QUALIFY ROW_NUMBER() OVER (PARTITION BY mode ORDER BY run_id DESC) = 1
)
SELECT l.mode AS source,
       AS_JSON(AI_EXTRACT(text => l.full_text, responseFormat => {
  'invoice_no':      'Invoice number exactly as printed',
  'invoice_date':    'Invoice date as DD-MM-YYYY',
  'seller_gstin':    'Seller GSTIN',
  'buyer_gstin':     'Buyer GSTIN',
  'taxable_value':   'Taxable value as a plain number with 2 decimals, no commas or currency',
  'cgst_amount':     'CGST amount as a plain number with 2 decimals, no commas or currency',
  'grand_total':     'Grand total as a plain number with 2 decimals, no commas or currency',
  'line_item_count': 'Number of line items in the item table, as an integer'
})) AS out
FROM latest l
UNION ALL
SELECT 'DIRECT_FILE' AS source,
       AS_JSON(AI_EXTRACT(file => TO_FILE('@DOC_STAGE', 'scanned_invoice_hi_en.pdf'),
                          responseFormat => {
  'invoice_no':      'Invoice number exactly as printed',
  'invoice_date':    'Invoice date as DD-MM-YYYY',
  'seller_gstin':    'Seller GSTIN',
  'buyer_gstin':     'Buyer GSTIN',
  'taxable_value':   'Taxable value as a plain number with 2 decimals, no commas or currency',
  'cgst_amount':     'CGST amount as a plain number with 2 decimals, no commas or currency',
  'grand_total':     'Grand total as a plain number with 2 decimals, no commas or currency',
  'line_item_count': 'Number of line items in the item table, as an integer'
})) AS out;

-- If your AI_EXTRACT output nests differently, check: SELECT out FROM EXTRACT_RESULTS;
CREATE OR REPLACE VIEW FIELD_SCORES AS
SELECT e.source, g.field, g.expected,
       GET(e.out:response, g.field)::STRING AS got,
       REPLACE(NORM(got), ',', '') = REPLACE(NORM(g.expected), ',', '') AS correct
FROM EXTRACT_RESULTS e CROSS JOIN GT_FIELDS g;

-- Per-field detail
SELECT * FROM FIELD_SCORES ORDER BY field, source;

-- Headline: fields correct per source (out of 8)
SELECT source, COUNT_IF(correct) AS fields_correct, COUNT(*) AS fields_total,
       ROUND(100 * COUNT_IF(correct) / COUNT(*), 1) AS pct
FROM FIELD_SCORES GROUP BY source ORDER BY pct DESC;

-- =====================================================================================
-- 2. Character error rate (lower is better). Order-sensitive, so a mode that reads
--    table columns in a different order is penalised even if every character is right;
--    read it together with the field scores, not alone.
-- =====================================================================================
WITH latest AS (
  SELECT * FROM PARSE_TEXT WHERE file_name = 'scanned_invoice_hi_en.pdf' AND tag = 'modes'
  QUALIFY ROW_NUMBER() OVER (PARTITION BY mode ORDER BY run_id DESC) = 1
)
SELECT l.mode,
       LENGTH(NORM(g.text))                                   AS gt_chars,
       LENGTH(NORM(l.full_text))                              AS out_chars,
       EDITDISTANCE(NORM(l.full_text), NORM(g.text))          AS edits,
       ROUND(100 * edits / gt_chars, 2)                       AS cer_pct
FROM latest l JOIN GT_TEXT g USING (file_name)
ORDER BY cer_pct;

-- Script-level check: how much of the Devanagari came through, per mode
WITH latest AS (
  SELECT * FROM PARSE_TEXT WHERE file_name = 'scanned_invoice_hi_en.pdf' AND tag = 'modes'
  QUALIFY ROW_NUMBER() OVER (PARTITION BY mode ORDER BY run_id DESC) = 1
)
SELECT mode,
       REGEXP_COUNT(full_text, '[ऀ-ॿ]')                    AS devanagari_chars_out,
       (SELECT REGEXP_COUNT(text, '[ऀ-ॿ]') FROM GT_TEXT)   AS devanagari_chars_expected
FROM latest;
