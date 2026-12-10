-- =====================================================================================
-- AI_PARSE_DOCUMENT POC  |  07  Limits and edge cases (data-driven)
--
--   EDGE_CASES   : one row per test (created in 06; this script adds 56 more)
--   EDGE_GT      : ground-truth checks generated with the docs (loaded in 06)
--   EDGE_CHECKS  : every check scored against the latest run of each case
--   EDGE_REPORT  : one row per case with a verdict  <- the table to screenshot
--
-- Cost: about 160 pages with the expensive cases off. With them on, add ~4,000 pages
-- (the two full 2,000-page runs). Check 10_cost_by_mode.sql before turning them on.
-- Requires 01, 02, 06 (catalogue) and sample_docs/edge uploaded to @DOC_STAGE/edge/.
-- =====================================================================================
USE ROLE PARSE_POC_ROLE; USE WAREHOUSE PARSE_POC_WH; USE SCHEMA PARSE_POC.DOCS;
ALTER SESSION SET USE_CACHED_RESULT = FALSE;   -- every run is a real run (timing + billing)

-- EDGE_GT, EDGE_CASES and RUN_EDGE_CASES are created in 06 (run it first).

-- ---- Test cases ------------------------------------------------------------------------
-- expect_outcome: 'ok' | 'error' | 'either' (either = we are finding out; no pass/fail)
DELETE FROM EDGE_CASES WHERE area <> 'File types';    -- re-runnable
INSERT INTO EDGE_CASES VALUES
-- Reading quality --------------------------------------------------------------------------------
('hw_ocr',          'Handwriting', 'edge/handwritten_claim_form.png', '{"mode":"OCR"}',     NULL, 'ok', 1, NULL, FALSE, 'Docs: handwriting is recognised. 8 handwritten values incl. one Hindi line'),
('hw_layout',       'Handwriting', 'edge/handwritten_claim_form.png', '{"mode":"LAYOUT"}',  NULL, 'ok', 1, NULL, FALSE, 'Same, LAYOUT'),
('hw_agentic',      'Handwriting', 'edge/handwritten_claim_form.png', '{"mode":"AGENTIC"}', NULL, 'ok', 1, NULL, FALSE, 'Same, AGENTIC (Preview)'),
('rot_ocr',         'Orientation', 'edge/rotated_pages.pdf', '{"mode":"OCR","page_split":true}',    NULL, 'ok', 4, NULL, FALSE, 'Pages scanned at 0/90/180/270 deg; docs (2025 OCR GA) mention auto orientation'),
('rot_layout',      'Orientation', 'edge/rotated_pages.pdf', '{"mode":"LAYOUT","page_split":true}', NULL, 'ok', 4, NULL, FALSE, 'Same, LAYOUT'),
('fs_dig_layout',   'Font size',   'edge/font_sizes_digital.pdf', '{"mode":"LAYOUT"}', NULL, 'ok', 1, NULL, FALSE, '4-12 pt lines, digital PDF; docs recommend >= 8 pt'),
('fs_scan_layout',  'Font size',   'edge/font_sizes_scanned.pdf', '{"mode":"LAYOUT"}', NULL, 'ok', 1, NULL, FALSE, 'Same page rasterised at 200 DPI (no text layer)'),
('fs_scan_ocr',     'Font size',   'edge/font_sizes_scanned.pdf', '{"mode":"OCR"}',    NULL, 'ok', 1, NULL, FALSE, 'Same, OCR'),
('deco_dig_layout', 'Fonts',       'edge/decorative_fonts_digital.pdf', '{"mode":"LAYOUT"}', NULL, 'ok', 1, NULL, FALSE, 'Script, blackletter, handwriting fonts; docs warn on decorative fonts'),
('deco_scan_layout','Fonts',       'edge/decorative_fonts_scanned.pdf', '{"mode":"LAYOUT"}', NULL, 'ok', 1, NULL, FALSE, 'Same, rasterised'),
('deco_scan_ocr',   'Fonts',       'edge/decorative_fonts_scanned.pdf', '{"mode":"OCR"}',    NULL, 'ok', 1, NULL, FALSE, 'Same, OCR'),
('table_layout',    'Tables',      'edge/multipage_table.pdf', '{"mode":"LAYOUT","page_split":true}', NULL, 'ok', NULL, NULL, FALSE, '150-row table across ~4 pages with repeated header'),
('table_ocr',       'Tables',      'edge/multipage_table.pdf', '{"mode":"OCR","page_split":true}',    NULL, 'ok', NULL, NULL, FALSE, 'Same, OCR'),
-- Languages (7 documented + 2 controls that are NOT on the documented list) ----------------------
('lang_en_ocr','Languages','edge/lang_en.pdf','{"mode":"OCR"}',NULL,'ok',1,NULL,FALSE,'English'),
('lang_en_layout','Languages','edge/lang_en.pdf','{"mode":"LAYOUT"}',NULL,'ok',1,NULL,FALSE,'English'),
('lang_hi_ocr','Languages','edge/lang_hi.pdf','{"mode":"OCR"}',NULL,'ok',1,NULL,FALSE,'Hindi'),
('lang_hi_layout','Languages','edge/lang_hi.pdf','{"mode":"LAYOUT"}',NULL,'ok',1,NULL,FALSE,'Hindi'),
('lang_zh_ocr','Languages','edge/lang_zh.pdf','{"mode":"OCR"}',NULL,'ok',1,NULL,FALSE,'Chinese (Simplified)'),
('lang_zh_layout','Languages','edge/lang_zh.pdf','{"mode":"LAYOUT"}',NULL,'ok',1,NULL,FALSE,'Chinese (Simplified)'),
('lang_ru_ocr','Languages','edge/lang_ru.pdf','{"mode":"OCR"}',NULL,'ok',1,NULL,FALSE,'Russian'),
('lang_ru_layout','Languages','edge/lang_ru.pdf','{"mode":"LAYOUT"}',NULL,'ok',1,NULL,FALSE,'Russian'),
('lang_uk_ocr','Languages','edge/lang_uk.pdf','{"mode":"OCR"}',NULL,'ok',1,NULL,FALSE,'Ukrainian'),
('lang_uk_layout','Languages','edge/lang_uk.pdf','{"mode":"LAYOUT"}',NULL,'ok',1,NULL,FALSE,'Ukrainian'),
('lang_tr_ocr','Languages','edge/lang_tr.pdf','{"mode":"OCR"}',NULL,'ok',1,NULL,FALSE,'Turkish'),
('lang_tr_layout','Languages','edge/lang_tr.pdf','{"mode":"LAYOUT"}',NULL,'ok',1,NULL,FALSE,'Turkish'),
('lang_ro_ocr','Languages','edge/lang_ro.pdf','{"mode":"OCR"}',NULL,'ok',1,NULL,FALSE,'Romanian'),
('lang_ro_layout','Languages','edge/lang_ro.pdf','{"mode":"LAYOUT"}',NULL,'ok',1,NULL,FALSE,'Romanian'),
('lang_bn_ocr','Languages','edge/lang_bn.pdf','{"mode":"OCR"}',NULL,'either',1,NULL,FALSE,'Bengali - control, not documented'),
('lang_bn_layout','Languages','edge/lang_bn.pdf','{"mode":"LAYOUT"}',NULL,'either',1,NULL,FALSE,'Bengali - control, not documented'),
('lang_ar_ocr','Languages','edge/lang_ar.pdf','{"mode":"OCR"}',NULL,'either',1,NULL,FALSE,'Arabic (RTL) - control, not documented'),
('lang_ar_layout','Languages','edge/lang_ar.pdf','{"mode":"LAYOUT"}',NULL,'either',1,NULL,FALSE,'Arabic (RTL) - control, not documented'),
-- Image limits ------------------------------------------------------------------------------------
('img_60_layout',   'Image limits','edge/sixty_images.pdf','{"mode":"LAYOUT","page_split":true,"extract_images":true}',NULL,'ok',3,50,FALSE,'60 images embedded; documented cap 50 per document'),
('img_60_agentic',  'Image limits','edge/sixty_images.pdf','{"mode":"AGENTIC","page_split":true}',NULL,'ok',3,NULL,FALSE,'AGENTIC cap is 2,000; expect all 60 typed'),
('img_tiny',        'Image limits','edge/tiny_images.pdf','{"mode":"LAYOUT","extract_images":true}',NULL,'ok',1,2,FALSE,'Two normal + four 3x3 px; images under 4x4 px are skipped'),
-- Size and page limits --------------------------------------------------------------------------
('pg_2001',         'Page limit','edge/pages_2001_over_limit.pdf','{"mode":"OCR","page_split":true}',NULL,'error',NULL,NULL,FALSE,'Over 2,000 pages: documented error'),
('pg_2001_filtered','Page limit','edge/pages_2001_over_limit.pdf','{"mode":"OCR","page_split":true}','[{"end":5}]','either',5,NULL,FALSE,'Does selecting 5 pages get around the 2,000-page limit?'),
('pg_2000_tail',    'Page limit','edge/pages_2000_at_limit.pdf','{"mode":"OCR","page_split":true}','[{"start":-3}]','ok',3,NULL,FALSE,'Last 3 pages of a 2,000-page file; billed 3'),
('pg_2000_full_ocr','Page limit','edge/pages_2000_at_limit.pdf','{"mode":"OCR","page_split":true}',NULL,'ok',2000,NULL,TRUE,'EXPENSIVE: full 2,000 pages, OCR - latency at the limit'),
('pg_2000_full_lay','Page limit','edge/pages_2000_at_limit.pdf','{"mode":"LAYOUT","page_split":true}',NULL,'ok',2000,NULL,TRUE,'EXPENSIVE: full 2,000 pages, LAYOUT'),
('oversize_page',   'Size limits','edge/oversize_page.pdf','{"mode":"LAYOUT"}',NULL,'either',NULL,NULL,FALSE,'2600x2600 pt page; documented max 2400x2400 pt at 300 DPI'),
('over_100mb',      'Size limits','edge/over_100mb.pdf','{"mode":"OCR"}',NULL,'either',NULL,NULL,FALSE,'Only meaningful if generated with --big and uploaded: expect the 100 MB error. If the message says file not found, the test did not run'),
-- Bad inputs ---------------------------------------------------------------------------------------
('bad_corrupt',     'Bad input','edge/corrupt_truncated.pdf','{"mode":"OCR"}',NULL,'error',NULL,NULL,FALSE,'Truncated PDF'),
('bad_password',    'Bad input','edge/password_protected.pdf','{"mode":"OCR"}',NULL,'error',NULL,NULL,FALSE,'Encrypted PDF (user password)'),
('bad_empty_txt',   'Bad input','edge/empty.txt','{"mode":"OCR"}',NULL,'either',NULL,NULL,FALSE,'Zero-byte file'),
('bad_blank_pdf',   'Bad input','edge/blank_page.pdf','{"mode":"LAYOUT"}',NULL,'ok',1,NULL,FALSE,'Blank page: empty content, not an error'),
('bad_xlsx',        'Bad input','edge/unsupported.xlsx','{"mode":"OCR"}',NULL,'error',NULL,NULL,FALSE,'Unsupported type'),
-- Option rules -------------------------------------------------------------------------------------
('opt_agentic_img', 'Options','quarterly_report.pdf','{"mode":"AGENTIC","extract_images":true}',NULL,'error',NULL,NULL,FALSE,'Docs: not supported in AGENTIC (error or NULL)'),
('opt_ocr_img',     'Options','quarterly_report.pdf','{"mode":"OCR","extract_images":true}',NULL,'either',NULL,NULL,FALSE,'extract_images requires LAYOUT: error or silently ignored?'),
('opt_split_image', 'Options','receipt_photo.jpg','{"mode":"OCR","page_split":true}',NULL,'error',NULL,NULL,FALSE,'page_split is PDF/DOCX/PPTX only'),
('opt_filter_empty','Options','quarterly_report.pdf','{"mode":"LAYOUT","page_split":true}','[{"start":1,"end":1}]','error',NULL,NULL,FALSE,'Empty selection: documented row-level error'),
('opt_filter_oob',  'Options','quarterly_report.pdf','{"mode":"LAYOUT","page_split":true}','[{"start":10,"end":12}]','error',NULL,NULL,FALSE,'Pages beyond the end'),
('opt_filter_txt',  'Options','edge/meeting_notes.txt','{"mode":"OCR"}','[{"end":1}]','error',NULL,NULL,FALSE,'FL_FILTER_PAGES needs paginated input'),
('opt_page_filter', 'Options','quarterly_report.pdf','{"mode":"LAYOUT","page_filter":[{"start":1,"end":2}]}',NULL,'ok',1,NULL,FALSE,'page_filter option (not FL_FILTER_PAGES); implies page_split'),
('opt_both_filters','Options','quarterly_report.pdf','{"mode":"LAYOUT","page_filter":[{"start":0,"end":1}]}','[{"start":1,"end":2}]','error',NULL,NULL,FALSE,'Docs: do not combine page_filter with FL_FILTER_PAGES'),
('opt_bad_mode',    'Options','quarterly_report.pdf','{"mode":"FAST"}',NULL,'error',NULL,NULL,FALSE,'Unknown mode'),
('opt_unknown_key', 'Options','quarterly_report.pdf','{"mode":"OCR","dpi":600}',NULL,'either',NULL,NULL,FALSE,'Unknown option key: rejected or ignored?');

