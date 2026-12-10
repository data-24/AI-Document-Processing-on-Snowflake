-- =====================================================================================
-- AI_EXTRACT POC  |  01  Setup: log table, RUN_EXTRACT procedure, ground truth, test catalogue
-- Reuses the AI_PARSE_DOCUMENT POC objects: role PARSE_POC_ROLE, warehouse PARSE_POC_WH,
-- schema PARSE_POC.DOCS, stage DOC_STAGE (run common/setup/01_setup.sql + upload_all.sql first),
-- and helper functions AS_JSON / NORM.
-- Citations and per-row errors need cross-region inference:
--   ALTER ACCOUNT SET CORTEX_ENABLED_CROSS_REGION = 'ANY_REGION';   (as ACCOUNTADMIN)
-- =====================================================================================
USE ROLE PARSE_POC_ROLE; USE WAREHOUSE PARSE_POC_WH; USE SCHEMA PARSE_POC.DOCS;
ALTER SESSION SET USE_CACHED_RESULT = FALSE;

-- Helpers (also created by the parse POC; repeated here so this POC stands alone)
CREATE OR REPLACE FUNCTION AS_JSON(v VARIANT)
RETURNS VARIANT
AS $$ IFF(IS_VARCHAR(v), TRY_PARSE_JSON(v::STRING), v) $$;
CREATE OR REPLACE FUNCTION NORM(t STRING)
RETURNS STRING
AS $$ REGEXP_REPLACE(LOWER(t), '[[:space:]|#*_:/\\\\(),.@%₹<>`=+''"!?;-]', '') $$;

-- ---- Run log ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS AX_RUNS (
  run_id        STRING DEFAULT UUID_STRING(),
  run_ts        TIMESTAMP_LTZ DEFAULT CURRENT_TIMESTAMP(),
  tag           STRING,      -- case id or batch label
  file_name     STRING,
  input_kind    STRING,      -- FILE | TEXT
  response_format VARIANT,
  scores        BOOLEAN,
  citation      BOOLEAN,
  page_ranges   VARIANT,
  result        VARIANT,     -- full AI_EXTRACT JSON (response, scoring, citations, error)
  elapsed_ms    INT,
  error_kind    STRING,      -- NULL | ROW (function returned error) | STATEMENT (query failed)
  error_msg     STRING,
  query_id      STRING
);

-- ---- RUN_EXTRACT: one call = one logged run, never throws --------------------------------
-- FILE_NAME : path inside DOC_STAGE
-- FMT       : responseFormat as JSON text, e.g. '{"invoice_no":"Invoice number"}' or '["What is the total?"]'
-- SCORES / CITATION : request confidence scores / source citations
-- PAGE_RANGES : optional JSON array for FL_FILTER_PAGES, e.g. '[{"start":149,"end":150}]'
-- The format is inlined as a literal because responseFormat must be a constant.
-- Keep apostrophes out of questions (they are not escaped in the literal).
CREATE OR REPLACE PROCEDURE RUN_EXTRACT(FILE_NAME STRING, FMT STRING, SCORES BOOLEAN DEFAULT FALSE,
                                        CITATION BOOLEAN DEFAULT FALSE, PAGE_RANGES STRING DEFAULT NULL,
                                        TAG STRING DEFAULT NULL)
RETURNS VARIANT
LANGUAGE SQL
AS
$$
DECLARE
  t0        TIMESTAMP_LTZ;
  qid       STRING;
  rid       STRING DEFAULT UUID_STRING();
  fmt_lit   STRING;
  file_expr STRING;
  extra     STRING DEFAULT '';
  err       STRING;
  res       VARIANT;
