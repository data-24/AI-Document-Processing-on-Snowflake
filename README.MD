# AI Document Processing on Snowflake

An end to end evaluation of Snowflake's built in Cortex AI for extracting structured data from documents such as invoices. The project tests whether two Cortex functions, `AI_PARSE_DOCUMENT` and `AI_EXTRACT`, are accurate enough to trust in production, and shows a simple way to know when the AI is right.

## Overview

Businesses receive large volumes of documents (invoices, forms, PDFs and scans), and pulling clean structured data out of them has traditionally meant brittle OCR plus rules, or slow manual review. Snowflake now offers AI functions that do this natively in SQL, with no extra tooling and without the data ever leaving the platform.

This project answers two practical questions:

1. Are these functions accurate enough for real work?
2. How do you know when to trust the output?

## The pipeline

Everything runs in SQL, inside Snowflake:

```
Document in stage  ->  AI_PARSE_DOCUMENT  ->  AI_EXTRACT  ->  Clean structured table
```

| Function | What it does |
| --- | --- |
| `AI_PARSE_DOCUMENT` | Takes a PDF or image from a stage, reads it with AI, and returns the content as structured text while keeping layout and tables. Smart OCR that understands structure and hands back JSON. |
| `AI_EXTRACT` | Takes that content plus the fields you ask for (invoice number, date, total, line items) and returns each value, each with a confidence score. |

## How it was tested

Rather than eyeballing a few results, the evaluation uses a ground truth test set:

- **140+ documents** with known correct answers.
- **100 invoices** and their line item tables, totalling **2,005 cells**.
- The AI functions were run over every document, and the output was compared against the known answers.

**Straight through accuracy** is the headline metric: how often the AI got it right with no human touching the result.

## Results

| Metric | Result |
| --- | --- |
| Straight through accuracy (invoices) | **97%** |
| Accuracy on line item cells (2,005 cells) | **100%** |
| Share of data routed to a human | **~12%** |
| Errors caught by reviewing that 12% | **100%** |

### The key finding: confidence based review

Every value `AI_EXTRACT` returns comes with a confidence score, and the low confidence values are where the errors hide. By routing only the lowest confidence slice (about 12% of the data) to a human reviewer, **100% of the errors were caught while checking only 12% of the output**.

The rule of thumb: automate the confident majority, review only the uncertain slice.

## Cost

Cost was measured by mode from Snowflake's usage history, so accuracy and spend can be balanced deliberately rather than guessed.

## Tech stack

- Snowflake Cortex AI (`AI_PARSE_DOCUMENT`, `AI_EXTRACT`)
- Snowflake stages for document storage
- SQL for the full pipeline
- Snowflake usage history for cost measurement

## Example usage

```sql
-- 1. Parse a document from a stage into structured content
SELECT AI_PARSE_DOCUMENT(
  TO_FILE('@my_stage', 'invoice_001.pdf')
) AS parsed;

-- 2. Extract the fields you need, each with a confidence score
SELECT AI_EXTRACT(
  parsed,
  ['invoice_number', 'invoice_date', 'total_amount', 'line_items']
) AS extracted
FROM parsed_documents;

-- 3. Route low confidence values to human review
SELECT *
FROM extracted_values
WHERE confidence < 0.80;
```

> Note: function signatures and arguments may vary by Snowflake release. Check the current Cortex documentation for exact syntax.

## Takeaways

1. **Production grade document extraction, natively in Snowflake** — no extra tooling, and the data never leaves the platform.
2. **Trust the AI through confidence based review**, not by checking everything by hand.
3. **Cost is measurable and controllable.**

## Author

**Priyanka Pandey** — Data and Analytics Engineer