CALL RUN_EDGE_CASES(FALSE, NULL, 'File types');   -- ~10-20 min (file types already ran in 06)
-- re-run one area: CALL RUN_EDGE_CASES(FALSE, 'Options');
-- CALL RUN_EDGE_CASES(TRUE, 'Page limit');   -- EXPENSIVE: adds the two full 2,000-page runs

-- ---- Scoring -----------------------------------------------------------------------------
CREATE OR REPLACE VIEW EDGE_LATEST AS
SELECT c.*, p.run_id, p.mode, p.elapsed_ms, p.page_count, p.billed_pages, p.pages_returned,
       p.image_count, p.error_kind, p.error_msg, p.full_text,
       IFF(p.error_kind IS NULL, 'ok', 'error') AS observed_outcome
FROM EDGE_CASES c
JOIN PARSE_TEXT p ON p.tag = c.case_id
QUALIFY ROW_NUMBER() OVER (PARTITION BY c.case_id ORDER BY p.run_ts DESC) = 1;

CREATE OR REPLACE VIEW EDGE_CHECKS AS
WITH applicable AS (
  SELECT l.case_id, l.area, l.mode, l.file_name, l.full_text, l.billed_pages, l.image_count,
         g.check_id, g.check_type, g.expected, g.note
  FROM EDGE_LATEST l JOIN EDGE_GT g ON g.file_name = l.file_name
  WHERE l.error_kind IS NULL
    AND NOT (g.check_type = 'billed_pages' AND (l.page_ranges IS NOT NULL OR PARSE_JSON(l.opts):page_filter IS NOT NULL))
    AND NOT (g.check_type = 'image_count'  AND NOT COALESCE(PARSE_JSON(l.opts):extract_images::BOOLEAN, FALSE))
)
SELECT case_id, area, mode, file_name, check_id, check_type, expected, note,
  CASE check_type
    WHEN 'contains'     THEN IFF(CONTAINS(NORM(full_text), NORM(expected)), 'found', 'missing')
    WHEN 'cer'          THEN TO_VARCHAR(ROUND(100 * EDITDISTANCE(NORM(full_text), NORM(expected))
                                              / NULLIF(LENGTH(NORM(expected)), 0), 1)) || '%'
    WHEN 'image_count'  THEN TO_VARCHAR(image_count)
    WHEN 'billed_pages' THEN TO_VARCHAR(billed_pages)
    WHEN 'row_count'    THEN TO_VARCHAR(REGEXP_COUNT(full_text, 'CS-[0-9]{6}'))
  END AS observed,
  CASE check_type
    WHEN 'contains'     THEN CONTAINS(NORM(full_text), NORM(expected))
    WHEN 'cer'          THEN 100 * EDITDISTANCE(NORM(full_text), NORM(expected))
                               / NULLIF(LENGTH(NORM(expected)), 0) <= 5   -- pass at <= 5% CER
    WHEN 'image_count'  THEN image_count = expected::INT
    WHEN 'billed_pages' THEN billed_pages = expected::INT
    WHEN 'row_count'    THEN REGEXP_COUNT(full_text, 'CS-[0-9]{6}') = expected::INT
  END AS passed
