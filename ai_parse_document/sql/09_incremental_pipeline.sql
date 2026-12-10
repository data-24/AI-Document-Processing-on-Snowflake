-- =====================================================================================
-- AI_PARSE_DOCUMENT POC  |  09  Incremental pipeline (production shape)
--
--   @INBOX_STAGE --(directory stream)--> PROCESS_INBOX() every 5 min (task)
--        |-- unsupported type / >100 MB  -> INBOX_QUARANTINE (never sent to the function)
--        |-- parse (mode chosen by file type, return_error_details)
--        |      |-- error   -> INBOX_QUARANTINE with the function's message
--        |      '-- ok      -> INBOX_DOCS -> INBOX_PAGES -> INBOX_CHUNKS -> INBOX_SEARCH
--        '-- deleted / re-uploaded files: old pages and chunks removed first (idempotent)
--
-- Requires 01 (+ EXECUTE TASK grant) and 02 helpers. Demo uses COPY FILES from DOC_STAGE,
-- so nothing needs uploading from your laptop.
-- =====================================================================================
USE ROLE PARSE_POC_ROLE; USE WAREHOUSE PARSE_POC_WH; USE SCHEMA PARSE_POC.DOCS;

CREATE OR REPLACE STREAM INBOX_STREAM ON STAGE INBOX_STAGE;

CREATE TABLE IF NOT EXISTS INBOX_NEW        (relative_path STRING, size NUMBER, action STRING, is_update BOOLEAN);
CREATE TABLE IF NOT EXISTS INBOX_DOCS       (file_name STRING, mode STRING, parsed_at TIMESTAMP_LTZ,
                                             page_count INT, billed_pages INT);
CREATE TABLE IF NOT EXISTS INBOX_QUARANTINE (file_name STRING, reason STRING, detail STRING, at TIMESTAMP_LTZ);
CREATE TABLE IF NOT EXISTS INBOX_PAGES      (file_name STRING, page_index INT, page_text STRING);
CREATE TABLE IF NOT EXISTS INBOX_CHUNKS     (file_name STRING, page_index INT, chunk_index INT, chunk STRING);
CREATE TABLE IF NOT EXISTS INBOX_RUN_LOG    (run_at TIMESTAMP_LTZ, new_files INT, removed INT, parsed INT,
                                             quarantined INT, chunks_added INT, elapsed_ms INT);

CREATE OR REPLACE PROCEDURE PROCESS_INBOX()
RETURNS STRING
LANGUAGE SQL
AS
$$
DECLARE
  t0 TIMESTAMP_LTZ DEFAULT CURRENT_TIMESTAMP();
  n_all INT; n_new INT; n_removed INT; n_parsed INT; n_quar INT; n_chunks INT;
BEGIN
  ALTER STAGE INBOX_STAGE REFRESH;            -- internal stages don't auto-refresh

  -- 1. Consume the stream into a work table (stream offset advances on commit)
  BEGIN TRANSACTION;
    DELETE FROM INBOX_NEW;
    INSERT INTO INBOX_NEW SELECT relative_path, size, METADATA$ACTION, METADATA$ISUPDATE FROM INBOX_STREAM;
  COMMIT;
  SELECT COUNT(*), COUNT_IF(action = 'INSERT') INTO :n_all, :n_new FROM INBOX_NEW;
  IF (n_all = 0) THEN
    RETURN 'nothing new';
  END IF;

  -- 2. Deleted or replaced files: clear what we had (makes re-uploads idempotent)
  DELETE FROM INBOX_CHUNKS     WHERE file_name IN (SELECT relative_path FROM INBOX_NEW);
  DELETE FROM INBOX_PAGES      WHERE file_name IN (SELECT relative_path FROM INBOX_NEW);
  DELETE FROM INBOX_DOCS       WHERE file_name IN (SELECT relative_path FROM INBOX_NEW);
  DELETE FROM INBOX_QUARANTINE WHERE file_name IN (SELECT relative_path FROM INBOX_NEW);
  SELECT COUNT_IF(action = 'DELETE' AND NOT is_update) INTO :n_removed FROM INBOX_NEW;

  -- 3. Pre-checks: never spend a call on a file that can't succeed
  INSERT INTO INBOX_QUARANTINE
  SELECT relative_path,
         IFF(size > 104857600, 'too large', 'unsupported type'),
         'size=' || size, CURRENT_TIMESTAMP()
  FROM INBOX_NEW
  WHERE action = 'INSERT'
    AND (size > 104857600
         OR NOT relative_path ILIKE ANY ('%.pdf','%.docx','%.pptx','%.jpg','%.jpeg','%.png','%.tif','%.tiff','%.html','%.htm','%.txt'));

  -- 4. Parse. Mode per type: paginated -> LAYOUT + page_split; images -> OCR; html/txt -> LAYOUT
  CREATE OR REPLACE TEMP TABLE INBOX_PARSED AS
  SELECT relative_path AS file_name, 'LAYOUT' AS mode,
         AS_JSON(AI_PARSE_DOCUMENT(TO_FILE('@INBOX_STAGE', relative_path), {'mode': 'LAYOUT', 'page_split': true}, TRUE)) AS r
  FROM INBOX_NEW WHERE action = 'INSERT' AND size <= 104857600 AND relative_path ILIKE ANY ('%.pdf', '%.docx', '%.pptx')
  UNION ALL
  SELECT relative_path, 'OCR',
         AS_JSON(AI_PARSE_DOCUMENT(TO_FILE('@INBOX_STAGE', relative_path), {'mode': 'OCR'}, TRUE))
  FROM INBOX_NEW WHERE action = 'INSERT' AND size <= 104857600 AND relative_path ILIKE ANY ('%.jpg', '%.jpeg', '%.png', '%.tif', '%.tiff')
  UNION ALL
  SELECT relative_path, 'LAYOUT',
         AS_JSON(AI_PARSE_DOCUMENT(TO_FILE('@INBOX_STAGE', relative_path), {'mode': 'LAYOUT'}, TRUE))
  FROM INBOX_NEW WHERE action = 'INSERT' AND size <= 104857600 AND relative_path ILIKE ANY ('%.html', '%.htm', '%.txt');

  INSERT INTO INBOX_QUARANTINE
  SELECT file_name, 'parse error', r:error::STRING, CURRENT_TIMESTAMP()
  FROM INBOX_PARSED WHERE r:error IS NOT NULL AND NOT IS_NULL_VALUE(r:error);

  INSERT INTO INBOX_DOCS
  SELECT file_name, mode, CURRENT_TIMESTAMP(),
         COALESCE(r:metadata:pageCount, AS_JSON(r:value):metadata:pageCount)::INT,
         COALESCE(r:metadata:processedPageCount, AS_JSON(r:value):metadata:processedPageCount)::INT
  FROM INBOX_PARSED WHERE r:error IS NULL OR IS_NULL_VALUE(r:error);
  n_parsed := SQLROWCOUNT;

  -- 5. Pages and chunks
  INSERT INTO INBOX_PAGES
  SELECT b.file_name, COALESCE(p.value:index::INT, 0),
         COALESCE(p.value:content::STRING, AS_JSON(b.r:value):content::STRING)
  FROM INBOX_PARSED b, LATERAL FLATTEN(input => AS_JSON(b.r:value):pages, OUTER => TRUE) p
  WHERE b.r:error IS NULL OR IS_NULL_VALUE(b.r:error);

  INSERT INTO INBOX_CHUNKS
  SELECT pg.file_name, pg.page_index, c.index, c.value::STRING
  FROM INBOX_PAGES pg,
       LATERAL FLATTEN(input => SNOWFLAKE.CORTEX.SPLIT_TEXT_RECURSIVE_CHARACTER(pg.page_text, 'markdown', 1200, 150)) c
  WHERE pg.file_name IN (SELECT file_name FROM INBOX_PARSED) AND pg.page_text IS NOT NULL;
  n_chunks := SQLROWCOUNT;

  SELECT COUNT(*) INTO :n_quar FROM INBOX_QUARANTINE WHERE file_name IN (SELECT relative_path FROM INBOX_NEW);

  INSERT INTO INBOX_RUN_LOG
  SELECT CURRENT_TIMESTAMP(), :n_new, :n_removed, :n_parsed, :n_quar, :n_chunks,
         DATEDIFF('millisecond', :t0, CURRENT_TIMESTAMP());
  RETURN n_new || ' new, ' || n_removed || ' removed, ' || n_parsed || ' parsed, '
         || n_quar || ' quarantined, ' || n_chunks || ' chunks';
