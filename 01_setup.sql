-- =====================================================================================
-- AI_PARSE_DOCUMENT POC  |  01  Setup
-- Grants need ACCOUNTADMIN; everything after runs as PARSE_POC_ROLE.
-- =====================================================================================
USE ROLE ACCOUNTADMIN;
CREATE ROLE IF NOT EXISTS PARSE_POC_ROLE;
GRANT DATABASE ROLE SNOWFLAKE.CORTEX_USER TO ROLE PARSE_POC_ROLE;
SET me = CURRENT_USER();
GRANT ROLE PARSE_POC_ROLE TO USER IDENTIFIER($me);
GRANT CREATE DATABASE ON ACCOUNT TO ROLE PARSE_POC_ROLE;
GRANT EXECUTE TASK ON ACCOUNT TO ROLE PARSE_POC_ROLE;                 -- 09 incremental pipeline
GRANT IMPORTED PRIVILEGES ON DATABASE SNOWFLAKE TO ROLE PARSE_POC_ROLE; -- 10 cost (ACCOUNT_USAGE)

-- If your account is NOT in a Cortex-native region, allow cross-region inference:
-- ALTER ACCOUNT SET CORTEX_ENABLED_CROSS_REGION = 'ANY_REGION';

CREATE WAREHOUSE IF NOT EXISTS PARSE_POC_WH
  WAREHOUSE_SIZE = 'XSMALL'         -- docs: nothing above MEDIUM helps; 08 tests that claim
  AUTO_SUSPEND = 60 AUTO_RESUME = TRUE;
CREATE WAREHOUSE IF NOT EXISTS PARSE_POC_WH_M
  WAREHOUSE_SIZE = 'MEDIUM' AUTO_SUSPEND = 60 AUTO_RESUME = TRUE INITIALLY_SUSPENDED = TRUE;
GRANT USAGE ON WAREHOUSE PARSE_POC_WH   TO ROLE PARSE_POC_ROLE;
GRANT USAGE ON WAREHOUSE PARSE_POC_WH_M TO ROLE PARSE_POC_ROLE;

USE ROLE PARSE_POC_ROLE;
USE WAREHOUSE PARSE_POC_WH;
CREATE DATABASE IF NOT EXISTS PARSE_POC;
CREATE SCHEMA  IF NOT EXISTS PARSE_POC.DOCS;
USE SCHEMA PARSE_POC.DOCS;

-- Internal stages with server-side encryption + directory tables
CREATE STAGE IF NOT EXISTS DOC_STAGE       DIRECTORY = (ENABLE = TRUE) ENCRYPTION = (TYPE = 'SNOWFLAKE_SSE');
CREATE STAGE IF NOT EXISTS IMAGE_OUT_STAGE DIRECTORY = (ENABLE = TRUE) ENCRYPTION = (TYPE = 'SNOWFLAKE_SSE');
CREATE STAGE IF NOT EXISTS INBOX_STAGE     DIRECTORY = (ENABLE = TRUE) ENCRYPTION = (TYPE = 'SNOWFLAKE_SSE'); -- 09

-- ---- Upload ---------------------------------------------------------------------------
-- From the kit root:  snow sql -f common/setup/upload_all.sql
-- (AUTO_COMPRESS=FALSE matters: a .gz file is not a document the function can read.)
-- Snowsight drag-and-drop also works; keep the stage layout listed in upload_all.sql.

ALTER STAGE DOC_STAGE REFRESH;
SELECT SPLIT_PART(relative_path, '/', 1) AS folder, COUNT(*) AS files, SUM(size) AS bytes
FROM DIRECTORY(@DOC_STAGE) GROUP BY 1;
-- Expect: 3 top-level files, edge/ ~35, batch/ 103, extract/ 3 (after upload_all.sql)

-- ---- Helpers ---------------------------------------------------------------------------
-- The docs describe the return value as a JSON string in places and an OBJECT in others.
CREATE OR REPLACE FUNCTION AS_JSON(v VARIANT)
RETURNS VARIANT
AS $$ IFF(IS_VARCHAR(v), TRY_PARSE_JSON(v::STRING), v) $$;

-- Text normaliser used by every accuracy check: lower-case, drop whitespace, punctuation, Markdown
CREATE OR REPLACE FUNCTION NORM(t STRING)
RETURNS STRING
AS $$ REGEXP_REPLACE(LOWER(t), '[[:space:]|#*_:/\\\\(),.@%₹<>`=+''"!?;-]', '') $$;

-- ---- Results log every script writes into -------------------------------------------
CREATE TABLE IF NOT EXISTS PARSE_RUNS (
  run_id        STRING DEFAULT UUID_STRING(),
  run_ts        TIMESTAMP_LTZ DEFAULT CURRENT_TIMESTAMP(),
  tag           STRING,    -- groups runs: 'modes', 'filetype', edge case id, ...
  file_name     STRING,
  mode          STRING,
  options       VARIANT,
  page_ranges   VARIANT,   -- FL_FILTER_PAGES ranges, if used
  result        VARIANT,
  elapsed_ms    INT,
  error_kind    STRING,    -- NULL | 'ROW' (function returned an error) | 'STATEMENT' (query failed) | 'NULL_RESULT'
  error_msg     STRING,
  page_count    INT,       -- metadata.pageCount  : pages in the source file
  billed_pages  INT,       -- metadata.processedPageCount : pages actually processed and billed
  query_id      STRING     -- joins to ACCOUNT_USAGE for credits (script 10)
);
-- If you created PARSE_RUNS from an earlier version of this kit:
ALTER TABLE PARSE_RUNS ADD COLUMN IF NOT EXISTS tag STRING;
ALTER TABLE PARSE_RUNS ADD COLUMN IF NOT EXISTS error_kind STRING;
ALTER TABLE PARSE_RUNS ADD COLUMN IF NOT EXISTS query_id STRING;
