-- ============================================================================
-- Library Network — Component C (performance & tuning)
-- 02_measure_before.sql : untuned baseline
--
-- Drops every Component C index if it exists, refreshes statistics, then
-- captures EXPLAIN (ANALYZE, BUFFERS) for the three representative queries.
-- Each query is executed twice: run 1 warms the buffer cache, run 2 is the
-- number reported in the study.  The write-cost benchmark lives in
-- 06_write_cost.sql so that the read measurements stay isolated.
--
-- Run:
--   docker exec -i library-network-postgres psql -U student -d advdb \
--     < postgres/performance/02_measure_before.sql
-- ============================================================================

\set ON_ERROR_STOP on
\pset pager off
\timing on

\echo '=== C2.0 Guarantee the untuned state ==='
DROP INDEX IF EXISTS library.idx_perf_loan_borrowed_on;
DROP INDEX IF EXISTS library.idx_perf_loan_returned_on;
DROP INDEX IF EXISTS library.idx_perf_title_subjects;
DROP INDEX IF EXISTS library.idx_perf_copy_title;
DROP INDEX IF EXISTS library.idx_perf_loan_copy;
VACUUM (ANALYZE) library.loan;
VACUUM (ANALYZE) library.loan_event;
VACUUM (ANALYZE) library.copy;
VACUUM (ANALYZE) library.title;

\echo '=== C2.1 Q1 BEFORE — weekly circulation report (borrowed_on range) ==='
\echo '--- Q1 run 1 (warm-up) ---'
EXPLAIN (ANALYZE, BUFFERS)
SELECT date_trunc('day', l.borrowed_on) AS day,
       count(*) AS loans
FROM library.loan l
WHERE l.borrowed_on >= TIMESTAMPTZ '2024-09-02 00:00:00+00'
  AND l.borrowed_on <  TIMESTAMPTZ '2024-09-09 00:00:00+00'
GROUP BY 1
ORDER BY 1;

\echo '--- Q1 run 2 (measured) ---'
EXPLAIN (ANALYZE, BUFFERS)
SELECT date_trunc('day', l.borrowed_on) AS day,
       count(*) AS loans
FROM library.loan l
WHERE l.borrowed_on >= TIMESTAMPTZ '2024-09-02 00:00:00+00'
  AND l.borrowed_on <  TIMESTAMPTZ '2024-09-09 00:00:00+00'
GROUP BY 1
ORDER BY 1;

\echo '=== C2.2 Q2 BEFORE — latest 50 returns (desk feed, ordered by returned_on) ==='
\echo '--- Q2 run 1 (warm-up) ---'
EXPLAIN (ANALYZE, BUFFERS)
SELECT l.loan_id,
       m.full_name,
       t.title,
       b.name AS branch,
       l.returned_on
FROM library.loan l
JOIN library.member m ON m.member_id = l.member_id
JOIN library.copy   c ON c.copy_id  = l.copy_id
JOIN library.title  t ON t.title_id = c.title_id
JOIN library.branch b ON b.branch_id = c.branch_id
WHERE l.status = 'returned'
ORDER BY l.returned_on DESC
LIMIT 50;

\echo '--- Q2 run 2 (measured) ---'
EXPLAIN (ANALYZE, BUFFERS)
SELECT l.loan_id,
       m.full_name,
       t.title,
       b.name AS branch,
       l.returned_on
FROM library.loan l
JOIN library.member m ON m.member_id = l.member_id
JOIN library.copy   c ON c.copy_id  = l.copy_id
JOIN library.title  t ON t.title_id = c.title_id
JOIN library.branch b ON b.branch_id = c.branch_id
WHERE l.status = 'returned'
ORDER BY l.returned_on DESC
LIMIT 50;

\echo '=== C2.3 Q3 BEFORE — precise subject facet + circulation (array containment) ==='
\echo '--- Q3 run 1 (warm-up) ---'
EXPLAIN (ANALYZE, BUFFERS)
SELECT t.title_id,
       t.title,
       count(l.loan_id) AS loan_count
FROM library.title t
JOIN library.copy c     ON c.title_id = t.title_id
LEFT JOIN library.loan l ON l.copy_id = c.copy_id
WHERE t.subjects @> ARRAY['inheritance']
GROUP BY t.title_id, t.title
ORDER BY loan_count DESC;

\echo '--- Q3 run 2 (measured) ---'
EXPLAIN (ANALYZE, BUFFERS)
SELECT t.title_id,
       t.title,
       count(l.loan_id) AS loan_count
FROM library.title t
JOIN library.copy c     ON c.title_id = t.title_id
LEFT JOIN library.loan l ON l.copy_id = c.copy_id
WHERE t.subjects @> ARRAY['inheritance']
GROUP BY t.title_id, t.title
ORDER BY loan_count DESC;

SELECT 'Baseline captured (untuned state)' AS status;
