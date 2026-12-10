-- =====================================================================================
-- AI_PARSE_DOCUMENT POC  |  08  Accuracy and throughput at scale (100 invoices)
--
-- Mix: ~44 clean / 32 scanned / 24 poor; ~55 English / 45 bilingual Hindi-English;
--      2-6 line items; 3 date formats; Indian digit grouping (1,85,732.00)
-- Measures, per mode and per quality tier:
--   * field accuracy on 8 fields (with 95% confidence intervals)
--   * straight-through rate = invoices with ALL 8 fields right (the business KPI)
--   * throughput (docs/min) and whether warehouse size changes it
-- Cost: ~100 pages OCR + ~100 LAYOUT + 20 AGENTIC + ~30 x2 warehouse test, plus 400 AI_EXTRACT calls.
-- Requires 01 + 02 and sample_docs/batch uploaded to @DOC_STAGE/batch/.
-- =====================================================================================
USE ROLE PARSE_POC_ROLE; USE WAREHOUSE PARSE_POC_WH; USE SCHEMA PARSE_POC.DOCS;
ALTER SESSION SET USE_CACHED_RESULT = FALSE;   -- otherwise repeat runs come back from cache in ~0s

-- ---- Ground truth -----------------------------------------------------------------------
CREATE OR REPLACE TABLE BATCH_GT (
  file_name STRING, quality STRING, language STRING, invoice_no STRING, invoice_date DATE,
  date_as_printed STRING, seller_gstin STRING, buyer_gstin STRING,
  taxable_value NUMBER(14,2), cgst_amount NUMBER(14,2), grand_total NUMBER(14,2), line_item_count INT);
COPY INTO BATCH_GT FROM @DOC_STAGE/batch/batch_ground_truth.csv
FILE_FORMAT = (TYPE = CSV SKIP_HEADER = 1 FIELD_OPTIONALLY_ENCLOSED_BY = '"' DATE_FORMAT = 'YYYY-MM-DD');
UPDATE BATCH_GT SET file_name = 'batch/' || file_name WHERE file_name NOT LIKE 'batch/%';
SELECT quality, language, COUNT(*) FROM BATCH_GT GROUP BY ALL ORDER BY 1, 2;

-- ---- Timing log ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS BATCH_LOG (
  logged_at TIMESTAMP_LTZ DEFAULT CURRENT_TIMESTAMP(), step STRING, mode STRING,
  warehouse STRING, docs INT, query_id STRING, elapsed_ms INT);

CREATE OR REPLACE PROCEDURE LOG_LAST(QID STRING, STEP STRING, MODE STRING, DOCS INT)
RETURNS STRING LANGUAGE SQL EXECUTE AS CALLER AS   -- owner's rights can't read session history
$$
BEGIN
  INSERT INTO BATCH_LOG (step, mode, warehouse, docs, query_id, elapsed_ms)
  SELECT :STEP, :MODE, warehouse_name, :DOCS, query_id, total_elapsed_time
  FROM TABLE(INFORMATION_SCHEMA.QUERY_HISTORY_BY_SESSION(RESULT_LIMIT => 200))
  WHERE query_id = :QID;
  RETURN 'logged';
END;
$$;

-- ======================================================================================
-- 1. Parse the batch, one statement per mode (horizontal scaling is the claim being tested)
-- ======================================================================================
CREATE OR REPLACE TABLE BATCH_PARSED (file_name STRING, mode STRING, r VARIANT);

INSERT INTO BATCH_PARSED
SELECT file_name, 'OCR', AS_JSON(AI_PARSE_DOCUMENT(TO_FILE('@DOC_STAGE', file_name), {'mode': 'OCR'}, TRUE))
FROM BATCH_GT;
SET q = LAST_QUERY_ID(); CALL LOG_LAST($q, 'parse', 'OCR', 100);

INSERT INTO BATCH_PARSED
SELECT file_name, 'LAYOUT', AS_JSON(AI_PARSE_DOCUMENT(TO_FILE('@DOC_STAGE', file_name), {'mode': 'LAYOUT'}, TRUE))
FROM BATCH_GT;
SET q = LAST_QUERY_ID(); CALL LOG_LAST($q, 'parse', 'LAYOUT', 100);

-- AGENTIC (Preview) on the 20 hardest docs only
INSERT INTO BATCH_PARSED
SELECT file_name, 'AGENTIC', AS_JSON(AI_PARSE_DOCUMENT(TO_FILE('@DOC_STAGE', file_name), {'mode': 'AGENTIC'}, TRUE))
FROM (SELECT file_name FROM BATCH_GT WHERE quality <> 'clean' ORDER BY quality DESC, file_name LIMIT 20);
SET q = LAST_QUERY_ID(); CALL LOG_LAST($q, 'parse', 'AGENTIC', 20);

CREATE OR REPLACE VIEW BATCH_TEXT AS
SELECT b.file_name, b.mode,
       ANY_VALUE(b.r:error::STRING) AS error,
       ANY_VALUE(COALESCE(b.r:metadata:processedPageCount,
                          AS_JSON(b.r:value):metadata:processedPageCount))::INT AS billed_pages,
       COALESCE(ANY_VALUE(AS_JSON(b.r:value):content::STRING),
                LISTAGG(p.value:content::STRING, '\n') WITHIN GROUP (ORDER BY p.value:index::INT)) AS text
