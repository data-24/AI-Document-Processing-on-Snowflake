-- =====================================================================================
-- AI_PARSE_DOCUMENT POC  |  04  Images: LAYOUT extract_images (GA) vs AGENTIC (Preview)
--   LAYOUT + extract_images : gives you the image bytes (base64) + bounding box. You decide
--                             what to do with them. Max 50 images/doc, no extra cost.
--   AGENTIC                 : no bytes, but each visual comes back typed (chart/table/
--                             diagram/...) with a summary and structured details.
-- =====================================================================================
USE ROLE PARSE_POC_ROLE; USE WAREHOUSE PARSE_POC_WH; USE SCHEMA PARSE_POC.DOCS;
ALTER SESSION SET USE_CACHED_RESULT = FALSE;   -- every run is a real run (timing + billing)

-- =====================================================================================
-- A. LAYOUT + extract_images
-- =====================================================================================
CALL RUN_PARSE('quarterly_report.pdf', '{"mode":"LAYOUT","page_split":true,"extract_images":true}', NULL, 'images');

-- One row per extracted image, with page and bounding box
CREATE OR REPLACE VIEW LAYOUT_IMAGES AS
SELECT r.run_id, r.file_name,
       p.value:index::INT                      AS page_index,
       i.value:id::STRING                      AS image_id,
       i.value:top_left_x::FLOAT               AS x0,
       i.value:top_left_y::FLOAT               AS y0,
       i.value:bottom_right_x::FLOAT           AS x1,
       i.value:bottom_right_y::FLOAT           AS y1,
       LENGTH(i.value:image_base64::STRING)    AS b64_len,
       i.value:image_base64::STRING            AS image_base64
FROM PARSE_RUNS r,
     LATERAL FLATTEN(input => r.result:pages) p,
     LATERAL FLATTEN(input => p.value:images) i
WHERE r.tag = 'images' AND r.mode = 'LAYOUT' AND r.error_kind IS NULL
QUALIFY r.run_ts = MAX(r.run_ts) OVER ();

SELECT page_index, image_id, x0, y0, x1, y1, b64_len FROM LAYOUT_IMAGES ORDER BY page_index;
-- Expect 3 images: bar chart + line chart at page_index 1, diagram at page_index 2.

-- Describe each extracted image with AI_EXTRACT (needs binary, so strip the data-URI prefix)
SELECT page_index, image_id,
       AI_EXTRACT(
         file_data      => BASE64_DECODE_BINARY(REGEXP_REPLACE(image_base64, '^data:image/[^;]+;base64,', '')),
         responseFormat => {'what':    'What kind of visual is this and what does it show?',
                            'numbers': 'List every number visible in the image with its label'}
       ) AS description
FROM LAYOUT_IMAGES ORDER BY page_index;

-- ---- Write extracted images to a stage as real files --------------------------------
CREATE OR REPLACE PROCEDURE SAVE_EXTRACTED_IMAGES(RUN_ID STRING, DEST STRING)  -- DEST like '@IMAGE_OUT_STAGE/report'
RETURNS ARRAY
LANGUAGE PYTHON
RUNTIME_VERSION = '3.11'
PACKAGES = ('snowflake-snowpark-python')
HANDLER = 'run'
AS
$$
import base64, io, re

def run(session, run_id, dest):
    if not dest.startswith('@'):
        raise ValueError("DEST must be a stage path starting with '@'")
    dest = dest.rstrip('/')
    rows = session.sql(
        "SELECT page_index, image_id, image_base64 FROM PARSE_POC.DOCS.LAYOUT_IMAGES WHERE run_id = ?",
        params=[run_id]).collect()
    written = []
    for r in rows:
        m = re.match(r'^data:image/([a-zA-Z0-9]+);base64,', r['IMAGE_BASE64'] or '')
        ext = (m.group(1) if m else 'png').replace('jpeg', 'jpg')
        raw = base64.b64decode(re.sub(r'^data:image/[^;]+;base64,', '', r['IMAGE_BASE64']))
        name = f"p{r['PAGE_INDEX']}_{re.sub(r'[^A-Za-z0-9_-]', '_', str(r['IMAGE_ID']))}.{ext}"
        session.file.put_stream(io.BytesIO(raw), f"{dest}/{name}", auto_compress=False, overwrite=True)
        written.append(f"{dest}/{name}")
    return written
