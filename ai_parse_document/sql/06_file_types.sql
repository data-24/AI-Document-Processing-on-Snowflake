-- =====================================================================================
-- AI_PARSE_DOCUMENT POC  |  06  Test catalogue + every supported input type
--
-- This script also creates the shared test catalogue used by 07:
--   EDGE_GT        ground-truth checks (edge_ground_truth.csv, 80 checks)
--   EDGE_CASES     one row per test case (file, options, expected outcome)
--   RUN_EDGE_CASES runner (calls RUN_PARSE with tag = case_id)
-- Scoring of ALL cases (these + 07's) is in 07.
--
-- Documented types: PDF, PPTX, DOCX, JPEG/JPG, PNG, TIFF/TIF, HTML, TXT. Also probes:
--   * extract_images on PPTX (docs mention PDF and Word)
--   * a 3-frame TIFF: are frames 2-3 read, and is it billed as 1 page?
--   * HTML/TXT billing: per 3,000 characters, but does HTML markup count?
-- Requires 01 + 02 and sample_docs/edge uploaded to @DOC_STAGE/edge/.
-- =====================================================================================
USE ROLE PARSE_POC_ROLE; USE WAREHOUSE PARSE_POC_WH; USE SCHEMA PARSE_POC.DOCS;
ALTER SESSION SET USE_CACHED_RESULT = FALSE;   -- every run is a real run (timing + billing)

-- ---- Ground truth --------------------------------------------------------------------
CREATE OR REPLACE TABLE EDGE_GT (file_name STRING, check_id STRING, check_type STRING, expected STRING, note STRING);
COPY INTO EDGE_GT
FROM @DOC_STAGE/edge/edge_ground_truth.csv
FILE_FORMAT = (TYPE = CSV SKIP_HEADER = 1 FIELD_OPTIONALLY_ENCLOSED_BY = '"' ENCODING = 'UTF8');
UPDATE EDGE_GT SET file_name = 'edge/' || file_name WHERE file_name NOT LIKE 'edge/%';
SELECT check_type, COUNT(*) FROM EDGE_GT GROUP BY 1;   -- expect 80 rows in total

-- ---- Test cases ------------------------------------------------------------------------
-- expect_outcome: 'ok' | 'error' | 'either' (either = we are finding out; no pass/fail)
CREATE TABLE IF NOT EXISTS EDGE_CASES (
  case_id STRING, area STRING, file_name STRING, opts STRING, page_ranges STRING,
  expect_outcome STRING, expect_billed INT, expect_images INT, expensive BOOLEAN, expectation STRING);

DELETE FROM EDGE_CASES WHERE area = 'File types';     -- re-runnable
INSERT INTO EDGE_CASES VALUES
('ft_docx_ocr',         'File types','edge/policy_document.docx','{"mode":"OCR"}',NULL,'ok',NULL,NULL,FALSE,'Word, OCR'),
('ft_docx_layout',      'File types','edge/policy_document.docx','{"mode":"LAYOUT","page_split":true}',NULL,'ok',NULL,NULL,FALSE,'Word, LAYOUT: table as Markdown'),
('ft_docx_layout_img',  'File types','edge/policy_document.docx','{"mode":"LAYOUT","page_split":true,"extract_images":true}',NULL,'ok',NULL,1,FALSE,'Word + extract_images (documented for Word)'),
('ft_docx_agentic',     'File types','edge/policy_document.docx','{"mode":"AGENTIC","page_split":true}',NULL,'ok',NULL,NULL,FALSE,'Word, AGENTIC: reads embedded chart'),
('ft_pptx_ocr',         'File types','edge/product_deck.pptx','{"mode":"OCR","page_split":true}',NULL,'ok',3,NULL,FALSE,'PowerPoint, OCR, one page per slide'),
('ft_pptx_layout',      'File types','edge/product_deck.pptx','{"mode":"LAYOUT","page_split":true}',NULL,'ok',3,NULL,FALSE,'PowerPoint, LAYOUT'),
('ft_pptx_layout_img',  'File types','edge/product_deck.pptx','{"mode":"LAYOUT","page_split":true,"extract_images":true}',NULL,'either',3,NULL,FALSE,'PowerPoint + extract_images: not documented, probe'),
('ft_pptx_agentic',     'File types','edge/product_deck.pptx','{"mode":"AGENTIC","page_split":true}',NULL,'ok',3,NULL,FALSE,'PowerPoint, AGENTIC'),
('ft_html_ocr',         'File types','edge/web_article.html','{"mode":"OCR"}',NULL,'ok',NULL,NULL,FALSE,'HTML, OCR; billed per 3,000 chars'),
('ft_html_layout',      'File types','edge/web_article.html','{"mode":"LAYOUT"}',NULL,'ok',NULL,NULL,FALSE,'HTML, LAYOUT'),
('ft_txt_ocr',          'File types','edge/meeting_notes.txt','{"mode":"OCR"}',NULL,'ok',NULL,NULL,FALSE,'TXT, OCR; billed per 3,000 chars'),
('ft_txt_layout',       'File types','edge/meeting_notes.txt','{"mode":"LAYOUT"}',NULL,'ok',NULL,NULL,FALSE,'TXT, LAYOUT'),
('ft_png_ocr',          'File types','edge/receipt_photo.png','{"mode":"OCR"}',NULL,'ok',1,NULL,FALSE,'PNG'),
('ft_png_layout',       'File types','edge/receipt_photo.png','{"mode":"LAYOUT"}',NULL,'ok',1,NULL,FALSE,'PNG'),
('ft_tiff_ocr',         'File types','edge/receipt_scan.tiff','{"mode":"OCR"}',NULL,'ok',1,NULL,FALSE,'TIFF'),
('ft_tiff_layout',      'File types','edge/receipt_scan.tiff','{"mode":"LAYOUT"}',NULL,'ok',1,NULL,FALSE,'TIFF'),
('ft_tiffmulti_ocr',    'File types','edge/multipage_scan.tiff','{"mode":"OCR"}',NULL,'ok',NULL,NULL,FALSE,'3-frame TIFF: frames 2-3 read? billed 1 or 3?'),
('ft_tiffmulti_layout', 'File types','edge/multipage_scan.tiff','{"mode":"LAYOUT"}',NULL,'ok',NULL,NULL,FALSE,'Same, LAYOUT');

-- ---- Runner ----------------------------------------------------------------------------
CREATE OR REPLACE PROCEDURE RUN_EDGE_CASES(INCLUDE_EXPENSIVE BOOLEAN DEFAULT FALSE, ONLY_AREA STRING DEFAULT NULL,
                                           SKIP_AREA STRING DEFAULT NULL)
RETURNS STRING
LANGUAGE SQL
AS
$$
DECLARE
  n  INT DEFAULT 0;
  f  STRING; o STRING; r STRING; id STRING;
BEGIN
  LET rs RESULTSET := (SELECT case_id, file_name, opts, page_ranges FROM EDGE_CASES
                       WHERE (NOT expensive OR :INCLUDE_EXPENSIVE)
                         AND (:ONLY_AREA IS NULL OR area = :ONLY_AREA)
                         AND (:SKIP_AREA IS NULL OR area <> :SKIP_AREA)
                       ORDER BY area, case_id);
  LET c1 CURSOR FOR rs;
  FOR rec IN c1 DO
    f := rec.file_name; o := rec.opts; r := rec.page_ranges; id := rec.case_id;
    CALL RUN_PARSE(:f, :o, :r, :id);
    n := n + 1;
  END FOR;
  RETURN n || ' cases run';
END;
$$;

CALL RUN_EDGE_CASES(FALSE, 'File types');

-- ---- Results (scored against ground truth in 07 -> EDGE_REPORT, area 'File types') -----
SELECT tag, file_name, mode, options:extract_images::BOOLEAN AS extract_images,
       elapsed_ms, page_count, billed_pages, pages_returned, image_count,
       error_kind, error_msg, LENGTH(full_text) AS chars_out, LEFT(full_text, 300) AS preview
FROM PARSE_TEXT WHERE tag LIKE 'ft_%'
QUALIFY ROW_NUMBER() OVER (PARTITION BY tag ORDER BY run_ts DESC) = 1
ORDER BY tag;

-- HTML/TXT billing: billed vs ceil(chars/3000) computed two ways
SELECT p.tag, p.billed_pages,
       CEIL(d.size / 3000)              AS expected_if_raw_file_counts,      -- markup counted
       CEIL(LENGTH(p.full_text) / 3000) AS expected_if_extracted_text_counts
FROM PARSE_TEXT p
JOIN DIRECTORY(@DOC_STAGE) d ON d.relative_path = p.file_name
WHERE p.tag LIKE 'ft_html%' OR p.tag LIKE 'ft_txt%';
-- (bytes = characters here: these files are plain ASCII)
