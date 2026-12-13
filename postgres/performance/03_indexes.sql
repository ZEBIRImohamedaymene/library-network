-- ============================================================================
-- Library Network — Component C (performance & tuning)
-- 03_indexes.sql : the tuned index set
--
-- Three primary indexes, one per representative query:
--   idx_perf_loan_borrowed_on  B-tree  -> Q1 weekly circulation range
--   idx_perf_loan_returned_on  partial B-tree -> Q2 latest-returns feed
--   idx_perf_title_subjects    GIN     -> Q3 subject array containment
--
-- Two supporting B-trees let Q3 follow the joins by nested loop instead of
-- scanning 30,000 copies and 1,000,000 loans for one subject:
--   idx_perf_copy_title  on copy(title_id)
--   idx_perf_loan_copy   on loan(copy_id)  (all loans; the existing partial
--                                           unique index only covers open ones)
--
-- Safe to re-run (DROP IF EXISTS before every CREATE).
-- ============================================================================

\set ON_ERROR_STOP on
\pset pager off
\timing on

SET maintenance_work_mem = '256MB';

\echo '=== C3.1 Create Component C indexes ==='
DROP INDEX IF EXISTS library.idx_perf_loan_borrowed_on;
DROP INDEX IF EXISTS library.idx_perf_loan_returned_on;
DROP INDEX IF EXISTS library.idx_perf_title_subjects;
DROP INDEX IF EXISTS library.idx_perf_copy_title;
DROP INDEX IF EXISTS library.idx_perf_loan_copy;

-- Q1: range scan / index-only scan on the loan timestamp.
CREATE INDEX idx_perf_loan_borrowed_on
    ON library.loan (borrowed_on);

-- Q2: only returned rows can answer "latest returns", and the ordering is
-- supplied by the index so LIMIT 50 stops after 50 entries.
CREATE INDEX idx_perf_loan_returned_on
    ON library.loan (returned_on)
    WHERE status = 'returned';

-- Q3: multikey array containment (@>, &&, <@).
CREATE INDEX idx_perf_title_subjects
    ON library.title USING gin (subjects);

-- Q3 join support.
CREATE INDEX idx_perf_copy_title
    ON library.copy (title_id);
CREATE INDEX idx_perf_loan_copy
    ON library.loan (copy_id);

VACUUM (ANALYZE) library.loan;
VACUUM (ANALYZE) library.copy;
VACUUM (ANALYZE) library.title;

\echo '=== C3.2 Indexes now present ==='
SELECT indexname, indexdef
FROM pg_indexes
WHERE schemaname = 'library'
  AND indexname LIKE 'idx_perf_%'
ORDER BY indexname;

SELECT 'Component C indexes created' AS status;
