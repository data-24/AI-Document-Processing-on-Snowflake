-- =====================================================================================
-- AI_EXTRACT POC  |  08  What it actually cost
-- Run 2-3 hours after 02-07 (ACCOUNT_USAGE lags). Joins usage rows to each call's query_id.
-- AI_EXTRACT bills on tokens processed (input pages/text + output); this script reports
-- measured credits per call, per page and per 1,000 documents rather than assuming a rate.
-- =====================================================================================
USE ROLE PARSE_POC_ROLE; USE WAREHOUSE PARSE_POC_WH; USE SCHEMA PARSE_POC.DOCS;

-- 0. Sanity: AI_EXTRACT usage rows since the POC started
SELECT function_name, model_name, COUNT(*) rows_, SUM(page_count) pages, SUM(credits_used) credits
FROM SNOWFLAKE.ACCOUNT_USAGE.CORTEX_DOCUMENT_PROCESSING_USAGE_HISTORY
WHERE function_name = 'AI_EXTRACT'
  AND start_time >= (SELECT DATEADD('hour', -1, MIN(run_ts)) FROM AX_RUNS)
GROUP BY 1, 2;

CREATE OR REPLACE TEMPORARY TABLE AX_USAGE AS
SELECT query_id, SUM(credits_used) credits, SUM(page_count) pages
FROM SNOWFLAKE.ACCOUNT_USAGE.CORTEX_DOCUMENT_PROCESSING_USAGE_HISTORY
WHERE function_name = 'AI_EXTRACT'
  AND start_time >= (SELECT DATEADD('hour', -1, MIN(run_ts)) FROM AX_RUNS)
GROUP BY 1;

-- 1. Per single call (RUN_EXTRACT), with the case area
CREATE OR REPLACE TABLE AX_RUN_COSTS AS
SELECT r.tag, c.area, r.file_name, r.scores, r.citation, r.page_ranges, r.error_kind, r.elapsed_ms,
       u.credits, u.pages
FROM AX_RUNS r
LEFT JOIN AX_CASES c ON c.case_id = r.tag
LEFT JOIN AX_USAGE u ON u.query_id = r.query_id;

SELECT COUNT(*) calls, COUNT(credits) calls_with_usage,
       COUNT_IF(error_kind IS NOT NULL AND credits > 0) AS failed_calls_that_billed
FROM AX_RUN_COSTS;

SELECT area, COUNT(*) calls, SUM(pages) pages, ROUND(SUM(credits), 4) credits,
       ROUND(SUM(credits) / NULLIF(SUM(pages), 0) * 1000, 2) AS credits_per_1000_pages
FROM AX_RUN_COSTS WHERE credits IS NOT NULL GROUP BY 1 ORDER BY 1;

-- 2. Batch statements (100 files in one statement; file input vs LAYOUT-text input)
CREATE OR REPLACE TABLE AX_COST_SUMMARY AS
SELECT t.step, t.docs, ROUND(t.elapsed_ms / 1000, 1) AS seconds,
       ROUND(u.credits, 4) AS credits, u.pages,
       ROUND(1000 * u.credits / t.docs, 2) AS credits_per_1000_docs
FROM AX_TIMING t LEFT JOIN AX_USAGE u ON u.query_id = t.query_id;

-- single-call variants: do scores / citations change the bill?
INSERT INTO AX_COST_SUMMARY
SELECT 'single_' || IFF(citation, 'scores+citation', IFF(scores, 'scores', 'plain')), COUNT(*), ROUND(AVG(elapsed_ms) / 1000, 1),
       ROUND(SUM(credits), 4), SUM(pages), ROUND(1000 * SUM(credits) / COUNT(*), 2)
FROM AX_RUN_COSTS WHERE area = 'Scores & citations' AND credits IS NOT NULL GROUP BY 1;

-- long documents: does cost scale with pages selected?
INSERT INTO AX_COST_SUMMARY
SELECT tag, 1, ROUND(elapsed_ms / 1000, 1), ROUND(credits, 4), pages, ROUND(1000 * credits, 2)
FROM AX_RUN_COSTS WHERE tag LIKE 'pl_300%' OR tag LIKE 'pl_2000%';

SELECT * FROM AX_COST_SUMMARY ORDER BY step;

-- 3. Route comparison for field extraction from invoices (per 1,000 one-page documents)
--    file route  = AI_EXTRACT on the file
--    text route  = AI_PARSE_DOCUMENT LAYOUT (3.66 credits / 1,000 pages, measured in the parse POC) + AI_EXTRACT on text
SELECT 'AI_EXTRACT on file' AS route, MAX(IFF(step = 'batch_file_100', credits_per_1000_docs, NULL)) AS credits_per_1000_docs
FROM AX_COST_SUMMARY
UNION ALL
SELECT 'LAYOUT parse + AI_EXTRACT on text', 3.66 + MAX(IFF(step = 'batch_text_100', credits_per_1000_docs, NULL))
FROM AX_COST_SUMMARY;

-- 4. Total AI_EXTRACT spend in this POC
SELECT ROUND(SUM(credits), 3) AS ai_extract_credits_total FROM AX_USAGE;
