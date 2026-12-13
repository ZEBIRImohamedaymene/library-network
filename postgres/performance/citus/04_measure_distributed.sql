-- ============================================================================
-- Library Network — Component C bonus (Citus distribution)
-- 04_measure_distributed.sql : the same Q1 on the distributed table.
--
-- 04.1 measures with the borrowed_on B-tree (the tuned state).
-- 04.2 drops the index on the distributed table (Citus propagates the DDL).
-- 04.3 measures the parallel scan without the index.
-- 04.4 restores the index so the cluster ends in the tuned state.
--
-- EXPLAIN (ANALYZE, BUFFERS) on Citus shows the coordinator plan and one
-- representative worker task; `Task Count: 8` confirms all shards ran.
-- ============================================================================

\set ON_ERROR_STOP on
\pset pager off
\timing on

\echo '=== Citus 04.1 Distributed: Q1 WITH index ==='
\echo '--- run 1 (warm-up) ---'
EXPLAIN (ANALYZE, BUFFERS)
SELECT date_trunc('day', l.borrowed_on) AS day,
       count(*) AS loans
FROM library.loan l
WHERE l.borrowed_on >= TIMESTAMPTZ '2024-09-02 00:00:00+00'
  AND l.borrowed_on <  TIMESTAMPTZ '2024-09-09 00:00:00+00'
GROUP BY 1
ORDER BY 1;

\echo '--- run 2 (measured) ---'
EXPLAIN (ANALYZE, BUFFERS)
SELECT date_trunc('day', l.borrowed_on) AS day,
       count(*) AS loans
FROM library.loan l
WHERE l.borrowed_on >= TIMESTAMPTZ '2024-09-02 00:00:00+00'
  AND l.borrowed_on <  TIMESTAMPTZ '2024-09-09 00:00:00+00'
GROUP BY 1
ORDER BY 1;

\echo '=== Citus 04.2 Drop the borrowed_on index on the distributed table ==='
DROP INDEX library.idx_citus_loan_borrowed_on;
ANALYZE library.loan;

\echo '=== Citus 04.3 Distributed: Q1 WITHOUT index ==='
\echo '--- run 1 (warm-up) ---'
EXPLAIN (ANALYZE, BUFFERS)
SELECT date_trunc('day', l.borrowed_on) AS day,
       count(*) AS loans
FROM library.loan l
WHERE l.borrowed_on >= TIMESTAMPTZ '2024-09-02 00:00:00+00'
  AND l.borrowed_on <  TIMESTAMPTZ '2024-09-09 00:00:00+00'
GROUP BY 1
ORDER BY 1;

\echo '--- run 2 (measured) ---'
EXPLAIN (ANALYZE, BUFFERS)
SELECT date_trunc('day', l.borrowed_on) AS day,
       count(*) AS loans
FROM library.loan l
WHERE l.borrowed_on >= TIMESTAMPTZ '2024-09-02 00:00:00+00'
  AND l.borrowed_on <  TIMESTAMPTZ '2024-09-09 00:00:00+00'
GROUP BY 1
ORDER BY 1;

\echo '=== Citus 04.4 Restore the borrowed_on index ==='
CREATE INDEX idx_citus_loan_borrowed_on
    ON library.loan (borrowed_on);
ANALYZE library.loan;

SELECT 'Distributed measurements captured; index restored' AS status;
