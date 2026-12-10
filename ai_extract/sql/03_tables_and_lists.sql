-- =====================================================================================
-- AI_EXTRACT POC  |  03  Tables and lists
-- A. 100 invoices in ONE statement: scalar fields + a list + the line-item TABLE, with
--    scores and citations. Scored against 100 invoices / 401 line items of ground truth.
-- B. Document tables: 150-row table over 4 pages; two tables on one page (steering by description).
-- =====================================================================================
USE ROLE PARSE_POC_ROLE; USE WAREHOUSE PARSE_POC_WH; USE SCHEMA PARSE_POC.DOCS;
ALTER SESSION SET USE_CACHED_RESULT = FALSE;

-- ---- A. Batch: one statement, 100 files ---------------------------------------------------
CREATE OR REPLACE TABLE AX_BATCH (file_name STRING, r VARIANT, query_id STRING);
INSERT INTO AX_BATCH (file_name, r)
SELECT file_name,
       AS_JSON(AI_EXTRACT(file => TO_FILE('@DOC_STAGE', file_name), responseFormat => {
         'schema': {'type': 'object', 'properties': {
           'invoice_no':   {'description': 'Invoice number', 'type': 'string'},
           'invoice_date': {'description': 'Invoice date', 'type': 'string'},
           'seller_gstin': {'description': 'GSTIN of the seller, printed under the seller name', 'type': 'string'},
           'buyer_gstin':  {'description': 'GSTIN of the buyer', 'type': 'string'},
           'grand_total':  {'description': 'Grand total amount', 'type': 'string'},
           'items':        {'description': 'English description of every line item', 'type': 'array'},
           'lines': {'description': 'Line items table', 'type': 'object',
                     'column_ordering': ['description', 'hsn', 'qty', 'rate', 'amount'],
                     'properties': {
                       'description': {'description': 'Description', 'type': 'array'},
                       'hsn':         {'description': 'HSN', 'type': 'array'},
                       'qty':         {'description': 'Qty', 'type': 'array'},
                       'rate':        {'description': 'Rate', 'type': 'array'},
                       'amount':      {'description': 'Amount', 'type': 'array'}}}}}},
       scores => TRUE, citation => TRUE))
FROM AX_BATCH_GT;
SET q_batch = LAST_QUERY_ID();
UPDATE AX_BATCH SET query_id = $q_batch;

-- timing of the batch statement
CREATE TABLE IF NOT EXISTS AX_TIMING (step STRING, docs INT, query_id STRING, elapsed_ms INT, logged_at TIMESTAMP_LTZ DEFAULT CURRENT_TIMESTAMP());
INSERT INTO AX_TIMING (step, docs, query_id, elapsed_ms)
SELECT 'batch_file_100', 100, query_id, total_elapsed_time
FROM TABLE(INFORMATION_SCHEMA.QUERY_HISTORY_BY_SESSION(RESULT_LIMIT => 50)) WHERE query_id = $q_batch;

SELECT COUNT(*) AS docs, COUNT_IF(NOT IS_NULL_VALUE(r:error)) AS errors FROM AX_BATCH;

