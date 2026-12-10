-- Upload every sample document and answer file for BOTH POCs.
-- Run from the kit's ROOT folder (the one containing START_HERE.md):
--   snow sql -f common/setup/upload_all.sql
-- PUT runs client-side, so it does not work from a Snowsight worksheet; use drag-and-drop there,
-- keeping the stage layout below.
--
-- Local folder                        ->  stage path (what the SQL scripts read)
--   common/sample_docs/demo/*         ->  @DOC_STAGE/            (top level)
--   common/sample_docs/edge/*         ->  @DOC_STAGE/edge/
--   common/sample_docs/batch/*        ->  @DOC_STAGE/batch/
--   common/sample_docs/extract/*      ->  @DOC_STAGE/extract/
--   common/ground_truth/edge_*.csv    ->  @DOC_STAGE/edge/
--   common/ground_truth/batch_*.csv   ->  @DOC_STAGE/batch/
--   common/ground_truth/extract_*.csv ->  @DOC_STAGE/extract/
USE ROLE PARSE_POC_ROLE;
USE SCHEMA PARSE_POC.DOCS;

PUT file://common/sample_docs/demo/*            @DOC_STAGE          AUTO_COMPRESS = FALSE OVERWRITE = TRUE;
PUT file://common/sample_docs/edge/*            @DOC_STAGE/edge     AUTO_COMPRESS = FALSE OVERWRITE = TRUE;
PUT file://common/sample_docs/batch/*           @DOC_STAGE/batch    AUTO_COMPRESS = FALSE OVERWRITE = TRUE;
PUT file://common/sample_docs/extract/*         @DOC_STAGE/extract  AUTO_COMPRESS = FALSE OVERWRITE = TRUE;
PUT file://common/ground_truth/edge_*.csv       @DOC_STAGE/edge     AUTO_COMPRESS = FALSE OVERWRITE = TRUE;
PUT file://common/ground_truth/batch_*.csv      @DOC_STAGE/batch    AUTO_COMPRESS = FALSE OVERWRITE = TRUE;
PUT file://common/ground_truth/extract_*.csv    @DOC_STAGE/extract  AUTO_COMPRESS = FALSE OVERWRITE = TRUE;

ALTER STAGE DOC_STAGE REFRESH;
SELECT IFF(CONTAINS(relative_path, '/'), SPLIT_PART(relative_path, '/', 1), '(top level)') AS folder, COUNT(*) AS files
FROM DIRECTORY(@DOC_STAGE) GROUP BY 1 ORDER BY 1;
-- Expect: (top level) 3, batch 103 (100 PDFs + 3 CSVs), edge ~35, extract 3
