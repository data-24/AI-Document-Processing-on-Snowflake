-- =====================================================================================
-- AI_EXTRACT POC  |  06  Pages and limits
-- Nov 2026 update: AI_EXTRACT page limit raised to 1,000 pages (from 125). Max file 100 MB.
-- long_contract_300p.pdf: contract no. on page 1, penalty on page 150, governing law on page 290.
-- FL_FILTER_PAGES ranges are 0-based, end exclusive; citation pages are 1-based in the ORIGINAL file.
-- =====================================================================================
USE ROLE PARSE_POC_ROLE; USE WAREHOUSE PARSE_POC_WH; USE SCHEMA PARSE_POC.DOCS;
ALTER SESSION SET USE_CACHED_RESULT = FALSE;
ALTER SESSION SET STATEMENT_TIMEOUT_IN_SECONDS = 3600;

DELETE FROM AX_CASES WHERE area = 'Pages & limits';
INSERT INTO AX_CASES (case_id, area, file_name, fmt, scores, citation, page_ranges, expect, outcome, note)
SELECT column1, 'Pages & limits', column2, column3, TRUE, TRUE, column4, PARSE_JSON(column5), column6, column7 FROM VALUES
-- the cheap, informative cases
('pl_300_page150_only', 'extract/long_contract_300p.pdf', '{"penalty":"Penalty per day of delay"}',
 '[{"start":149,"end":150}]', '{"penalty":"12,500"}', 'ok', 'FL_FILTER_PAGES: only page 150 (1 page billed?); citation page should be 150'),
('pl_300_wrong_page', 'extract/long_contract_300p.pdf', '{"penalty":"Penalty per day of delay"}',
 '[{"start":0,"end":1}]', '{}', 'ok', 'Value is NOT on the selected page: does it say so, or invent one? (inspect)'),
('pl_300_three_pages', 'extract/long_contract_300p.pdf',
 '{"contract_number":"Contract number","penalty":"Penalty per day of delay","governing_law":"Governing law"}',
 '[{"start":0,"end":1},{"start":149,"end":150},{"start":289,"end":290}]',
 '{"contract_number":"MSA-2026-48213","penalty":"12,500","governing_law":"Lucknow"}', 'ok', 'Three separate single pages, 3 pages billed'),
-- the full 300-page document: over the old 125-page limit, under the new 1,000
('pl_300_full', 'extract/long_contract_300p.pdf',
 '{"contract_number":"Contract number","penalty":"Penalty per day of delay","governing_law":"Governing law"}',
 NULL, '{"contract_number":"MSA-2026-48213","penalty":"12,500","governing_law":"Lucknow"}', 'ok', '300 pages: values on pages 1, 150, 290'),
-- limits and bad input
('pl_2000_tail', 'edge/pages_2000_at_limit.pdf', '{"code":"Page reference code printed on the last page"}',
 '[{"start":-1}]', '{}', 'error', '2,000-page file, last page only: selection does NOT get under the 1,000-page limit'),
('pl_over_100mb', 'edge/over_100mb.pdf', '{"x":"Title"}', NULL, '{}', 'error', '135 MB file (needs the optional big file on the stage)'),
('pl_corrupt', 'edge/corrupt_truncated.pdf', '{"x":"Title"}', NULL, '{}', 'error', 'Truncated PDF'),
('pl_password', 'edge/password_protected.pdf', '{"x":"Title"}', NULL, '{}', 'error', 'Password-protected PDF'),
('pl_empty', 'edge/empty.txt', '{"x":"Title"}', NULL, '{}', 'error', 'Zero-byte file'),
('pl_filter_oob', 'extract/long_contract_300p.pdf', '{"x":"Title"}', '[{"start":400,"end":401}]', '{}', 'error', 'Page selection past the end'),
-- the over-limit document LAST and on its own: if it is not rejected it would bill up to 2,000 pages
('pl_2000_full', 'edge/pages_2000_at_limit.pdf', '{"code":"Page reference code printed on the first page"}',
 NULL, '{}', 'error', '2,000 pages: over the 1,000-page AI_EXTRACT limit, expect a clear error and no charge');

-- 1) single-page and bad-input cases first (cheap)
CALL RUN_EXTRACT('extract/long_contract_300p.pdf', '{"penalty":"Penalty per day of delay"}', TRUE, TRUE, '[{"start":149,"end":150}]', 'pl_300_page150_only');
CALL RUN_EXTRACT('extract/long_contract_300p.pdf', '{"penalty":"Penalty per day of delay"}', TRUE, TRUE, '[{"start":0,"end":1}]', 'pl_300_wrong_page');
CALL RUN_EXTRACT('extract/long_contract_300p.pdf', '{"contract_number":"Contract number","penalty":"Penalty per day of delay","governing_law":"Governing law"}', TRUE, TRUE, '[{"start":0,"end":1},{"start":149,"end":150},{"start":289,"end":290}]', 'pl_300_three_pages');
CALL RUN_EXTRACT('edge/pages_2000_at_limit.pdf', '{"code":"Page reference code printed on the last page"}', TRUE, TRUE, '[{"start":-1}]', 'pl_2000_tail');
CALL RUN_EXTRACT('edge/over_100mb.pdf', '{"x":"Title"}', TRUE, TRUE, NULL, 'pl_over_100mb');
CALL RUN_EXTRACT('edge/corrupt_truncated.pdf', '{"x":"Title"}', TRUE, TRUE, NULL, 'pl_corrupt');
CALL RUN_EXTRACT('edge/password_protected.pdf', '{"x":"Title"}', TRUE, TRUE, NULL, 'pl_password');
CALL RUN_EXTRACT('edge/empty.txt', '{"x":"Title"}', TRUE, TRUE, NULL, 'pl_empty');
CALL RUN_EXTRACT('extract/long_contract_300p.pdf', '{"x":"Title"}', TRUE, TRUE, '[{"start":400,"end":401}]', 'pl_filter_oob');
-- 2) the full 300-page document
CALL RUN_EXTRACT('extract/long_contract_300p.pdf', '{"contract_number":"Contract number","penalty":"Penalty per day of delay","governing_law":"Governing law"}', TRUE, TRUE, NULL, 'pl_300_full');
-- 3) over the page limit, alone
CALL RUN_EXTRACT('edge/pages_2000_at_limit.pdf', '{"code":"Page reference code printed on the first page"}', TRUE, TRUE, NULL, 'pl_2000_full');

-- ---- Results ---------------------------------------------------------------------------------
SELECT case_id, verdict, checks, passed, elapsed_ms, error_msg, note FROM AX_REPORT WHERE area = 'Pages & limits' ORDER BY case_id;
SELECT case_id, field, expected, got, score, cited_page, passed FROM AX_FIELD_CHECKS WHERE area = 'Pages & limits' ORDER BY case_id, field;
-- The wrong-page probe: honest "not found" or an invented value?
SELECT tag, result:response, result:scoring FROM AX_LATEST WHERE tag = 'pl_300_wrong_page';
