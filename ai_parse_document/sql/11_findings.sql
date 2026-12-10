-- =====================================================================================
-- AI_PARSE_DOCUMENT POC  |  11  Findings roll-up
-- One table, FINDINGS, with every number for the read-out. Each section is its own INSERT,
-- so if you skipped a script, delete that section and the rest still runs.
-- The Streamlit app's Findings tab and FINDINGS_TEMPLATE.md both read from it.
-- =====================================================================================
USE ROLE PARSE_POC_ROLE; USE WAREHOUSE PARSE_POC_WH; USE SCHEMA PARSE_POC.DOCS;

CREATE OR REPLACE TABLE FINDINGS (
  section STRING, capability STRING, metric STRING, value STRING, detail STRING, source STRING,
  sort_key INT AUTOINCREMENT);

-- ---- A. Accuracy at scale (08) ---------------------------------------------------------
INSERT INTO FINDINGS (section, capability, metric, value, detail, source)
SELECT 'A. Accuracy at scale', 'Field accuracy - ' || source, '% of fields correct (8 fields)',
       ROUND(100 * AVG(correct::INT), 1) || '%',
       '+/- ' || ROUND(196 * SQRT(AVG(correct::INT) * (1 - AVG(correct::INT)) / COUNT(*)), 1) || ' pts (95% CI), n=' || COUNT(*),
       '08 3a'
FROM BATCH_FIELD_SCORES GROUP BY source ORDER BY AVG(correct::INT) DESC;

INSERT INTO FINDINGS (section, capability, metric, value, detail, source)
WITH d AS (SELECT file_name, source, quality, BOOLAND_AGG(correct) ok FROM BATCH_FIELD_SCORES GROUP BY ALL)
SELECT 'A. Accuracy at scale', 'Straight-through - ' || source || ' - ' || quality,
       '% invoices with all 8 fields right', ROUND(100 * COUNT_IF(ok) / COUNT(*), 1) || '%',
       COUNT_IF(ok) || ' of ' || COUNT(*), '08 3b'
FROM d GROUP BY source, quality ORDER BY source, quality;

INSERT INTO FINDINGS (section, capability, metric, value, detail, source)
SELECT 'A. Accuracy at scale', 'Throughput - ' || mode || ' on ' || warehouse, 'docs per minute',
       TO_VARCHAR(ROUND(docs / NULLIF(elapsed_ms / 60000, 0), 1)),
       docs || ' docs in ' || ROUND(elapsed_ms / 1000, 1) || ' s (' || step || ')', '08 4'
FROM BATCH_LOG WHERE step IN ('parse', 'wh_test') ORDER BY logged_at;

-- ---- B. Single-document deep dive (02, 03, 04) -------------------------------------------
INSERT INTO FINDINGS (section, capability, metric, value, detail, source)
SELECT 'B. Bad bilingual scan', 'Invoice fields - ' || source, 'fields correct of 8',
       COUNT_IF(correct) || '/8', NULL, '03'
FROM FIELD_SCORES GROUP BY source ORDER BY COUNT_IF(correct) DESC;

INSERT INTO FINDINGS (section, capability, metric, value, detail, source)
SELECT 'B. Bad bilingual scan', 'Latency - ' || mode || ' - ' || file_name, 'seconds',
       TO_VARCHAR(ROUND(AVG(elapsed_ms) / 1000, 1)), 'billed pages ' || ANY_VALUE(billed_pages), '02'
FROM PARSE_TEXT WHERE tag = 'modes' AND page_ranges IS NULL AND error_kind IS NULL
GROUP BY mode, file_name ORDER BY file_name, mode;

INSERT INTO FINDINGS (section, capability, metric, value, detail, source)
SELECT 'B. Images and charts', 'extract_images (LAYOUT) on report', 'images returned',
       TO_VARCHAR(COUNT(*)), 'expected 3 (2 charts, 1 diagram)', '04 A' FROM LAYOUT_IMAGES;

INSERT INTO FINDINGS (section, capability, metric, value, detail, source)
SELECT 'B. Images and charts', 'AGENTIC visuals typed', 'image_type per visual',
       LISTAGG(image_type, ', ') WITHIN GROUP (ORDER BY page_index), 'expected chart, chart, diagram (+ table?)', '04 B'
FROM AGENTIC_VISUALS;

-- ---- C/D. File types (06) + limits and edge cases (07) -------------------------------------------------------
INSERT INTO FINDINGS (section, capability, metric, value, detail, source)
SELECT IFF(area = 'File types', 'C. File types', 'D. Limits & edge cases'), area || ' - ' || case_id, 'verdict', verdict,
       LEFT(COALESCE(error_msg, 'checks ' || checks_passed || '/' || checks_total
            || ', billed ' || COALESCE(TO_VARCHAR(billed_pages), '-')
            || ', images ' || COALESCE(TO_VARCHAR(image_count), '-')) || ' | ' || expectation, 300),
       '07'
FROM EDGE_REPORT ORDER BY area, case_id;

INSERT INTO FINDINGS (section, capability, metric, value, detail, source)
SELECT 'D. Languages', 'CER - ' || REGEXP_SUBSTR(case_id, 'lang_([a-z]+)_', 1, 1, 'e') || ' - ' || mode,
       'character error rate', observed, note, '07'
FROM EDGE_CHECKS WHERE area = 'Languages'
ORDER BY TRY_TO_DOUBLE(REPLACE(observed, '%', ''));

-- ---- E. Pipeline (09) ------------------------------------------------------------------
INSERT INTO FINDINGS (section, capability, metric, value, detail, source)
SELECT 'E. Incremental pipeline', 'Run at ' || TO_VARCHAR(run_at, 'HH24:MI:SS'), 'new/removed/parsed/quarantined/chunks',
       new_files || '/' || removed || '/' || parsed || '/' || quarantined || '/' || chunks_added,
       elapsed_ms || ' ms', '09'
FROM INBOX_RUN_LOG ORDER BY run_at;

-- ---- F. Cost (10) ----------------------------------------------------------------------
INSERT INTO FINDINGS (section, capability, metric, value, detail, source)
SELECT 'F. Cost', 'Credits per 1,000 pages - ' || mode, 'AI credits', TO_VARCHAR(credits_per_1000_pages),
       pages || ' pages measured', '10'
FROM COST_BY_MODE ORDER BY mode;

-- ---- Read-out ----------------------------------------------------------------------------
SELECT section, capability, metric, value, detail, source FROM FINDINGS ORDER BY section, sort_key;