$$;

SET rid = (SELECT ANY_VALUE(run_id) FROM LAYOUT_IMAGES);
CALL SAVE_EXTRACTED_IMAGES($rid, '@IMAGE_OUT_STAGE/quarterly_report');
ALTER STAGE IMAGE_OUT_STAGE REFRESH;
SELECT relative_path, size FROM DIRECTORY(@IMAGE_OUT_STAGE);

-- =====================================================================================
-- B. AGENTIC: typed understanding of every visual (Preview, best-effort schema)
-- =====================================================================================
-- (02 already ran AGENTIC with page_split on this file; reuse the latest run)
CREATE OR REPLACE VIEW AGENTIC_VISUALS AS
SELECT r.run_id, r.file_name,
       p.value:index::INT                        AS page_index,
       i.value:id::STRING                        AS image_id,
       i.value:results:image_type::STRING        AS image_type,
       i.value:results:summary::STRING           AS summary,
       i.value:results:details                   AS details,
       i.value:results                           AS raw_results
FROM PARSE_RUNS r,
     LATERAL FLATTEN(input => r.result:pages) p,
     LATERAL FLATTEN(input => p.value:images) i
WHERE r.tag = 'modes' AND r.mode = 'AGENTIC' AND r.file_name = 'quarterly_report.pdf' AND r.error_kind IS NULL
QUALIFY r.run_ts = MAX(r.run_ts) OVER ();
-- If this returns nothing, inspect the raw shape: images may sit at the top level
-- (result:images) rather than per page. SELECT result FROM PARSE_RUNS WHERE mode='AGENTIC';

SELECT page_index, image_type, summary FROM AGENTIC_VISUALS ORDER BY page_index;

-- Charts: pull the structured fields the docs list for image_type = 'chart'
SELECT page_index,
       details:chart_type::STRING  AS chart_type,
       details:title::STRING       AS title,
       details:x_axis              AS x_axis,
       details:y_axis              AS y_axis,
       details:series              AS series,
       details:key_values          AS key_values
FROM AGENTIC_VISUALS WHERE image_type = 'chart';

-- Diagrams: components and connections (should recover the 5-box pipeline on page 3)
SELECT page_index,
       details:diagram_type::STRING AS diagram_type,
       details:components           AS components,
       details:connections          AS connections,
       details:purpose::STRING      AS purpose
FROM AGENTIC_VISUALS WHERE image_type = 'diagram';

-- ---- Chart-reading accuracy check -----------------------------------------------------
-- Ground truth printed on the bar chart: Q3 FY27 North 47.9, West 36.2, South 34.6, East 21.3
-- The details schema is not enforced, so search the whole chart object for each value.
WITH truth(label, val) AS (
  SELECT * FROM VALUES ('North Q3', '47.9'), ('West Q3', '36.2'), ('South Q3', '34.6'), ('East Q3', '21.3'),
                       ('North Q2', '42.5'), ('West Q2', '38.1'), ('South Q2', '29.4'), ('East Q2', '17.8')
)
SELECT t.label, t.val,
       CONTAINS(TO_JSON(v.details), t.val) AS found_in_agentic_output
FROM truth t
CROSS JOIN (SELECT details FROM AGENTIC_VISUALS
            WHERE image_type = 'chart' AND details:chart_type::STRING = 'bar' LIMIT 1) v;  -- AGENTIC returned no title field
-- Q3 values are labelled on the bars; Q2 values are not, so they test whether the model
-- reads them off the axis. Expect the Q2 ones to be approximate or missing.
