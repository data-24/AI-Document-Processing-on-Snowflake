-- =====================================================================================
-- AI_EXTRACT POC  |  05  Hard content, file types and languages
-- Every expected value comes from the generators' ground truth (edge_ground_truth.csv or
-- printed on the demo docs). Scores and citations on, so each value shows how sure it was.
-- =====================================================================================
USE ROLE PARSE_POC_ROLE; USE WAREHOUSE PARSE_POC_WH; USE SCHEMA PARSE_POC.DOCS;
ALTER SESSION SET USE_CACHED_RESULT = FALSE;

DELETE FROM AX_CASES WHERE area IN ('Hard content', 'File types', 'Languages');

-- ---- Hard content -------------------------------------------------------------------------
INSERT INTO AX_CASES (case_id, area, file_name, fmt, scores, citation, page_ranges, expect, outcome, note)
SELECT column1, 'Hard content', column2, column3, TRUE, TRUE, NULL, PARSE_JSON(column4), 'ok', column5 FROM VALUES
('hc_handwriting', 'edge/handwritten_claim_form.png',
 '{"name":"Farmer name","village":"Village","khasra":"Khasra number","area":"Area affected in acres","crop":"Crop","date":"Date of loss","mobile":"Mobile number","cause":"Cause of loss (कारण), in Hindi"}',
 '{"name":"Ramesh Chand Sharma","village":"Jahangirabad","khasra":"412/7","area":"3.5","crop":"Mustard","date":"02/11/2026","mobile":"9811 204 337","cause":"ओलावृष्टि से फसल नष्ट"}',
 'Handwritten claim form, 8 values incl. one in Hindi'),
('hc_chart_values', 'quarterly_report.pdf',
 '{"north_q3":"Q3 FY27 revenue of the North region in INR crore","east_q3":"Q3 FY27 revenue of the East region in INR crore","south_q2":"Q2 FY27 revenue of the South region in INR crore","dec_processing":"Average claims processing time in December, in days","first_step":"Name of the first box in the pipeline diagram"}',
 '{"north_q3":"47.9","east_q3":"21.3","south_q2":"29.4","dec_processing":"3.5","first_step":"S3"}',
 'Chart labels, table cell, text and a diagram box in a 3-page report'),
('hc_bilingual_scan', 'scanned_invoice_hi_en.pdf',
 '{"invoice_no":"Invoice number","seller":"Seller name in English","buyer_hi":"Buyer name in Hindi","seller_gstin":"Seller GSTIN","taxable":"Taxable value","total":"Grand total"}',
 '{"invoice_no":"SGT/2026-27/0418","seller":"SHREE GANESH TRADERS","buyer_hi":"हरित कृषि सेवा केंद्र","seller_gstin":"09ABCDE1234F1Z5","taxable":"1,57,400.00","total":"1,85,732.00"}',
 'Skewed, noisy bilingual scan'),
('hc_rotated', 'edge/rotated_pages.pdf',
 '{"p1":"Reference code printed on page 1","p2":"Reference code printed on page 2","p3":"Reference code printed on page 3","p4":"Reference code printed on page 4"}',
 '{"p1":"ROTUP-RNKKA","p2":"ROTRT-7JTPM","p3":"ROTDN-DMR6X","p4":"ROTLT-T7YPA"}',
 'Pages scanned at 0 / 90 / 180 / 270 degrees'),
('hc_receipt_png', 'edge/receipt_photo.png', '{"total":"Total amount paid"}', '{"total":"388.50"}', 'Phone photo of a receipt'),
('hc_receipt_tiff', 'edge/receipt_scan.tiff', '{"total":"Total amount paid"}', '{"total":"388.50"}', 'Scanned receipt (TIFF)'),
('hc_blank_page', 'edge/blank_page.pdf', '{"invoice_no":"Invoice number"}', '{}', 'Blank page: should return nothing, not invent a value'),
('hc_oversize_page', 'edge/oversize_page.pdf', '{"code":"Reference code starting with BIG"}', '{"code":"BIG-EEKYT"}', '2600x2600 pt page (documented max 2400)');

-- ---- File types ----------------------------------------------------------------------------
INSERT INTO AX_CASES (case_id, area, file_name, fmt, scores, citation, page_ranges, expect, outcome, note)
SELECT column1, 'File types', column2, column3, TRUE, TRUE, NULL, PARSE_JSON(column4), column5, column6 FROM VALUES
('ft_docx', 'edge/policy_document.docx',
 '{"codes":"All reference codes that start with DOCX-","sugarcane":"Value shown for Sugarcane in the table"}',
 '{"codes":"DOCX-6EAMK","sugarcane":"3,960"}', 'ok', 'Word'),
('ft_pptx', 'edge/product_deck.pptx',
 '{"codes":"All reference codes that start with PPTX-","bulandshahr":"Value shown for Bulandshahr in the table"}',
 '{"codes":"PPTX-D3UCA","bulandshahr":"1,204"}', 'ok', 'PowerPoint'),
('ft_html', 'edge/web_article.html', '{"codes":"All reference codes that start with HTML-"}', '{"codes":"HTML-9YUKV"}', 'ok', 'HTML'),
('ft_txt', 'edge/meeting_notes.txt', '{"code":"Reference code that starts with TXT-"}', '{"code":"TXT-UPMFJ"}', 'ok', 'Plain text'),
('ft_tiff_multi', 'edge/multipage_scan.tiff', '{"page_count":"How many pages or frames does this document have?"}', '{}', 'ok', 'Multi-frame TIFF: are frames 2-3 read? (inspect)'),
('ft_xlsx', 'edge/unsupported.xlsx', '{"anything":"What is in cell A1?"}', '{"anything":"a"}', 'ok', 'Excel: rejected by AI_PARSE_DOCUMENT; AI_EXTRACT read it (cell A1 = a)');

-- ---- Languages (same sentence in 9 languages: claim must be filed within 72 hours) ----------
INSERT INTO AX_CASES (case_id, area, file_name, fmt, scores, citation, page_ranges, expect, outcome, note)
SELECT 'lang_' || l, 'Languages', 'edge/lang_' || l || '.pdf',
       '{"hours":"Within how many hours must the claim be filed? Answer with digits only.","summary":"Summarise the text in one English sentence."}',
       TRUE, FALSE, NULL, PARSE_JSON('{"hours":"72"}'), 'ok',
       IFF(l IN ('ar', 'bn'), 'not on the documented language list (control)', 'documented language')
FROM (SELECT column1 l FROM VALUES ('en'), ('hi'), ('zh'), ('ru'), ('uk'), ('tr'), ('ro'), ('ar'), ('bn'));

CALL RUN_AX_CASES('Hard content');
CALL RUN_AX_CASES('File types');
CALL RUN_AX_CASES('Languages');

-- ---- Results ---------------------------------------------------------------------------------
SELECT area, case_id, verdict, checks, passed, elapsed_ms, error_msg, note
FROM AX_REPORT WHERE area IN ('Hard content', 'File types', 'Languages') ORDER BY area, case_id;

SELECT case_id, field, expected, got, score, cited_page, passed
FROM AX_FIELD_CHECKS WHERE area IN ('Hard content', 'File types', 'Languages') ORDER BY case_id, field;

-- Blank page and multi-frame TIFF: what did it return?
SELECT tag, result:response, result:scoring FROM AX_LATEST WHERE tag IN ('hc_blank_page', 'ft_tiff_multi');
-- Language summaries (English) for a quick read
SELECT tag, result:response:summary::STRING AS english_summary FROM AX_LATEST WHERE tag LIKE 'lang_%' ORDER BY tag;