FROM applicable;

CREATE OR REPLACE VIEW EDGE_REPORT AS
SELECT l.area, l.case_id, l.mode, l.file_name, l.expectation,
       l.expect_outcome, l.observed_outcome, l.expect_billed, l.expect_images, l.error_kind, LEFT(l.error_msg, 200) AS error_msg,
       l.elapsed_ms, l.page_count, l.billed_pages, l.image_count,
       COUNT_IF(ch.passed) AS checks_passed, COUNT(ch.check_id) AS checks_total,
       CASE
         WHEN l.expect_outcome <> 'either' AND l.expect_outcome <> l.observed_outcome      THEN 'UNEXPECTED'
         WHEN l.observed_outcome = 'ok' AND l.expect_billed IS NOT NULL
              AND l.billed_pages IS DISTINCT FROM l.expect_billed                         THEN 'UNEXPECTED'
         WHEN l.observed_outcome = 'ok' AND l.expect_images IS NOT NULL
              AND l.image_count IS DISTINCT FROM l.expect_images                          THEN 'UNEXPECTED'
         WHEN COUNT(ch.check_id) > 0 AND COUNT_IF(ch.passed) = 0                          THEN 'FAIL'
         WHEN COUNT(ch.check_id) > 0 AND COUNT_IF(ch.passed) < COUNT(ch.check_id)         THEN 'PARTIAL'
         WHEN l.expect_outcome = 'either'                                                 THEN 'INFO'
         ELSE 'AS EXPECTED'
       END AS verdict
