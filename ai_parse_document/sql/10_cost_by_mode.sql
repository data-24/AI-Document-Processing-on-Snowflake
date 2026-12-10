-- =====================================================================================
-- AI_PARSE_DOCUMENT POC  |  10  What it actually cost, per mode, and a volume projection
--
-- Pricing is in AI Credits per page (rate per mode is in the Snowflake Service Consumption
-- Table). Instead of hardcoding a rate, this measures credits per query from ACCOUNT_USAGE
-- and divides by billed pages. ACCOUNT_USAGE lags: run this 2-3 hours after 02-09.
-- Needs IMPORTED PRIVILEGES on the SNOWFLAKE database (granted in 01).
-- =====================================================================================
USE ROLE PARSE_POC_ROLE; USE WAREHOUSE PARSE_POC_WH; USE SCHEMA PARSE_POC.DOCS;

-- 0. Sanity: which document-processing functions show up for this POC's window
SELECT function_name, model_name, COUNT(*) AS rows_, SUM(page_count) AS pages, SUM(credits_used) AS credits
FROM SNOWFLAKE.ACCOUNT_USAGE.CORTEX_DOCUMENT_PROCESSING_USAGE_HISTORY
WHERE start_time >= (SELECT DATEADD('hour', -1, MIN(run_ts)) FROM PARSE_RUNS)
GROUP BY 1, 2 ORDER BY credits DESC;

-- 1. Credits per RUN_PARSE call (02, 04, 06, 07), joined on query_id
CREATE OR REPLACE TABLE RUN_COSTS AS
SELECT r.run_id, r.tag, r.file_name, r.mode, r.billed_pages, r.error_kind,
       SPLIT_PART(r.file_name, '.', -1) AS file_type,
       u.credits_used, u.page_count AS usage_pages
FROM PARSE_RUNS r
LEFT JOIN (SELECT query_id, SUM(credits_used) AS credits_used, SUM(page_count) AS page_count
           FROM SNOWFLAKE.ACCOUNT_USAGE.CORTEX_DOCUMENT_PROCESSING_USAGE_HISTORY GROUP BY 1) u
  ON u.query_id = r.query_id;

SELECT COUNT(*) AS runs, COUNT(credits_used) AS runs_with_usage_rows,
       COUNT_IF(error_kind IS NOT NULL AND credits_used > 0) AS failed_runs_that_still_billed
FROM RUN_COSTS;
-- If runs_with_usage_rows is 0 after 3 hours, AI_PARSE_DOCUMENT is reported elsewhere in your
-- account: look for it in SNOWFLAKE.ACCOUNT_USAGE.METERING_DAILY_HISTORY (service_type AI_SERVICES).

-- 2. Credits per 1,000 pages by mode (the number to quote)
CREATE OR REPLACE TABLE COST_BY_MODE AS
SELECT mode,
       SUM(billed_pages)                                         AS pages,
       SUM(credits_used)                                         AS credits,
       ROUND(1000 * SUM(credits_used) / NULLIF(SUM(billed_pages), 0), 3) AS credits_per_1000_pages
FROM RUN_COSTS WHERE error_kind IS NULL AND credits_used IS NOT NULL
GROUP BY 1;

-- Batch statements from 08 (one query = many documents)
INSERT INTO COST_BY_MODE
SELECT 'BATCH_' || b.mode, b.docs, SUM(u.credits_used),
       ROUND(1000 * SUM(u.credits_used) / NULLIF(b.docs, 0), 3)
FROM BATCH_LOG b
JOIN SNOWFLAKE.ACCOUNT_USAGE.CORTEX_DOCUMENT_PROCESSING_USAGE_HISTORY u ON u.query_id = b.query_id
WHERE b.step = 'parse'
GROUP BY b.mode, b.docs;

SELECT * FROM COST_BY_MODE ORDER BY mode;

-- 3. Does file type change the per-page rate? (HTML/TXT are billed per 3,000 chars)
SELECT file_type, mode, SUM(billed_pages) AS billed_units, SUM(credits_used) AS credits,
       ROUND(1000 * SUM(credits_used) / NULLIF(SUM(billed_pages), 0), 3) AS credits_per_1000_units
FROM RUN_COSTS WHERE credits_used IS NOT NULL GROUP BY 1, 2 ORDER BY 1, 2;

-- 4. Extraction cost (AI_EXTRACT from text vs directly from the file) from 08
SELECT b.step, b.mode, b.docs, SUM(u.credits_used) AS credits,
       ROUND(1000 * SUM(u.credits_used) / NULLIF(b.docs, 0), 3) AS credits_per_1000_docs
FROM BATCH_LOG b
JOIN SNOWFLAKE.ACCOUNT_USAGE.CORTEX_DOCUMENT_PROCESSING_USAGE_HISTORY u ON u.query_id = b.query_id
WHERE b.step LIKE 'extract%'
GROUP BY 1, 2, 3;

-- 5. Warehouse credits during the POC (orchestration only; should be small)
SELECT warehouse_name, SUM(credits_used) AS wh_credits
FROM SNOWFLAKE.ACCOUNT_USAGE.WAREHOUSE_METERING_HISTORY
WHERE warehouse_name IN ('PARSE_POC_WH', 'PARSE_POC_WH_M')
  AND start_time >= (SELECT DATEADD('hour', -1, MIN(run_ts)) FROM PARSE_RUNS)
GROUP BY 1;

-- 6. Projection: plug in the client's volume and your AI Credit price
SET monthly_pages     = 100000;   -- client volume
SET usd_per_ai_credit = 0;        -- from your contract; leave 0 to see credits only
SELECT mode, credits_per_1000_pages,
       ROUND(credits_per_1000_pages * $monthly_pages / 1000, 1)                        AS credits_per_month,
       ROUND(credits_per_1000_pages * $monthly_pages / 1000 * $usd_per_ai_credit, 0)   AS usd_per_month,
       ROUND(credits_per_1000_pages * $monthly_pages * 12 / 1000, 0)                   AS credits_per_year
FROM COST_BY_MODE WHERE mode NOT LIKE 'BATCH_%' ORDER BY credits_per_1000_pages;

-- 7. Savings lever: FL_FILTER_PAGES. Pages actually billed vs pages in the files
SELECT tag, SUM(page_count) AS pages_in_files, SUM(billed_pages) AS pages_billed,
       ROUND(100 * (1 - SUM(billed_pages) / NULLIF(SUM(page_count), 0)), 1) AS pct_saved
FROM PARSE_RUNS WHERE page_ranges IS NOT NULL AND error_kind IS NULL GROUP BY 1;

-- 8. Total POC spend
SELECT SUM(credits_used) AS ai_credits_doc_processing
FROM SNOWFLAKE.ACCOUNT_USAGE.CORTEX_DOCUMENT_PROCESSING_USAGE_HISTORY
WHERE start_time >= (SELECT DATEADD('hour', -1, MIN(run_ts)) FROM PARSE_RUNS);