BEGIN
  fmt_lit   := REPLACE(TO_JSON(PARSE_JSON(FMT)), '"', '''');
  file_expr := 'TO_FILE(''@PARSE_POC.DOCS.DOC_STAGE'', ''' || REPLACE(FILE_NAME, '''', '''''') || ''')';
  IF (PAGE_RANGES IS NOT NULL) THEN
    file_expr := 'FL_FILTER_PAGES(' || file_expr || ', ' || REPLACE(TO_JSON(PARSE_JSON(PAGE_RANGES)), '"', '''') || ')';
  END IF;
  IF (SCORES)   THEN extra := extra || ', scores => TRUE';   END IF;
  IF (CITATION) THEN extra := extra || ', citation => TRUE'; END IF;
  t0 := CURRENT_TIMESTAMP();
  BEGIN
    EXECUTE IMMEDIATE
      'SELECT /* ax ' || rid || ' */ PARSE_POC.DOCS.AS_JSON(AI_EXTRACT(file => ' || file_expr ||
      ', responseFormat => ' || fmt_lit || extra || ')) AS X';
    qid := SQLID;
    INSERT INTO AX_RUNS (run_id, tag, file_name, input_kind, response_format, scores, citation, page_ranges,
                         result, elapsed_ms, error_kind, error_msg, query_id)
    SELECT :rid, :TAG, :FILE_NAME, 'FILE', PARSE_JSON(:FMT), :SCORES, :CITATION, TRY_PARSE_JSON(:PAGE_RANGES),
           X, DATEDIFF('millisecond', :t0, CURRENT_TIMESTAMP()),
           CASE WHEN X:error IS NOT NULL AND NOT IS_NULL_VALUE(X:error) THEN 'ROW' END,
           IFF(IS_NULL_VALUE(X:error), NULL, X:error::STRING), :qid
    FROM TABLE(RESULT_SCAN(:qid));
  EXCEPTION
    WHEN OTHER THEN
      err := SQLERRM;
      INSERT INTO AX_RUNS (run_id, tag, file_name, input_kind, response_format, scores, citation, page_ranges,
                           elapsed_ms, error_kind, error_msg)
      SELECT :rid, :TAG, :FILE_NAME, 'FILE', TRY_PARSE_JSON(:FMT), :SCORES, :CITATION, TRY_PARSE_JSON(:PAGE_RANGES),
             DATEDIFF('millisecond', :t0, CURRENT_TIMESTAMP()), 'STATEMENT', :err;
  END;
  SELECT OBJECT_CONSTRUCT('tag', tag, 'file', file_name, 'ms', elapsed_ms, 'error_kind', error_kind, 'error', error_msg)
    INTO :res FROM AX_RUNS WHERE run_id = :rid;
  RETURN res;
END;
$$;

-- ---- Ground truth -----------------------------------------------------------------------
CREATE OR REPLACE TABLE AX_BATCH_GT (
  file_name STRING, quality STRING, language STRING, invoice_no STRING, invoice_date DATE,
  date_as_printed STRING, seller_gstin STRING, buyer_gstin STRING,
  taxable_value NUMBER(14,2), cgst_amount NUMBER(14,2), grand_total NUMBER(14,2), line_item_count INT);
COPY INTO AX_BATCH_GT FROM @DOC_STAGE/batch/batch_ground_truth.csv
  FILE_FORMAT = (TYPE = CSV SKIP_HEADER = 1 FIELD_OPTIONALLY_ENCLOSED_BY = '"' DATE_FORMAT = 'YYYY-MM-DD');
UPDATE AX_BATCH_GT SET file_name = 'batch/' || file_name WHERE file_name NOT LIKE 'batch/%';

-- 401 line items, rebuilt from the seeded generator and verified against the invoice totals
-- (common/tools/replay_batch_line_items.py)
CREATE OR REPLACE TABLE AX_LINES_GT (
  file_name STRING, line_no INT, description STRING, description_hi STRING, hsn STRING,
  qty INT, rate NUMBER(14,2), amount NUMBER(14,2));
COPY INTO AX_LINES_GT FROM @DOC_STAGE/batch/batch_line_items_ground_truth.csv
  FILE_FORMAT = (TYPE = CSV SKIP_HEADER = 1 FIELD_OPTIONALLY_ENCLOSED_BY = '"');
UPDATE AX_LINES_GT SET file_name = 'batch/' || file_name WHERE file_name NOT LIKE 'batch/%';

SELECT (SELECT COUNT(*) FROM AX_BATCH_GT) AS invoices, (SELECT COUNT(*) FROM AX_LINES_GT) AS line_items;
-- Expect 100 and 401

-- ---- Test-case catalogue ----------------------------------------------------------------
-- expect  : OBJECT field -> expected text; a field passes when NORM(extracted) contains NORM(expected)
-- outcome : 'ok' (should extract) or 'error' (should be rejected with a clear message)
CREATE OR REPLACE TABLE AX_CASES (
  case_id STRING, area STRING, file_name STRING, fmt STRING, scores BOOLEAN, citation BOOLEAN,
  page_ranges STRING, expect VARIANT, outcome STRING, note STRING);

-- ---- Runner -----------------------------------------------------------------------------
CREATE OR REPLACE PROCEDURE RUN_AX_CASES(ONLY_AREA STRING DEFAULT NULL)
RETURNS STRING
LANGUAGE SQL
AS
$$
DECLARE
  n INT DEFAULT 0;
  c CURSOR FOR SELECT case_id, file_name, fmt, scores, citation, page_ranges FROM AX_CASES
               WHERE (? IS NULL OR area = ?) ORDER BY case_id;
BEGIN
  OPEN c USING (ONLY_AREA, ONLY_AREA);
  FOR r IN c DO
    LET id STRING := r.case_id; LET f STRING := r.file_name; LET fm STRING := r.fmt;
    LET s BOOLEAN := r.scores; LET ci BOOLEAN := r.citation; LET pr STRING := r.page_ranges;
    CALL RUN_EXTRACT(:f, :fm, :s, :ci, :pr, :id);
    n := n + 1;
  END FOR;
  RETURN n || ' cases run';
END;
$$;

-- ---- Scoring: one row per case (latest run) and one row per checked field ----------------
CREATE OR REPLACE VIEW AX_LATEST AS
SELECT * FROM AX_RUNS WHERE tag IN (SELECT case_id FROM AX_CASES)
QUALIFY ROW_NUMBER() OVER (PARTITION BY tag ORDER BY run_ts DESC) = 1;

CREATE OR REPLACE VIEW AX_FIELD_CHECKS AS
SELECT c.case_id, c.area, c.file_name, e.key AS field, e.value::STRING AS expected,
       TO_JSON(r.result:response[e.key]) AS got,
       r.result:scoring:scores[e.key]:score::FLOAT AS score,
       r.result:citations:bounding_boxes[e.key][0]:page::INT AS cited_page,
       CONTAINS(NORM(TO_JSON(r.result:response[e.key])), NORM(e.value::STRING)) AS passed
FROM AX_CASES c
JOIN AX_LATEST r ON r.tag = c.case_id,
LATERAL FLATTEN(input => c.expect) e
WHERE c.outcome = 'ok';

CREATE OR REPLACE VIEW AX_REPORT AS
SELECT c.area, c.case_id, c.file_name, c.outcome AS expected_outcome,
       r.elapsed_ms, r.error_kind, LEFT(r.error_msg, 200) AS error_msg,
       k.checks, k.passed,
       CASE
         WHEN r.tag IS NULL                                  THEN 'NOT RUN'
         WHEN c.outcome = 'error' AND r.error_kind IS NOT NULL THEN 'AS EXPECTED'
         WHEN c.outcome = 'error'                            THEN 'UNEXPECTED (no error)'
         WHEN r.error_kind IS NOT NULL                       THEN 'FAIL (error)'
         WHEN k.checks IS NULL OR k.checks = 0               THEN 'INFO'
         WHEN k.passed = k.checks                            THEN 'PASS'
         WHEN k.passed = 0                                   THEN 'FAIL'
         ELSE 'PARTIAL'
       END AS verdict,
       c.note
FROM AX_CASES c
LEFT JOIN AX_LATEST r ON r.tag = c.case_id
LEFT JOIN (SELECT case_id, COUNT(*) AS checks, COUNT_IF(passed) AS passed FROM AX_FIELD_CHECKS GROUP BY 1) k
       ON k.case_id = c.case_id;