FROM EDGE_LATEST l
LEFT JOIN EDGE_CHECKS ch ON ch.case_id = l.case_id
GROUP BY ALL;

-- ======================================================================================
-- Read-outs
-- ======================================================================================
-- 1. The whole suite
SELECT area, case_id, mode, verdict, expect_outcome, observed_outcome,
       checks_passed || '/' || checks_total AS checks, billed_pages, image_count, elapsed_ms, error_msg, expectation
FROM EDGE_REPORT ORDER BY area, case_id;

SELECT verdict, COUNT(*) FROM EDGE_REPORT GROUP BY 1 ORDER BY 2 DESC;

-- 2. Language league table (CER by language and mode)
SELECT REGEXP_SUBSTR(case_id, 'lang_([a-z]+)_', 1, 1, 'e') AS lang, mode, observed AS cer, passed, note
FROM EDGE_CHECKS WHERE area = 'Languages' ORDER BY TRY_TO_DOUBLE(REPLACE(observed, '%', ''));

-- 3. Smallest readable font size, digital vs scanned
SELECT case_id, check_id AS size, observed FROM EDGE_CHECKS WHERE area = 'Font size' ORDER BY case_id, check_id;

-- 4. Handwriting: which values were read correctly
SELECT check_id, expected,
       MAX(IFF(case_id = 'hw_ocr', observed, NULL))     AS ocr,
       MAX(IFF(case_id = 'hw_layout', observed, NULL))  AS layout,
       MAX(IFF(case_id = 'hw_agentic', observed, NULL)) AS agentic
