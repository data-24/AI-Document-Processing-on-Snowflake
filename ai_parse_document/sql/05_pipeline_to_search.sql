-- =====================================================================================
-- AI_PARSE_DOCUMENT POC  |  05  Batch pipeline: stage -> parse -> chunk -> Cortex Search
-- The "so what" for leadership: drop files in a stage, ask questions in plain English.
-- =====================================================================================
USE ROLE PARSE_POC_ROLE; USE WAREHOUSE PARSE_POC_WH; USE SCHEMA PARSE_POC.DOCS;
ALTER SESSION SET USE_CACHED_RESULT = FALSE;   -- every run is a real run (timing + billing)

-- ---- 1. Parse every file in the stage in one statement --------------------------------
-- PDFs/Office: LAYOUT + page_split (keeps page numbers for citations)
-- Images     : OCR (single page; page_split isn't valid for images)
-- return_error_details = TRUE so one bad file doesn't hide why it failed
CREATE OR REPLACE TABLE DOCS_PARSED AS
SELECT d.relative_path AS file_name, 'LAYOUT' AS mode,
       AS_JSON(AI_PARSE_DOCUMENT(TO_FILE('@DOC_STAGE', d.relative_path),
                                 {'mode': 'LAYOUT', 'page_split': true}, TRUE)) AS r
FROM DIRECTORY(@DOC_STAGE) d
WHERE d.relative_path ILIKE ANY ('%.pdf', '%.docx', '%.pptx')
  AND d.relative_path NOT LIKE '%/%'          -- top-level demo docs only (edge/ and batch/ have their own scripts)
UNION ALL
SELECT d.relative_path, 'OCR',
       AS_JSON(AI_PARSE_DOCUMENT(TO_FILE('@DOC_STAGE', d.relative_path),
                                 {'mode': 'OCR'}, TRUE))
FROM DIRECTORY(@DOC_STAGE) d
WHERE d.relative_path ILIKE ANY ('%.jpg', '%.jpeg', '%.png', '%.tif', '%.tiff')
  AND d.relative_path NOT LIKE '%/%';

SELECT file_name, mode, r:error::STRING AS error,
       COALESCE(r:metadata:processedPageCount, AS_JSON(r:value):metadata:processedPageCount) AS billed_pages
FROM DOCS_PARSED;

-- ---- 2. One row per page --------------------------------------------------------------
CREATE OR REPLACE TABLE DOC_PAGES AS
SELECT file_name,
       COALESCE(p.value:index::INT, 0)                          AS page_index,
       COALESCE(p.value:content::STRING, v:content::STRING)     AS page_text
FROM (SELECT file_name, AS_JSON(r:value) AS v FROM DOCS_PARSED WHERE r:error IS NULL OR IS_NULL_VALUE(r:error)),  -- error comes back as JSON null
     LATERAL FLATTEN(input => v:pages, OUTER => TRUE) p;

-- ---- 3. Chunk (Markdown-aware splitter keeps tables and headings together better) -----
CREATE OR REPLACE TABLE DOC_CHUNKS AS
SELECT file_name, page_index, c.index AS chunk_index,
       c.value::STRING AS chunk
FROM DOC_PAGES,
     LATERAL FLATTEN(input => SNOWFLAKE.CORTEX.SPLIT_TEXT_RECURSIVE_CHARACTER(
                                 page_text, 'markdown', 1200, 150)) c
WHERE page_text IS NOT NULL;

SELECT file_name, page_index, COUNT(*) AS chunks FROM DOC_CHUNKS GROUP BY 1, 2 ORDER BY 1, 2;

-- ---- 4. Search service ----------------------------------------------------------------
CREATE OR REPLACE CORTEX SEARCH SERVICE DOC_SEARCH
  ON chunk
  ATTRIBUTES file_name, page_index
  WAREHOUSE = PARSE_POC_WH
  TARGET_LAG = '1 day'
AS SELECT chunk, file_name, page_index FROM DOC_CHUNKS;

-- ---- 5. Ask it things (each answer needs content that only parsing could recover) ------
-- Hindi line item from the scanned invoice
SELECT PARSE_JSON(SNOWFLAKE.CORTEX.SEARCH_PREVIEW('PARSE_POC.DOCS.DOC_SEARCH',
  '{"query": "drip irrigation kit price and quantity", "columns": ["chunk","file_name","page_index"], "limit": 3}')):results;

-- Table cell on page 2 of the report
SELECT PARSE_JSON(SNOWFLAKE.CORTEX.SEARCH_PREVIEW('PARSE_POC.DOCS.DOC_SEARCH',
  '{"query": "East region Q3 revenue growth", "columns": ["chunk","file_name","page_index"], "limit": 3}')):results;

-- Grounded answer with page citation
WITH hits AS (
  SELECT PARSE_JSON(SNOWFLAKE.CORTEX.SEARCH_PREVIEW('PARSE_POC.DOCS.DOC_SEARCH',
    '{"query": "why did the West region decline", "columns": ["chunk","file_name","page_index"], "limit": 3}')):results AS res
)
SELECT AI_COMPLETE('claude-sonnet-4-5',
  'Answer using only the context. Cite file and page as (file p.N, 1-based).\n\nQuestion: Why did the West region decline and what is the plan?\n\nContext:\n'
  || TO_JSON(res)) AS answer
FROM hits;
-- Swap the model for any AI_COMPLETE model enabled in your region.

-- ---- 6. Cost: see 10_cost_by_mode.sql ------------------------------------------------

-- ---- Cleanup when done ----------------------------------------------------------------
-- DROP CORTEX SEARCH SERVICE PARSE_POC.DOCS.DOC_SEARCH;
-- DROP DATABASE PARSE_POC; DROP WAREHOUSE PARSE_POC_WH; DROP ROLE PARSE_POC_ROLE;