-- ---- Scalar fields: correct? (amounts compared as numbers, IDs and dates normalised) -------
CREATE OR REPLACE VIEW AX_BATCH_FIELDS AS
WITH f AS (
  SELECT b.file_name, g.quality, g.language, 'invoice_no' AS field, g.invoice_no AS expected,
         b.r:response:invoice_no::STRING AS got, b.r:scoring:scores:invoice_no:score::FLOAT AS score, b.r:citations:bounding_boxes:invoice_no[0]:page::INT AS cited_page
  FROM AX_BATCH b JOIN AX_BATCH_GT g ON g.file_name = b.file_name
  UNION ALL
  SELECT b.file_name, g.quality, g.language, 'invoice_date' AS field, g.date_as_printed || '|' || TO_VARCHAR(g.invoice_date) AS expected,
         b.r:response:invoice_date::STRING AS got, b.r:scoring:scores:invoice_date:score::FLOAT AS score, b.r:citations:bounding_boxes:invoice_date[0]:page::INT AS cited_page
  FROM AX_BATCH b JOIN AX_BATCH_GT g ON g.file_name = b.file_name
  UNION ALL
  SELECT b.file_name, g.quality, g.language, 'seller_gstin' AS field, g.seller_gstin AS expected,
         b.r:response:seller_gstin::STRING AS got, b.r:scoring:scores:seller_gstin:score::FLOAT AS score, b.r:citations:bounding_boxes:seller_gstin[0]:page::INT AS cited_page
  FROM AX_BATCH b JOIN AX_BATCH_GT g ON g.file_name = b.file_name
  UNION ALL
  SELECT b.file_name, g.quality, g.language, 'buyer_gstin' AS field, g.buyer_gstin AS expected,
         b.r:response:buyer_gstin::STRING AS got, b.r:scoring:scores:buyer_gstin:score::FLOAT AS score, b.r:citations:bounding_boxes:buyer_gstin[0]:page::INT AS cited_page
  FROM AX_BATCH b JOIN AX_BATCH_GT g ON g.file_name = b.file_name
  UNION ALL
  SELECT b.file_name, g.quality, g.language, 'grand_total' AS field, TO_VARCHAR(g.grand_total) AS expected,
         b.r:response:grand_total::STRING AS got, b.r:scoring:scores:grand_total:score::FLOAT AS score, b.r:citations:bounding_boxes:grand_total[0]:page::INT AS cited_page
  FROM AX_BATCH b JOIN AX_BATCH_GT g ON g.file_name = b.file_name
)
SELECT *,
       COALESCE(CASE field
         WHEN 'grand_total'  THEN TRY_TO_NUMBER(REGEXP_REPLACE(got, '[^0-9.]', ''), 14, 2) = TRY_TO_NUMBER(expected, 14, 2)
         WHEN 'invoice_date' THEN NORM(got) IN (NORM(SPLIT_PART(expected, '|', 1)), NORM(SPLIT_PART(expected, '|', 2)))  -- as printed or ISO
         ELSE UPPER(REGEXP_REPLACE(got, '[^A-Za-z0-9/-]', '')) = UPPER(expected)
       END, FALSE) AS correct                                                              -- missing value = wrong
FROM f;

SELECT field, COUNT(*) n, ROUND(100 * AVG(correct::INT), 1) AS acc_pct FROM AX_BATCH_FIELDS GROUP BY 1 ORDER BY 1;

-- ---- List: items[] vs ground-truth descriptions -----------------------------------------
CREATE OR REPLACE VIEW AX_BATCH_LIST AS
SELECT g.file_name, ANY_VALUE(g.quality) AS quality, ANY_VALUE(g.language) AS language,
       ANY_VALUE(g.line_item_count) AS expected_items,
       ANY_VALUE(ARRAY_SIZE(b.r:response:items)) AS got_items,
       COUNT_IF(ARRAY_CONTAINS(l.description::VARIANT, b.r:response:items)) AS exact_matches,
       ANY_VALUE(b.r:scoring:scores:items:score::FLOAT) AS score
FROM AX_BATCH_GT g
JOIN AX_BATCH b ON b.file_name = g.file_name
JOIN AX_LINES_GT l ON l.file_name = g.file_name
GROUP BY g.file_name;

SELECT COUNT(*) invoices, COUNT_IF(got_items = expected_items) AS right_count,
       COUNT_IF(exact_matches = expected_items) AS all_items_exact,
       ROUND(100 * SUM(exact_matches) / SUM(expected_items), 1) AS item_recall_pct
FROM AX_BATCH_LIST;

-- ---- Table: lines{} -> one row per extracted row, matched to ground truth by row order -----
CREATE OR REPLACE VIEW AX_BATCH_TABLE_ROWS AS
SELECT b.file_name, i.index + 1 AS line_no,
       i.value::STRING                                AS description,
       b.r:response:lines:hsn[i.index]::STRING         AS hsn,
       b.r:response:lines:qty[i.index]::STRING         AS qty,
       b.r:response:lines:rate[i.index]::STRING        AS rate,
       b.r:response:lines:amount[i.index]::STRING      AS amount
FROM AX_BATCH b, LATERAL FLATTEN(input => b.r:response:lines:description) i;