FROM EDGE_CHECKS WHERE area = 'Handwriting' GROUP BY 1, 2 ORDER BY 1;

-- 5. Rotation: which angles were read
SELECT case_id, check_id AS angle, observed FROM EDGE_CHECKS WHERE area = 'Orientation' ORDER BY 1, 2;

-- 6. Every error message the function produced (useful for building retry/quarantine rules)
SELECT case_id, error_kind, error_msg FROM EDGE_LATEST WHERE error_kind IS NOT NULL ORDER BY error_kind, case_id;

-- ======================================================================================
-- L. Legacy SNOWFLAKE.CORTEX.PARSE_DOCUMENT vs AI_PARSE_DOCUMENT on the same scan
-- The May 2026 OCR upgrade happened in place, so there is no "before" model to call.
-- This only shows whether the legacy entry point now gives the same text. Needs 03 (GT_TEXT).
-- ======================================================================================
WITH legacy AS (
  SELECT AS_JSON(SNOWFLAKE.CORTEX.PARSE_DOCUMENT('@PARSE_POC.DOCS.DOC_STAGE', 'scanned_invoice_hi_en.pdf',
                                                  {'mode': 'OCR'})):content::STRING AS t
), current_ocr AS (
  SELECT full_text AS t FROM PARSE_TEXT
  WHERE file_name = 'scanned_invoice_hi_en.pdf' AND mode = 'OCR' AND tag = 'modes'
  QUALIFY ROW_NUMBER() OVER (ORDER BY run_ts DESC) = 1
)
SELECT 'legacy PARSE_DOCUMENT' AS fn,
       ROUND(100 * EDITDISTANCE(NORM(l.t), NORM(g.text)) / LENGTH(NORM(g.text)), 2) AS cer_pct
FROM legacy l, GT_TEXT g
UNION ALL
SELECT 'AI_PARSE_DOCUMENT',
       ROUND(100 * EDITDISTANCE(NORM(c.t), NORM(g.text)) / LENGTH(NORM(g.text)), 2)
FROM current_ocr c, GT_TEXT g;
