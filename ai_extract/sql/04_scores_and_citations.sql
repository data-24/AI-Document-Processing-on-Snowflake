-- =====================================================================================
-- AI_EXTRACT POC  |  04  Confidence scores and citations
-- Uses the 100-invoice batch from 03 (run with scores => TRUE, citation => TRUE).
-- Question 1: do low scores flag wrong values, so a human only reviews the risky ones?
-- Question 2: do citations point at the right page / region, and what do they cost?
-- =====================================================================================
USE ROLE PARSE_POC_ROLE; USE WAREHOUSE PARSE_POC_WH; USE SCHEMA PARSE_POC.DOCS;

-- ---- 1. Score distribution: correct vs wrong values -------------------------------------
CREATE OR REPLACE VIEW AX_SCORE_POINTS AS
SELECT 'field' AS kind, field AS name, quality, score, correct FROM AX_BATCH_FIELDS
UNION ALL
SELECT 'table', 'lines', s.quality, b.r:scoring:scores:lines:score::FLOAT, s.table_ok
FROM AX_BATCH_STP s JOIN AX_BATCH b ON b.file_name = s.file_name
UNION ALL
SELECT 'list', 'items', l.quality, l.score, l.exact_matches = l.expected_items FROM AX_BATCH_LIST l;

SELECT kind, correct, COUNT(*) n, ROUND(MIN(score), 2) min_score, ROUND(AVG(score), 3) avg_score, ROUND(MAX(score), 2) max_score
FROM AX_SCORE_POINTS GROUP BY 1, 2 ORDER BY 1, 2;

-- distinct score values (is the score continuous or bucketed?)
SELECT score, COUNT(*) n, COUNT_IF(NOT correct) wrong FROM AX_SCORE_POINTS GROUP BY 1 ORDER BY 1;

-- ---- 2. Threshold sweep: "send to human review if score < T" ----------------------------
-- caught   = wrong values sent to review (want high)
-- reviewed = share of all values a human has to look at (want low)
-- leaked   = wrong values auto-accepted (want 0)
CREATE OR REPLACE TABLE AX_THRESHOLDS AS
WITH t(th) AS (SELECT * FROM VALUES (0.5), (0.6), (0.7), (0.8), (0.85), (0.9), (0.95), (0.99))
SELECT t.th AS threshold,
       COUNT(*) AS values_total,
       COUNT_IF(NOT p.correct) AS wrong_total,
       COUNT_IF(p.score < t.th) AS reviewed,
       ROUND(100 * COUNT_IF(p.score < t.th) / COUNT(*), 1) AS reviewed_pct,
       COUNT_IF(p.score < t.th AND NOT p.correct) AS caught,
       COUNT_IF(p.score >= t.th AND NOT p.correct) AS leaked,
       ROUND(100 * COUNT_IF(p.score < t.th AND NOT p.correct) / NULLIF(COUNT_IF(NOT p.correct), 0), 1) AS recall_of_errors_pct,
       ROUND(100 * COUNT_IF(p.score < t.th AND NOT p.correct) / NULLIF(COUNT_IF(p.score < t.th), 0), 1) AS precision_pct
FROM AX_SCORE_POINTS p CROSS JOIN t
GROUP BY t.th ORDER BY t.th;
SELECT * FROM AX_THRESHOLDS;

-- ---- 3. Citations -----------------------------------------------------------------------
-- Coverage: share of non-empty values that come with at least one bounding box on page 1
SELECT field,
       COUNT_IF(got IS NOT NULL) AS values_,
       COUNT_IF(cited_page IS NOT NULL) AS cited,
       COUNT_IF(cited_page = 1) AS cited_page_1
FROM AX_BATCH_FIELDS GROUP BY 1 ORDER BY 1;

-- Plausibility: on these invoices the seller GSTIN is printed near the top (y ~ 6-10 %),
-- the buyer GSTIN lower (y ~ 13-16 %). Check the cited box sits where the value is printed.
SELECT 'seller_gstin' AS field,
       ROUND(AVG(r:citations:bounding_boxes:seller_gstin[0]:upper_left[1]::FLOAT), 1) AS avg_top_y_pct,
       ROUND(MIN(r:citations:bounding_boxes:seller_gstin[0]:upper_left[1]::FLOAT), 1) AS min_top_y_pct,
       ROUND(MAX(r:citations:bounding_boxes:seller_gstin[0]:upper_left[1]::FLOAT), 1) AS max_top_y_pct
FROM AX_BATCH
UNION ALL
SELECT 'buyer_gstin',
       ROUND(AVG(r:citations:bounding_boxes:buyer_gstin[0]:upper_left[1]::FLOAT), 1),
       ROUND(MIN(r:citations:bounding_boxes:buyer_gstin[0]:upper_left[1]::FLOAT), 1),
       ROUND(MAX(r:citations:bounding_boxes:buyer_gstin[0]:upper_left[1]::FLOAT), 1)
FROM AX_BATCH
UNION ALL
SELECT 'grand_total',
       ROUND(AVG(r:citations:bounding_boxes:grand_total[0]:upper_left[1]::FLOAT), 1),
       ROUND(MIN(r:citations:bounding_boxes:grand_total[0]:upper_left[1]::FLOAT), 1),
       ROUND(MAX(r:citations:bounding_boxes:grand_total[0]:upper_left[1]::FLOAT), 1)
FROM AX_BATCH;

-- List citations: one box per list element?
SELECT COUNT(*) invoices,
       COUNT_IF(ARRAY_SIZE(r:citations:bounding_boxes:items) = ARRAY_SIZE(r:response:items)) AS one_box_per_item
FROM AX_BATCH;

-- ---- 4. Do scores / citations cost extra or slow things down? ----------------------------
-- Same 10 invoices, same schema, three ways. Cost per variant is measured in 08.
DELETE FROM AX_CASES WHERE area = 'Scores & citations';
INSERT INTO AX_CASES (case_id, area, file_name, fmt, scores, citation, page_ranges, expect, outcome, note)
SELECT 'sc_' || v.variant || '_' || REPLACE(REPLACE(g.file_name, 'batch/', ''), '.pdf', ''), 'Scores & citations', g.file_name,
       '{"schema":{"type":"object","properties":{"invoice_no":{"description":"Invoice number","type":"string"},"grand_total":{"description":"Grand total amount","type":"string"}}}}',
       v.s, v.c, NULL, OBJECT_CONSTRUCT('invoice_no', g.invoice_no), 'ok', 'variant ' || v.variant
FROM (SELECT file_name, invoice_no FROM AX_BATCH_GT ORDER BY file_name LIMIT 10) g
CROSS JOIN (SELECT * FROM VALUES ('plain', FALSE, FALSE), ('scores', TRUE, FALSE), ('both', TRUE, TRUE)) v(variant, s, c);

CALL RUN_AX_CASES('Scores & citations');

SELECT SPLIT_PART(case_id, '_', 2) AS variant, COUNT(*) runs, ROUND(AVG(elapsed_ms)) avg_ms,
       COUNT_IF(verdict = 'PASS') AS pass
FROM AX_REPORT WHERE area = 'Scores & citations' GROUP BY 1 ORDER BY 1;