CREATE OR REPLACE VIEW AX_BATCH_TABLE_CELLS AS
WITH c AS (
  SELECT g.file_name, q.quality, q.language, g.line_no, 'description' AS col, g.description AS expected, t.description AS got
  FROM AX_LINES_GT g JOIN AX_BATCH_GT q ON q.file_name = g.file_name
  LEFT JOIN AX_BATCH_TABLE_ROWS t ON t.file_name = g.file_name AND t.line_no = g.line_no
  UNION ALL
  SELECT g.file_name, q.quality, q.language, g.line_no, 'hsn' AS col, g.hsn AS expected, t.hsn AS got
  FROM AX_LINES_GT g JOIN AX_BATCH_GT q ON q.file_name = g.file_name
  LEFT JOIN AX_BATCH_TABLE_ROWS t ON t.file_name = g.file_name AND t.line_no = g.line_no
  UNION ALL
  SELECT g.file_name, q.quality, q.language, g.line_no, 'qty' AS col, TO_VARCHAR(g.qty) AS expected, t.qty AS got
  FROM AX_LINES_GT g JOIN AX_BATCH_GT q ON q.file_name = g.file_name
  LEFT JOIN AX_BATCH_TABLE_ROWS t ON t.file_name = g.file_name AND t.line_no = g.line_no
  UNION ALL
  SELECT g.file_name, q.quality, q.language, g.line_no, 'rate' AS col, TO_VARCHAR(g.rate) AS expected, t.rate AS got
  FROM AX_LINES_GT g JOIN AX_BATCH_GT q ON q.file_name = g.file_name
  LEFT JOIN AX_BATCH_TABLE_ROWS t ON t.file_name = g.file_name AND t.line_no = g.line_no
  UNION ALL
  SELECT g.file_name, q.quality, q.language, g.line_no, 'amount' AS col, TO_VARCHAR(g.amount) AS expected, t.amount AS got
  FROM AX_LINES_GT g JOIN AX_BATCH_GT q ON q.file_name = g.file_name
  LEFT JOIN AX_BATCH_TABLE_ROWS t ON t.file_name = g.file_name AND t.line_no = g.line_no
)
SELECT *,
       COALESCE(CASE WHEN col IN ('qty', 'rate', 'amount')
            THEN TRY_TO_NUMBER(REGEXP_REPLACE(got, '[^0-9.]', ''), 14, 2) = TRY_TO_NUMBER(expected, 14, 2)
            ELSE NORM(got) LIKE '%' || NORM(expected) || '%' END, FALSE) AS correct   -- missing row = wrong
FROM c;

-- cell accuracy by column, rows recovered, invoices with a fully correct table
SELECT col, COUNT(*) cells, ROUND(100 * AVG(correct::INT), 1) AS acc_pct FROM AX_BATCH_TABLE_CELLS GROUP BY 1 ORDER BY 1;
SELECT (SELECT COUNT(*) FROM AX_BATCH_TABLE_ROWS) AS rows_extracted, (SELECT COUNT(*) FROM AX_LINES_GT) AS rows_expected,
       (SELECT COUNT(*) FROM (SELECT file_name FROM AX_BATCH_TABLE_CELLS GROUP BY 1 HAVING BOOLAND_AGG(correct))) AS invoices_table_perfect;
SELECT quality, ROUND(100 * AVG(correct::INT), 1) AS cell_acc_pct,
       COUNT(DISTINCT IFF(NOT correct, file_name, NULL)) AS invoices_with_a_wrong_cell
FROM AX_BATCH_TABLE_CELLS GROUP BY 1 ORDER BY 1;
SELECT language, ROUND(100 * AVG(correct::INT), 1) AS cell_acc_pct FROM AX_BATCH_TABLE_CELLS GROUP BY 1;

-- straight-through: every scalar field AND every table cell right
CREATE OR REPLACE VIEW AX_BATCH_STP AS
SELECT g.file_name, g.quality, g.language,
       COALESCE(f.ok, FALSE) AS fields_ok, COALESCE(c.ok, FALSE) AS table_ok
FROM AX_BATCH_GT g
LEFT JOIN (SELECT file_name, BOOLAND_AGG(COALESCE(correct, FALSE)) ok FROM AX_BATCH_FIELDS GROUP BY 1) f ON f.file_name = g.file_name
LEFT JOIN (SELECT file_name, BOOLAND_AGG(COALESCE(correct, FALSE)) ok FROM AX_BATCH_TABLE_CELLS GROUP BY 1) c ON c.file_name = g.file_name;
SELECT quality, COUNT(*) invoices, COUNT_IF(fields_ok AND table_ok) AS fully_correct,
       ROUND(100 * COUNT_IF(fields_ok AND table_ok) / COUNT(*), 1) AS stp_pct
