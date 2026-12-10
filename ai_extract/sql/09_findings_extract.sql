-- =====================================================================================
-- AI_EXTRACT POC  |  09  Findings table (one row per finding, for the read-out)
-- =====================================================================================
USE ROLE PARSE_POC_ROLE; USE WAREHOUSE PARSE_POC_WH; USE SCHEMA PARSE_POC.DOCS;

CREATE OR REPLACE TABLE AX_FINDINGS (section STRING, capability STRING, metric STRING, value STRING, detail STRING, source STRING);

-- A. Accuracy at scale (100 invoices, file input)
INSERT INTO AX_FINDINGS
SELECT 'A. Accuracy at scale', 'Field - ' || field, '% correct', ROUND(100 * AVG(correct::INT), 1) || '%', 'n=' || COUNT(*), '03'
FROM AX_BATCH_FIELDS GROUP BY field;
INSERT INTO AX_FINDINGS
SELECT 'A. Accuracy at scale', 'Line-item table - ' || col, '% of cells correct', ROUND(100 * AVG(correct::INT), 1) || '%', 'n=' || COUNT(*), '03'
FROM AX_BATCH_TABLE_CELLS GROUP BY col;
INSERT INTO AX_FINDINGS
SELECT 'A. Accuracy at scale', 'List of line items', 'invoices with every item found',
       COUNT_IF(exact_matches = expected_items) || ' of ' || COUNT(*), 'item recall ' || ROUND(100 * SUM(exact_matches) / SUM(expected_items), 1) || '%', '03'
FROM AX_BATCH_LIST;
INSERT INTO AX_FINDINGS
SELECT 'A. Accuracy at scale', 'Straight-through - ' || COALESCE(quality, 'ALL'), '% invoices with every field and cell right',
       ROUND(100 * COUNT_IF(fields_ok AND table_ok) / COUNT(*), 1) || '%', COUNT_IF(fields_ok AND table_ok) || ' of ' || COUNT(*), '03'
FROM AX_BATCH_STP GROUP BY ROLLUP(quality);

-- B. Text vs file
INSERT INTO AX_FINDINGS
SELECT 'B. Text vs file', route || ' - ' || what, '%', acc_pct || '%', 'n=' || n, '07' FROM AX_ROUTE_COMPARE;

-- C. Scores and citations
INSERT INTO AX_FINDINGS
SELECT 'C. Scores', 'Review if score < ' || threshold, 'errors caught / values reviewed',
       caught || ' of ' || wrong_total || ' errors', reviewed_pct || '% of values reviewed, ' || leaked || ' leaked', '04'
FROM AX_THRESHOLDS;
INSERT INTO AX_FINDINGS
SELECT 'C. Citations', 'Citation coverage - ' || field, 'values with a page citation',
       COUNT_IF(cited_page IS NOT NULL) || ' of ' || COUNT(*), 'cited page 1: ' || COUNT_IF(cited_page = 1), '03/04'
FROM AX_BATCH_FIELDS GROUP BY field;

-- D. Every scored case (formats, tables, hard content, file types, languages, pages & limits)
INSERT INTO AX_FINDINGS
SELECT 'D. Cases - ' || area, case_id, 'verdict', verdict,
       COALESCE(passed || '/' || checks || ' fields', '') || COALESCE(' | ' || error_msg, '') || ' | ' || note, '02-06'
FROM AX_REPORT;

-- E. Cost (only after 08)
INSERT INTO AX_FINDINGS
SELECT 'E. Cost', step, 'credits per 1,000 docs', TO_VARCHAR(credits_per_1000_docs),
       docs || ' docs, ' || seconds || ' s, ' || COALESCE(TO_VARCHAR(credits), '?') || ' credits', '08'
FROM AX_COST_SUMMARY;

SELECT * FROM AX_FINDINGS ORDER BY section, capability;