FROM BATCH_PARSED b,
     LATERAL FLATTEN(input => AS_JSON(b.r:value):pages, OUTER => TRUE) p
GROUP BY b.file_name, b.mode;

SELECT mode, COUNT(*) AS docs, COUNT_IF(error IS NOT NULL) AS errors, SUM(billed_pages) AS billed
FROM BATCH_TEXT GROUP BY 1;

-- ======================================================================================
-- 2. Extract the 8 fields from each mode's text, and directly from the file as a baseline
-- ======================================================================================
CREATE OR REPLACE TABLE BATCH_EXTRACT (file_name STRING, source STRING, out VARIANT);

INSERT INTO BATCH_EXTRACT
SELECT file_name, mode, AS_JSON(AI_EXTRACT(text => text, responseFormat => {
  'invoice_no':      'Invoice number exactly as printed',
  'invoice_date':    'Invoice date in YYYY-MM-DD format',
  'seller_gstin':    'Seller GSTIN (15 characters)',
  'buyer_gstin':     'Buyer GSTIN (15 characters)',
  'taxable_value':   'Taxable value as a plain number with 2 decimals, no commas or currency',
  'cgst_amount':     'CGST amount as a plain number with 2 decimals, no commas or currency',
  'grand_total':     'Grand total as a plain number with 2 decimals, no commas or currency',
  'line_item_count': 'Number of line items in the item table, as an integer'}))
FROM BATCH_TEXT WHERE error IS NULL;
SET q = LAST_QUERY_ID(); CALL LOG_LAST($q, 'extract_from_text', 'ALL', 220);

INSERT INTO BATCH_EXTRACT
SELECT file_name, 'DIRECT_FILE', AS_JSON(AI_EXTRACT(file => TO_FILE('@DOC_STAGE', file_name), responseFormat => {
  'invoice_no':      'Invoice number exactly as printed',
  'invoice_date':    'Invoice date in YYYY-MM-DD format',
  'seller_gstin':    'Seller GSTIN (15 characters)',
  'buyer_gstin':     'Buyer GSTIN (15 characters)',
  'taxable_value':   'Taxable value as a plain number with 2 decimals, no commas or currency',
  'cgst_amount':     'CGST amount as a plain number with 2 decimals, no commas or currency',
  'grand_total':     'Grand total as a plain number with 2 decimals, no commas or currency',
  'line_item_count': 'Number of line items in the item table, as an integer'}))
FROM BATCH_GT;
SET q = LAST_QUERY_ID(); CALL LOG_LAST($q, 'extract_direct', 'DIRECT_FILE', 100);

-- ======================================================================================
-- 3. Score
-- ======================================================================================
CREATE OR REPLACE VIEW BATCH_FIELD_SCORES AS
WITH x AS (
  SELECT e.file_name, e.source, g.quality, g.language, e.out:response AS o, g.*
         EXCLUDE (file_name, quality, language)
  FROM BATCH_EXTRACT e JOIN BATCH_GT g USING (file_name)
), longf AS (
  SELECT file_name, source, quality, language, 'invoice_no' AS field, invoice_no AS expected, o:invoice_no::STRING AS got,
         NORM(o:invoice_no::STRING) = NORM(invoice_no) AS correct FROM x
  UNION ALL SELECT file_name, source, quality, language, 'invoice_date', TO_VARCHAR(invoice_date), o:invoice_date::STRING,
         COALESCE(TRY_TO_DATE(o:invoice_date::STRING, 'YYYY-MM-DD'), TRY_TO_DATE(o:invoice_date::STRING, 'DD-MM-YYYY'),
                  TRY_TO_DATE(o:invoice_date::STRING, 'DD/MM/YYYY'), TRY_TO_DATE(o:invoice_date::STRING, 'DD Mon YYYY')) = invoice_date FROM x
  UNION ALL SELECT file_name, source, quality, language, 'seller_gstin', seller_gstin, o:seller_gstin::STRING,
         UPPER(REGEXP_REPLACE(o:seller_gstin::STRING, '[^A-Za-z0-9]', '')) = seller_gstin FROM x
  UNION ALL SELECT file_name, source, quality, language, 'buyer_gstin', buyer_gstin, o:buyer_gstin::STRING,
         UPPER(REGEXP_REPLACE(o:buyer_gstin::STRING, '[^A-Za-z0-9]', '')) = buyer_gstin FROM x
  UNION ALL SELECT file_name, source, quality, language, 'taxable_value', TO_VARCHAR(taxable_value), o:taxable_value::STRING,
         ABS(TRY_TO_NUMBER(REGEXP_REPLACE(o:taxable_value::STRING, '[^0-9.]', ''), 14, 2) - taxable_value) < 0.01 FROM x
  UNION ALL SELECT file_name, source, quality, language, 'cgst_amount', TO_VARCHAR(cgst_amount), o:cgst_amount::STRING,
         ABS(TRY_TO_NUMBER(REGEXP_REPLACE(o:cgst_amount::STRING, '[^0-9.]', ''), 14, 2) - cgst_amount) < 0.01 FROM x
  UNION ALL SELECT file_name, source, quality, language, 'grand_total', TO_VARCHAR(grand_total), o:grand_total::STRING,
         ABS(TRY_TO_NUMBER(REGEXP_REPLACE(o:grand_total::STRING, '[^0-9.]', ''), 14, 2) - grand_total) < 0.01 FROM x
  UNION ALL SELECT file_name, source, quality, language, 'line_item_count', TO_VARCHAR(line_item_count), o:line_item_count::STRING,
         TRY_TO_NUMBER(o:line_item_count::STRING) = line_item_count FROM x
)
SELECT file_name, source, quality, language, field, expected, got, COALESCE(correct, FALSE) AS correct FROM longf;

