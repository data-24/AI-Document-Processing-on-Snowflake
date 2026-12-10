-- =====================================================================================
-- AI_PARSE_DOCUMENT POC  |  02  OCR vs LAYOUT vs AGENTIC on the same files
-- What this shows: output shape per mode, latency, pages billed, FL_FILTER_PAGES savings
-- =====================================================================================
USE ROLE PARSE_POC_ROLE; USE WAREHOUSE PARSE_POC_WH; USE SCHEMA PARSE_POC.DOCS;
ALTER SESSION SET USE_CACHED_RESULT = FALSE;   -- every run is a real run (timing + billing)

-- ---- RUN_PARSE: one call = one logged run, never throws -------------------------------
-- FILE_NAME   : path inside DOC_STAGE, e.g. 'quarterly_report.pdf' or 'edge/lang_hi.pdf'
-- OPTS        : JSON string of the options object, e.g. '{"mode":"LAYOUT","page_split":true}'
-- PAGE_RANGES : optional JSON array for FL_FILTER_PAGES, e.g. '[{"start":1,"end":2}]'
-- TAG         : optional label to group runs (edge case id, 'modes', ...)
-- Options are inlined as an OBJECT literal (dynamic SQL) because the docs only show
-- constant option objects. Failures are logged, not raised, so batch scripts keep going:
--   error_kind = 'ROW'         the function returned an error for this file (return_error_details)
--              = 'STATEMENT'   the query itself failed (e.g. invalid option combination)
--              = 'NULL_RESULT' no error and no value (the docs say some invalid combos return NULL)
CREATE OR REPLACE PROCEDURE RUN_PARSE(FILE_NAME STRING, OPTS STRING,
                                      PAGE_RANGES STRING DEFAULT NULL, TAG STRING DEFAULT NULL)
RETURNS VARIANT
LANGUAGE SQL
AS
$$
DECLARE
  t0        TIMESTAMP_LTZ;
  qid       STRING;
  rid       STRING DEFAULT UUID_STRING();
  opts_lit  STRING;
  file_expr STRING;
  err       STRING;
  res       VARIANT;