FROM AX_BATCH_STP GROUP BY ROLLUP(quality) ORDER BY 1;

-- What went wrong (first 25 wrong cells / fields)
SELECT 'cell' kind, file_name, quality, col AS field, expected, got FROM AX_BATCH_TABLE_CELLS WHERE NOT correct
UNION ALL
SELECT 'field', file_name, quality, field, expected, got FROM AX_BATCH_FIELDS WHERE NOT correct
ORDER BY 1, 2 LIMIT 25;

-- ---- B. Document tables -----------------------------------------------------------------
DELETE FROM AX_CASES WHERE area = 'Tables';
INSERT INTO AX_CASES (case_id, area, file_name, fmt, scores, citation, page_ranges, expect, outcome, note)
SELECT column1, 'Tables', column2, column3, TRUE, TRUE, NULL, PARSE_JSON(column4), 'ok', column5 FROM VALUES
('tbl_150_rows', 'edge/multipage_table.pdf',
 '{"schema":{"type":"object","properties":{"register":{"description":"Policy register table","type":"object","column_ordering":["policy_no","district","crop","sum_insured","status"],"properties":{"policy_no":{"description":"Policy no","type":"array"},"district":{"description":"District","type":"array"},"crop":{"description":"Crop","type":"array"},"sum_insured":{"description":"Sum insured (INR)","type":"array"},"status":{"description":"Status","type":"array"}}}}}}',
 '{}', '150-row table across ~4 pages, header repeated on every page (scored below)'),
('tbl_two_tables', 'extract/purchase_order_multi_table.pdf',
 '{"schema":{"type":"object","properties":{"po_number":{"description":"Purchase order number","type":"string"},"ordered":{"description":"Table A - Items ordered","type":"object","column_ordering":["item","qty_ordered"],"properties":{"item":{"description":"Item","type":"array"},"qty_ordered":{"description":"Qty ordered","type":"array"}}},"delivered":{"description":"Table B - Items delivered so far","type":"object","column_ordering":["item","qty_delivered"],"properties":{"item":{"description":"Item","type":"array"},"qty_delivered":{"description":"Qty delivered","type":"array"}}}}}}',
 '{"po_number":"PO-2026-7741"}', 'Two tables on one page: does description steer each table to the right one?');

CALL RUN_AX_CASES('Tables');

-- 150-row table: rows recovered and spot rows (1, 75, 150 from edge ground truth)
SELECT ARRAY_SIZE(result:response:register:policy_no) AS rows_extracted, 150 AS rows_expected,
       ARRAY_CONTAINS('CS-100037'::VARIANT, result:response:register:policy_no) AS row_1,
       ARRAY_CONTAINS('CS-102775'::VARIANT, result:response:register:policy_no) AS row_75,
       ARRAY_CONTAINS('CS-105550'::VARIANT, result:response:register:policy_no) AS row_150,
       ARRAY_SIZE(ARRAY_DISTINCT(result:response:register:policy_no)) AS distinct_policy_nos,
       result:scoring:scores:register:score::FLOAT AS score,
       (SELECT COUNT(DISTINCT b.value:page) FROM AX_LATEST x, LATERAL FLATTEN(input => x.result:citations:bounding_boxes:register) b
         WHERE x.tag = 'tbl_150_rows') AS pages_cited,
       elapsed_ms
FROM AX_LATEST
WHERE tag = 'tbl_150_rows';

-- Two tables: did each property get the right table?
SELECT result:response:po_number::STRING AS po,
       result:response:ordered:item   AS ordered_items,   result:response:ordered:qty_ordered     AS ordered_qty,
       result:response:delivered:item AS delivered_items, result:response:delivered:qty_delivered AS delivered_qty,
       ARRAY_SIZE(result:response:ordered:item) = 4 AND ARRAY_CONTAINS('600'::VARIANT, result:response:ordered:qty_ordered) AS ordered_ok,
       ARRAY_SIZE(result:response:delivered:item) = 3 AND ARRAY_CONTAINS('450'::VARIANT, result:response:delivered:qty_delivered) AS delivered_ok
FROM AX_LATEST WHERE tag = 'tbl_two_tables';