-- 3a. Field accuracy by source (95% CI, normal approximation)
SELECT source, COUNT(*) AS n, ROUND(100 * AVG(correct::INT), 1) AS acc_pct,
       ROUND(196 * SQRT(AVG(correct::INT) * (1 - AVG(correct::INT)) / COUNT(*)), 1) AS ci95_pm
FROM BATCH_FIELD_SCORES GROUP BY 1 ORDER BY acc_pct DESC;

-- 3b. Straight-through rate: invoices with all 8 fields right
WITH d AS (SELECT file_name, source, quality, language, BOOLAND_AGG(correct) AS all_ok
           FROM BATCH_FIELD_SCORES GROUP BY ALL)
SELECT source, quality, COUNT(*) AS invoices, COUNT_IF(all_ok) AS straight_through,
       ROUND(100 * COUNT_IF(all_ok) / COUNT(*), 1) AS stp_pct
FROM d GROUP BY ROLLUP (source, quality) ORDER BY source, quality NULLS FIRST;

-- 3c. Field x source matrix (where each mode loses accuracy)
SELECT * FROM (SELECT field, source, correct::INT AS c FROM BATCH_FIELD_SCORES)
PIVOT (AVG(c) FOR source IN ('OCR', 'LAYOUT', 'AGENTIC', 'DIRECT_FILE')) ORDER BY field;

-- 3d. Hindi labels: does bilingual layout hurt?
SELECT source, language, ROUND(100 * AVG(correct::INT), 1) AS acc_pct, COUNT(*) AS n
FROM BATCH_FIELD_SCORES GROUP BY 1, 2 ORDER BY 1, 2;

-- 3e. Fair comparison for AGENTIC: same 20 docs only
SELECT source, ROUND(100 * AVG(correct::INT), 1) AS acc_pct_on_hard20
FROM BATCH_FIELD_SCORES
WHERE file_name IN (SELECT file_name FROM BATCH_PARSED WHERE mode = 'AGENTIC')
GROUP BY 1 ORDER BY 2 DESC;

-- 3f. Error examples to show (what does "wrong" look like?)
SELECT source, quality, field, expected, got, file_name
FROM BATCH_FIELD_SCORES WHERE NOT correct
ORDER BY field, source LIMIT 60;

-- ======================================================================================
-- 4. Throughput, and does warehouse size matter? (docs: no benefit above MEDIUM)
-- ======================================================================================
CREATE OR REPLACE TEMP TABLE WH_TEST_DOCS AS
SELECT file_name FROM BATCH_GT ORDER BY HASH(file_name) LIMIT 30;

USE WAREHOUSE PARSE_POC_WH;      -- XSMALL
CREATE OR REPLACE TEMP TABLE WH_XS AS
SELECT file_name, AI_PARSE_DOCUMENT(TO_FILE('@DOC_STAGE', file_name), {'mode': 'OCR'}) AS r FROM WH_TEST_DOCS;
SET q = LAST_QUERY_ID(); CALL LOG_LAST($q, 'wh_test', 'OCR', 30);

USE WAREHOUSE PARSE_POC_WH_M;    -- MEDIUM
CREATE OR REPLACE TEMP TABLE WH_M AS
SELECT file_name, AI_PARSE_DOCUMENT(TO_FILE('@DOC_STAGE', file_name), {'mode': 'OCR'}) AS r FROM WH_TEST_DOCS;
SET q = LAST_QUERY_ID(); CALL LOG_LAST($q, 'wh_test', 'OCR', 30);
USE WAREHOUSE PARSE_POC_WH;
ALTER WAREHOUSE PARSE_POC_WH_M SUSPEND;

SELECT step, mode, warehouse, docs, ROUND(elapsed_ms / 1000, 1) AS seconds,
       ROUND(docs / NULLIF(elapsed_ms / 60000, 0), 1) AS docs_per_min,
       ROUND(elapsed_ms / docs / 1000, 2) AS sec_per_doc
FROM BATCH_LOG ORDER BY logged_at;
-- Read: if MEDIUM ~= XSMALL for wh_test, the parsing runs server-side and the warehouse is only
-- orchestration: keep it XSMALL and save warehouse credits. Throughput here is for one 100-doc
-- statement; real ceilings depend on account-level Cortex concurrency.