BEGIN
  -- (variables are referenced without ':' in expressions, with ':' inside SQL statements)
  opts_lit  := REPLACE(TO_JSON(PARSE_JSON(OPTS)), '"', '''');
  file_expr := 'TO_FILE(''@PARSE_POC.DOCS.DOC_STAGE'', ''' || REPLACE(FILE_NAME, '''', '''''') || ''')';
  IF (PAGE_RANGES IS NOT NULL) THEN
    file_expr := 'FL_FILTER_PAGES(' || file_expr || ', ' || REPLACE(TO_JSON(PARSE_JSON(PAGE_RANGES)), '"', '''') || ')';
  END IF;
  t0 := CURRENT_TIMESTAMP();

  BEGIN
    EXECUTE IMMEDIATE
      -- the run id in a comment makes every query text unique, so the result cache can't
      -- return an earlier run (which would fake the latency and skip billing)
      'SELECT /* run ' || rid || ' */ PARSE_POC.DOCS.AS_JSON(AI_PARSE_DOCUMENT(' || file_expr || ', ' || opts_lit || ', TRUE)) AS X';
    qid := SQLID;

    INSERT INTO PARSE_RUNS (run_id, tag, file_name, mode, options, page_ranges, result, elapsed_ms,
                            error_kind, error_msg, page_count, billed_pages, query_id)
    SELECT :rid, :TAG, :FILE_NAME,
           COALESCE(PARSE_JSON(:OPTS):mode::STRING, 'OCR'),
           PARSE_JSON(:OPTS), TRY_PARSE_JSON(:PAGE_RANGES),
           AS_JSON(X:value),
           DATEDIFF('millisecond', :t0, CURRENT_TIMESTAMP()),
           CASE WHEN X:error IS NOT NULL AND NOT IS_NULL_VALUE(X:error) THEN 'ROW'
                WHEN X IS NULL OR X:value IS NULL OR IS_NULL_VALUE(X:value) THEN 'NULL_RESULT' END,
           X:error::STRING,
           COALESCE(X:metadata:pageCount,          AS_JSON(X:value):metadata:pageCount)::INT,
           COALESCE(X:metadata:processedPageCount, AS_JSON(X:value):metadata:processedPageCount)::INT,
           :qid
    FROM TABLE(RESULT_SCAN(:qid));
  EXCEPTION
    WHEN OTHER THEN
      err := SQLERRM;
      INSERT INTO PARSE_RUNS (run_id, tag, file_name, mode, options, page_ranges, elapsed_ms,
                              error_kind, error_msg)
      SELECT :rid, :TAG, :FILE_NAME, COALESCE(PARSE_JSON(:OPTS):mode::STRING, 'OCR'),
             PARSE_JSON(:OPTS), TRY_PARSE_JSON(:PAGE_RANGES),
             DATEDIFF('millisecond', :t0, CURRENT_TIMESTAMP()), 'STATEMENT', :err;
  END;

  SELECT OBJECT_CONSTRUCT('run_id', run_id, 'tag', tag, 'file', file_name, 'mode', mode, 'ms', elapsed_ms,
                          'billed_pages', billed_pages, 'error_kind', error_kind, 'error', error_msg)
    INTO :res FROM PARSE_RUNS WHERE run_id = :rid;
  RETURN res;
END;
$$;

-- ---- Flattened text per run (handles page_split and non-split output) ----------------
CREATE OR REPLACE VIEW PARSE_TEXT AS
SELECT r.run_id,
       ANY_VALUE(r.run_ts)       AS run_ts,
       ANY_VALUE(r.tag)          AS tag,
       ANY_VALUE(r.file_name)    AS file_name,
       ANY_VALUE(r.mode)         AS mode,
       ANY_VALUE(r.options)      AS options,
       ANY_VALUE(r.page_ranges)  AS page_ranges,
       ANY_VALUE(r.elapsed_ms)   AS elapsed_ms,
       ANY_VALUE(r.page_count)   AS page_count,
       ANY_VALUE(r.billed_pages) AS billed_pages,
       ANY_VALUE(r.error_kind)   AS error_kind,
       ANY_VALUE(r.error_msg)    AS error_msg,
       ANY_VALUE(r.query_id)     AS query_id,
       COUNT(p.value)            AS pages_returned,
       COALESCE(ARRAY_SIZE(ANY_VALUE(r.result:images)), 0)
         + SUM(COALESCE(ARRAY_SIZE(p.value:images), 0))                    AS image_count,
       COALESCE(ANY_VALUE(r.result:content::STRING),
                LISTAGG(p.value:content::STRING, '\n\n') WITHIN GROUP (ORDER BY p.value:index::INT)) AS full_text
FROM PARSE_RUNS r,
     LATERAL FLATTEN(input => r.result:pages, OUTER => TRUE) p
GROUP BY r.run_id;

-- =====================================================================================
-- A. The bad scan (Hindi + English, skewed, noisy, ~150 DPI effective)
-- =====================================================================================
CALL RUN_PARSE('scanned_invoice_hi_en.pdf', '{"mode":"OCR"}', NULL, 'modes');
CALL RUN_PARSE('scanned_invoice_hi_en.pdf', '{"mode":"LAYOUT"}', NULL, 'modes');
CALL RUN_PARSE('scanned_invoice_hi_en.pdf', '{"mode":"AGENTIC"}', NULL, 'modes');      -- Preview

-- =====================================================================================
-- B. Three-page report: two-column prose, charts + table, diagram
-- =====================================================================================
CALL RUN_PARSE('quarterly_report.pdf', '{"mode":"OCR","page_split":true}', NULL, 'modes');
CALL RUN_PARSE('quarterly_report.pdf', '{"mode":"LAYOUT","page_split":true}', NULL, 'modes');
CALL RUN_PARSE('quarterly_report.pdf', '{"mode":"AGENTIC","page_split":true}', NULL, 'modes');

-- Only page 2 (zero-based index 1). Expect billed_pages = 1 while page_count stays 3.
CALL RUN_PARSE('quarterly_report.pdf', '{"mode":"LAYOUT","page_split":true}', '[{"start":1,"end":2}]', 'modes');
-- First and last page only (negative = count from the end)
CALL RUN_PARSE('quarterly_report.pdf', '{"mode":"LAYOUT","page_split":true}', '[{"end":1},{"start":-1}]', 'modes');

-- =====================================================================================
-- C. Phone photo of a receipt (image files count as 1 page; page_split is PDF/DOCX/PPTX only)
-- =====================================================================================
CALL RUN_PARSE('receipt_photo.jpg', '{"mode":"OCR"}', NULL, 'modes');
CALL RUN_PARSE('receipt_photo.jpg', '{"mode":"LAYOUT"}', NULL, 'modes');

-- =====================================================================================
-- Scoreboard
-- =====================================================================================
SELECT file_name, mode,
       options:page_split::BOOLEAN AS page_split,
       elapsed_ms, billed_pages, error_msg,
       LENGTH(full_text)          AS chars_out,
       LEFT(full_text, 400)       AS preview
FROM PARSE_TEXT WHERE tag = 'modes'
ORDER BY file_name, mode;

-- Side-by-side: how each mode rendered the invoice line-item table
SELECT mode, full_text FROM PARSE_TEXT
WHERE file_name = 'scanned_invoice_hi_en.pdf' AND tag = 'modes'
QUALIFY ROW_NUMBER() OVER (PARTITION BY mode ORDER BY run_id DESC) = 1;
-- What to look for:
--   OCR     : plain text; table collapses into lines, reading order may interleave columns
--   LAYOUT  : Markdown with a | pipe | table; headers (#) recovered
--   AGENTIC : adds an images[] array with image_type/summary/details per visual element

-- Raw AGENTIC output for the report, to see the structure before flattening (script 04)
SELECT result FROM PARSE_RUNS
WHERE file_name = 'quarterly_report.pdf' AND mode = 'AGENTIC' AND tag = 'modes'
ORDER BY run_ts DESC LIMIT 1;
