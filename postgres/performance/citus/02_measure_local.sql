-- ============================================================================
-- Library Network — Component C bonus (Citus distribution)
-- 02_measure_local.sql : Q1 on the coordinator before distribution.
--
-- 02.1 measures the plain local table without the Component C B-tree.
-- 02.2 adds the same B-tree used in the main study.
-- 02.3 repeats the measurement with the index.
--
-- Each query runs twice: the first run warms the cache, the second is the
-- measured run used in the report.  The local table is still a normal
-- PostgreSQL table at this point, so this is the single-node baseline.
-- ============================================================================

\set ON_ERROR_STOP on
\pset pager off
\timing on

-- The same representative query as Component C Q1.
\echo '=== Citus 02.1 Single-node (local table): Q1 WITHOUT index ==='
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

\echo '=== Citus 02.2 Create the Component C B-tree on the local table ==='
CREATE INDEX idx_citus_loan_borrowed_on
    ON library.loan (borrowed_on);
ANALYZE library.loan;

\echo '=== Citus 02.3 Single-node (local table): Q1 WITH index ==='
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

SELECT 'Single-node measurements captured' AS status;
