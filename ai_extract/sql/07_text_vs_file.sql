-- =====================================================================================
-- AI_EXTRACT POC  |  07  Extract from text vs extract from the file
-- Same 100 invoices, same schema as 03, but the input is the LAYOUT text that
-- AI_PARSE_DOCUMENT produced in the parse POC (view BATCH_TEXT, script 08 of that POC).
-- Citations on text input return character offsets (text_spans) instead of page boxes.
-- Total cost of the text route = AI_PARSE_DOCUMENT (LAYOUT) + AI_EXTRACT on text; see 08.
-- =====================================================================================
USE ROLE PARSE_POC_ROLE; USE WAREHOUSE PARSE_POC_WH; USE SCHEMA PARSE_POC.DOCS;
ALTER SESSION SET USE_CACHED_RESULT = FALSE;

CREATE OR REPLACE TABLE AX_BATCH_TEXT_IN (file_name STRING, r VARIANT);
INSERT INTO AX_BATCH_TEXT_IN
SELECT file_name,
       AS_JSON(AI_EXTRACT(text => text, responseFormat => {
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
FROM BATCH_TEXT WHERE mode = 'LAYOUT' AND error IS NULL;
SET q_text = LAST_QUERY_ID();
INSERT INTO AX_TIMING (step, docs, query_id, elapsed_ms)
SELECT 'batch_text_100', 100, query_id, total_elapsed_time
FROM TABLE(INFORMATION_SCHEMA.QUERY_HISTORY_BY_SESSION(RESULT_LIMIT => 50)) WHERE query_id = $q_text;

-- Score it with exactly the same rules as 03 (fields + table cells)
CREATE OR REPLACE VIEW AX_TEXT_FIELDS AS
WITH f AS (
  SELECT b.file_name, g.quality, g.language, 'invoice_no' AS field, g.invoice_no AS expected,
         b.r:response:invoice_no::STRING AS got, b.r:scoring:scores:invoice_no:score::FLOAT AS score
  FROM AX_BATCH_TEXT_IN b JOIN AX_BATCH_GT g ON g.file_name = b.file_name
  UNION ALL
  SELECT b.file_name, g.quality, g.language, 'invoice_date' AS field, g.date_as_printed || '|' || TO_VARCHAR(g.invoice_date) AS expected,
         b.r:response:invoice_date::STRING AS got, b.r:scoring:scores:invoice_date:score::FLOAT AS score
  FROM AX_BATCH_TEXT_IN b JOIN AX_BATCH_GT g ON g.file_name = b.file_name
  UNION ALL
  SELECT b.file_name, g.quality, g.language, 'seller_gstin' AS field, g.seller_gstin AS expected,
         b.r:response:seller_gstin::STRING AS got, b.r:scoring:scores:seller_gstin:score::FLOAT AS score
  FROM AX_BATCH_TEXT_IN b JOIN AX_BATCH_GT g ON g.file_name = b.file_name
  UNION ALL
  SELECT b.file_name, g.quality, g.language, 'buyer_gstin' AS field, g.buyer_gstin AS expected,
         b.r:response:buyer_gstin::STRING AS got, b.r:scoring:scores:buyer_gstin:score::FLOAT AS score
  FROM AX_BATCH_TEXT_IN b JOIN AX_BATCH_GT g ON g.file_name = b.file_name
  UNION ALL
  SELECT b.file_name, g.quality, g.language, 'grand_total' AS field, TO_VARCHAR(g.grand_total) AS expected,
         b.r:response:grand_total::STRING AS got, b.r:scoring:scores:grand_total:score::FLOAT AS score
  FROM AX_BATCH_TEXT_IN b JOIN AX_BATCH_GT g ON g.file_name = b.file_name
)
SELECT *,
       COALESCE(CASE field
         WHEN 'grand_total'  THEN TRY_TO_NUMBER(REGEXP_REPLACE(got, '[^0-9.]', ''), 14, 2) = TRY_TO_NUMBER(expected, 14, 2)
         WHEN 'invoice_date' THEN NORM(got) IN (NORM(SPLIT_PART(expected, '|', 1)), NORM(SPLIT_PART(expected, '|', 2)))  -- as printed or ISO
         ELSE UPPER(REGEXP_REPLACE(got, '[^A-Za-z0-9/-]', '')) = UPPER(expected)
       END, FALSE) AS correct                                                              -- missing value = wrong
FROM f;

CREATE OR REPLACE VIEW AX_TEXT_TABLE_ROWS AS
SELECT b.file_name, i.index + 1 AS line_no, i.value::STRING AS description,
       b.r:response:lines:hsn[i.index]::STRING AS hsn, b.r:response:lines:qty[i.index]::STRING AS qty,
       b.r:response:lines:rate[i.index]::STRING AS rate, b.r:response:lines:amount[i.index]::STRING AS amount
FROM AX_BATCH_TEXT_IN b, LATERAL FLATTEN(input => b.r:response:lines:description) i;

CREATE OR REPLACE VIEW AX_TEXT_CELLS AS
WITH c AS (
  SELECT g.file_name, q.quality, q.language, g.line_no, 'description' AS col, g.description AS expected, t.description AS got
  FROM AX_LINES_GT g JOIN AX_BATCH_GT q ON q.file_name = g.file_name
  LEFT JOIN AX_TEXT_TABLE_ROWS t ON t.file_name = g.file_name AND t.line_no = g.line_no
  UNION ALL
  SELECT g.file_name, q.quality, q.language, g.line_no, 'hsn' AS col, g.hsn AS expected, t.hsn AS got
  FROM AX_LINES_GT g JOIN AX_BATCH_GT q ON q.file_name = g.file_name
  LEFT JOIN AX_TEXT_TABLE_ROWS t ON t.file_name = g.file_name AND t.line_no = g.line_no
  UNION ALL
  SELECT g.file_name, q.quality, q.language, g.line_no, 'qty' AS col, TO_VARCHAR(g.qty) AS expected, t.qty AS got
  FROM AX_LINES_GT g JOIN AX_BATCH_GT q ON q.file_name = g.file_name
  LEFT JOIN AX_TEXT_TABLE_ROWS t ON t.file_name = g.file_name AND t.line_no = g.line_no
  UNION ALL
  SELECT g.file_name, q.quality, q.language, g.line_no, 'rate' AS col, TO_VARCHAR(g.rate) AS expected, t.rate AS got
  FROM AX_LINES_GT g JOIN AX_BATCH_GT q ON q.file_name = g.file_name
  LEFT JOIN AX_TEXT_TABLE_ROWS t ON t.file_name = g.file_name AND t.line_no = g.line_no
  UNION ALL
  SELECT g.file_name, q.quality, q.language, g.line_no, 'amount' AS col, TO_VARCHAR(g.amount) AS expected, t.amount AS got
  FROM AX_LINES_GT g JOIN AX_BATCH_GT q ON q.file_name = g.file_name
  LEFT JOIN AX_TEXT_TABLE_ROWS t ON t.file_name = g.file_name AND t.line_no = g.line_no
)
SELECT *,
       COALESCE(CASE WHEN col IN ('qty', 'rate', 'amount')
            THEN TRY_TO_NUMBER(REGEXP_REPLACE(got, '[^0-9.]', ''), 14, 2) = TRY_TO_NUMBER(expected, 14, 2)
            ELSE NORM(got) LIKE '%' || NORM(expected) || '%' END, FALSE) AS correct   -- missing row = wrong
FROM c;

-- ---- Side by side ----------------------------------------------------------------------------
CREATE OR REPLACE TABLE AX_ROUTE_COMPARE AS
SELECT 'file' AS route, 'fields' AS what, ROUND(100 * AVG(correct::INT), 1) AS acc_pct, COUNT(*) n FROM AX_BATCH_FIELDS
UNION ALL SELECT 'text (LAYOUT)', 'fields', ROUND(100 * AVG(correct::INT), 1), COUNT(*) FROM AX_TEXT_FIELDS
UNION ALL SELECT 'file', 'table cells', ROUND(100 * AVG(correct::INT), 1), COUNT(*) FROM AX_BATCH_TABLE_CELLS
UNION ALL SELECT 'text (LAYOUT)', 'table cells', ROUND(100 * AVG(correct::INT), 1), COUNT(*) FROM AX_TEXT_CELLS
UNION ALL
SELECT 'file', 'invoices fully correct', ROUND(100 * COUNT_IF(fields_ok AND table_ok) / COUNT(*), 1), COUNT(*) FROM AX_BATCH_STP
UNION ALL
SELECT 'text (LAYOUT)', 'invoices fully correct', ROUND(100 * COUNT_IF(f_ok AND c_ok) / COUNT(*), 1), COUNT(*)
FROM (SELECT g.file_name, COALESCE(f.ok, FALSE) f_ok, COALESCE(c.ok, FALSE) c_ok
      FROM AX_BATCH_GT g
      LEFT JOIN (SELECT file_name, BOOLAND_AGG(correct) ok FROM AX_TEXT_FIELDS GROUP BY 1) f ON f.file_name = g.file_name
      LEFT JOIN (SELECT file_name, BOOLAND_AGG(correct) ok FROM AX_TEXT_CELLS GROUP BY 1) c ON c.file_name = g.file_name);
SELECT * FROM AX_ROUTE_COMPARE ORDER BY what, route;

-- per field and per quality
SELECT 'file' route, field, ROUND(100 * AVG(correct::INT), 1) acc FROM AX_BATCH_FIELDS GROUP BY 2
UNION ALL SELECT 'text', field, ROUND(100 * AVG(correct::INT), 1) FROM AX_TEXT_FIELDS GROUP BY 2 ORDER BY 2, 1;
SELECT 'file' route, quality, ROUND(100 * AVG(correct::INT), 1) cell_acc FROM AX_BATCH_TABLE_CELLS GROUP BY 2
UNION ALL SELECT 'text', quality, ROUND(100 * AVG(correct::INT), 1) FROM AX_TEXT_CELLS GROUP BY 2 ORDER BY 2, 1;

-- Text citations: character offsets into the input text
SELECT file_name, r:citations AS text_citations FROM AX_BATCH_TEXT_IN LIMIT 1;
SELECT * FROM AX_TIMING ORDER BY logged_at;
