-- =====================================================================================
-- AI_EXTRACT POC  |  02  Response formats
-- Same invoice (batch/inv_0001.pdf, clean, English) through every documented responseFormat
-- shape, plus a Hindi-language question on the bilingual scan, plus invalid formats that
-- should be rejected. Known values: invoice AF/2026-27/6918, total 15,95,100.31,
-- seller GSTIN 09ZMXQU2250X6ZF, 6 line items.
-- =====================================================================================
USE ROLE PARSE_POC_ROLE; USE WAREHOUSE PARSE_POC_WH; USE SCHEMA PARSE_POC.DOCS;
ALTER SESSION SET USE_CACHED_RESULT = FALSE;

DELETE FROM AX_CASES WHERE area = 'Formats';
INSERT INTO AX_CASES (case_id, area, file_name, fmt, scores, citation, page_ranges, expect, outcome, note)
SELECT column1, 'Formats', column2, column3, FALSE, FALSE, NULL, PARSE_JSON(column4), column5, column6 FROM VALUES
('fmt_object', 'batch/inv_0001.pdf',
 '{"invoice_no":"What is the invoice number?","grand_total":"What is the grand total?"}',
 '{"invoice_no":"AF/2026-27/6918","grand_total":"15,95,100.31"}', 'ok', 'Object of field: question (most common form)'),
('fmt_array', 'batch/inv_0001.pdf',
 '["What is the invoice number?","What is the grand total?"]',
 '{}', 'ok', 'Array of questions: response keys are the questions themselves (inspect raw)'),
('fmt_pairs', 'batch/inv_0001.pdf',
 '[["invoice_no","What is the invoice number?"],["grand_total","What is the grand total?"]]',
 '{"invoice_no":"AF/2026-27/6918","grand_total":"15,95,100.31"}', 'ok', 'Array of [label, question] pairs'),
('fmt_schema_string', 'batch/inv_0001.pdf',
 '{"schema":{"type":"object","properties":{"invoice_no":{"description":"Invoice number","type":"string"},"seller_gstin":{"description":"Seller GSTIN","type":"string"}}}}',
 '{"invoice_no":"AF/2026-27/6918","seller_gstin":"09ZMXQU2250X6ZF"}', 'ok', 'JSON schema, string fields'),
('fmt_schema_list', 'batch/inv_0001.pdf',
 '{"schema":{"type":"object","properties":{"items":{"description":"Description of every line item","type":"array"}}}}',
 '{"items":"Drip irrigation kit"}', 'ok', 'JSON schema, list field (6 items; full list scored in 03)'),
('fmt_schema_table', 'batch/inv_0001.pdf',
 '{"schema":{"type":"object","properties":{"lines":{"description":"Invoice line items table","type":"object","column_ordering":["description","qty","amount"],"properties":{"description":{"description":"Description","type":"array"},"qty":{"description":"Qty","type":"array"},"amount":{"description":"Amount","type":"array"}}}}}}',
 '{"lines":"Tarpaulin 12x15 ft"}', 'ok', 'JSON schema, table field (full table scored in 03)'),
('fmt_hindi_question', 'scanned_invoice_hi_en.pdf',
 '{"invoice_no":"बीजक संख्या क्या है?","buyer":"क्रेता का नाम क्या है?","grand_total":"कुल देय राशि क्या है?"}',
 '{"invoice_no":"SGT/2026-27/0418","buyer":"हरित कृषि सेवा केंद्र","grand_total":"1,85,732.00"}', 'ok', 'Questions written in Hindi on the bad bilingual scan'),
('fmt_bad_mix', 'batch/inv_0001.pdf',
 '{"schema":{"type":"object","properties":{"invoice_no":{"description":"Invoice number","type":"string"}}},"total":"What is the total?"}',
 '{}', 'error', 'Docs: schema cannot be combined with other keys'),
('fmt_bad_type', 'batch/inv_0001.pdf',
 '{"schema":{"type":"object","properties":{"grand_total":{"description":"Grand total","type":"number"}}}}',
 '{}', 'error', 'Docs: string is the only supported scalar type'),
('fmt_bad_ordering', 'batch/inv_0001.pdf',
 '{"schema":{"type":"object","properties":{"lines":{"description":"Line items","type":"object","column_ordering":["Description","qty"],"properties":{"description":{"description":"Description","type":"array"},"qty":{"description":"Qty","type":"array"}}}}}}',
 '{}', 'error', 'column_ordering is case-sensitive and must match property names');

CALL RUN_AX_CASES('Formats');

-- Results
SELECT case_id, verdict, checks, passed, elapsed_ms, error_msg, note FROM AX_REPORT WHERE area = 'Formats' ORDER BY case_id;
SELECT case_id, field, expected, got, passed FROM AX_FIELD_CHECKS WHERE area = 'Formats' ORDER BY case_id, field;
-- Raw shape of the array-of-questions form (keys = the question text)
SELECT tag, result:response FROM AX_LATEST WHERE tag = 'fmt_array';