END;
$$;

-- Search over whatever the pipeline has indexed (refreshes on its own)
CREATE OR REPLACE CORTEX SEARCH SERVICE INBOX_SEARCH
  ON chunk ATTRIBUTES file_name, page_index
  WAREHOUSE = PARSE_POC_WH TARGET_LAG = '5 minutes'
AS SELECT chunk, file_name, page_index FROM INBOX_CHUNKS;

-- Schedule. Note: a warehouse task wakes the warehouse every run even when there's nothing
-- new (refresh is needed before the stream can see files). Suspend it after the demo.
CREATE OR REPLACE TASK INBOX_TASK
  WAREHOUSE = PARSE_POC_WH
  SCHEDULE = '5 MINUTE'
AS CALL PROCESS_INBOX();

-- ======================================================================================
-- Demo: drive it by hand (EXECUTE TASK) so you don't wait for the schedule
-- ======================================================================================
-- Round 1: three good files, one unsupported, one that the function will reject
COPY FILES INTO @INBOX_STAGE FROM @DOC_STAGE
  FILES = ('quarterly_report.pdf', 'scanned_invoice_hi_en.pdf', 'receipt_photo.jpg',
           'edge/unsupported.xlsx', 'edge/password_protected.pdf');
CALL PROCESS_INBOX();
SELECT * FROM INBOX_RUN_LOG ORDER BY run_at DESC LIMIT 1;
SELECT * FROM INBOX_QUARANTINE;                 -- expect the xlsx (pre-check) + the encrypted PDF (parse error)
SELECT file_name, mode, billed_pages FROM INBOX_DOCS;

-- Round 2: nothing new -> should be a no-op (no parse calls)
CALL PROCESS_INBOX();

-- Round 3: delete one file, re-upload another -> chunks removed / replaced, no duplicates
REMOVE @INBOX_STAGE/receipt_photo.jpg;
COPY FILES INTO @INBOX_STAGE FROM @DOC_STAGE FILES = ('quarterly_report.pdf');   -- overwrite
CALL PROCESS_INBOX();
SELECT file_name, COUNT(*) AS chunks FROM INBOX_CHUNKS GROUP BY 1;            -- receipt gone, report not doubled

-- Then switch on the schedule and drop files in whenever you like
ALTER TASK INBOX_TASK RESUME;
-- EXECUTE TASK INBOX_TASK;                     -- run now instead of waiting
-- SELECT * FROM TABLE(INFORMATION_SCHEMA.TASK_HISTORY(TASK_NAME => 'INBOX_TASK')) ORDER BY scheduled_time DESC;

SELECT PARSE_JSON(SNOWFLAKE.CORTEX.SEARCH_PREVIEW('PARSE_POC.DOCS.INBOX_SEARCH',
  '{"query": "East region growth", "columns": ["chunk","file_name","page_index"], "limit": 3}')):results;

-- When done:
-- ALTER TASK INBOX_TASK SUSPEND;
