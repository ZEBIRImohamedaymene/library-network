-- ============================================================================
-- Library Network — Component C (performance & tuning)
-- 06_write_cost.sql : the index write-cost trade-off, measured two ways
--
-- PART 1 (real path).  Insert 20,000 returned loans into library.loan with
-- and without the Component C indexes.  Every round is rolled back and
-- VACUUM (ANALYZE) runs between rounds, so each round starts from the same
-- physical state.  This measures the cost the application actually pays,
-- including the audit trigger and foreign-key checks.
--
-- PART 2 (isolated).  Two identical probe tables in a throw-away schema;
-- one carries the same three B-trees that the loan table gets, the other
-- only its primary key.  Both are prefilled with 300,000 rows, then each
-- receives three rolled-back inserts of 100,000 rows.  This isolates pure
-- index maintenance from the trigger and shows the per-row overhead.
--
-- The script finishes with the Component C indexes present and the probe
-- schema removed, i.e. the database stays in the tuned state.
-- ============================================================================

\set ON_ERROR_STOP on
\pset pager off
\timing on

-- ============================================================================
-- PART 1 — real insert path
-- ============================================================================

\echo '=== C6.0 Drop Component C indexes (write benchmark WITHOUT them) ==='
DROP INDEX IF EXISTS library.idx_perf_loan_borrowed_on;
DROP INDEX IF EXISTS library.idx_perf_loan_returned_on;
DROP INDEX IF EXISTS library.idx_perf_title_subjects;
DROP INDEX IF EXISTS library.idx_perf_copy_title;
DROP INDEX IF EXISTS library.idx_perf_loan_copy;
VACUUM (ANALYZE) library.loan;

\echo '=== C6.1 Real path WITHOUT indexes — round 1 ==='
BEGIN;
EXPLAIN (ANALYZE, BUFFERS)
INSERT INTO library.loan (member_id, copy_id, borrowed_on, due_on, returned_on, status)
SELECT 1 + ((g * 37) % 2000),
       1 + ((g * 7919) % 30000),
       ts,
       ts + INTERVAL '14 days',
       ts + INTERVAL '6 days',
       'returned'
FROM generate_series(1, 20000) AS g
CROSS JOIN LATERAL (
    SELECT TIMESTAMPTZ '2025-06-01 08:00:00+00'
           + (g % 50) * INTERVAL '1 day' AS ts
) AS s;
ROLLBACK;
VACUUM (ANALYZE) library.loan;

\echo '=== C6.2 Real path WITHOUT indexes — round 2 ==='
BEGIN;
EXPLAIN (ANALYZE, BUFFERS)
INSERT INTO library.loan (member_id, copy_id, borrowed_on, due_on, returned_on, status)
SELECT 1 + ((g * 37) % 2000),
       1 + ((g * 7919) % 30000),
       ts,
       ts + INTERVAL '14 days',
       ts + INTERVAL '6 days',
       'returned'
FROM generate_series(1, 20000) AS g
CROSS JOIN LATERAL (
    SELECT TIMESTAMPTZ '2025-06-01 08:00:00+00'
           + (g % 50) * INTERVAL '1 day' AS ts
) AS s;
ROLLBACK;
VACUUM (ANALYZE) library.loan;

\echo '=== C6.3 Real path WITHOUT indexes — round 3 ==='
BEGIN;
EXPLAIN (ANALYZE, BUFFERS)
INSERT INTO library.loan (member_id, copy_id, borrowed_on, due_on, returned_on, status)
SELECT 1 + ((g * 37) % 2000),
       1 + ((g * 7919) % 30000),
       ts,
       ts + INTERVAL '14 days',
       ts + INTERVAL '6 days',
       'returned'
FROM generate_series(1, 20000) AS g
CROSS JOIN LATERAL (
    SELECT TIMESTAMPTZ '2025-06-01 08:00:00+00'
           + (g % 50) * INTERVAL '1 day' AS ts
) AS s;
ROLLBACK;

\echo '=== C6.4 Re-create Component C indexes (write benchmark WITH them) ==='
SET maintenance_work_mem = '256MB';
CREATE INDEX idx_perf_loan_borrowed_on ON library.loan (borrowed_on);
CREATE INDEX idx_perf_loan_returned_on ON library.loan (returned_on) WHERE status = 'returned';
CREATE INDEX idx_perf_title_subjects ON library.title USING gin (subjects);
CREATE INDEX idx_perf_copy_title ON library.copy (title_id);
CREATE INDEX idx_perf_loan_copy ON library.loan (copy_id);
VACUUM (ANALYZE) library.loan;

\echo '=== C6.5 Real path WITH indexes — round 1 ==='
BEGIN;
EXPLAIN (ANALYZE, BUFFERS)
INSERT INTO library.loan (member_id, copy_id, borrowed_on, due_on, returned_on, status)
SELECT 1 + ((g * 37) % 2000),
       1 + ((g * 7919) % 30000),
       ts,
       ts + INTERVAL '14 days',
       ts + INTERVAL '6 days',
       'returned'
FROM generate_series(1, 20000) AS g
CROSS JOIN LATERAL (
    SELECT TIMESTAMPTZ '2025-06-01 08:00:00+00'
           + (g % 50) * INTERVAL '1 day' AS ts
) AS s;
ROLLBACK;
VACUUM (ANALYZE) library.loan;

\echo '=== C6.6 Real path WITH indexes — round 2 ==='
BEGIN;
EXPLAIN (ANALYZE, BUFFERS)
INSERT INTO library.loan (member_id, copy_id, borrowed_on, due_on, returned_on, status)
SELECT 1 + ((g * 37) % 2000),
       1 + ((g * 7919) % 30000),
       ts,
       ts + INTERVAL '14 days',
       ts + INTERVAL '6 days',
       'returned'
FROM generate_series(1, 20000) AS g
CROSS JOIN LATERAL (
    SELECT TIMESTAMPTZ '2025-06-01 08:00:00+00'
           + (g % 50) * INTERVAL '1 day' AS ts
) AS s;
ROLLBACK;
VACUUM (ANALYZE) library.loan;

\echo '=== C6.7 Real path WITH indexes — round 3 ==='
BEGIN;
EXPLAIN (ANALYZE, BUFFERS)
INSERT INTO library.loan (member_id, copy_id, borrowed_on, due_on, returned_on, status)
SELECT 1 + ((g * 37) % 2000),
       1 + ((g * 7919) % 30000),
       ts,
       ts + INTERVAL '14 days',
       ts + INTERVAL '6 days',
       'returned'
FROM generate_series(1, 20000) AS g
CROSS JOIN LATERAL (
    SELECT TIMESTAMPTZ '2025-06-01 08:00:00+00'
           + (g % 50) * INTERVAL '1 day' AS ts
) AS s;
ROLLBACK;

-- ============================================================================
-- PART 2 — isolated index maintenance benchmark
-- ============================================================================

\echo '=== C6.8 Create isolated probe tables (300,000 rows each, no C indexes) ==='
DROP SCHEMA IF EXISTS library_perf CASCADE;
CREATE SCHEMA library_perf;

CREATE TABLE library_perf.write_plain (
    loan_id     BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    member_id   INT NOT NULL,
    copy_id     INT NOT NULL,
    borrowed_on TIMESTAMPTZ NOT NULL,
    due_on      TIMESTAMPTZ NOT NULL,
    returned_on TIMESTAMPTZ,
    status      TEXT NOT NULL
);

CREATE TABLE library_perf.write_indexed
    (LIKE library_perf.write_plain INCLUDING ALL);

INSERT INTO library_perf.write_plain
    (member_id, copy_id, borrowed_on, due_on, returned_on, status)
SELECT 1 + ((g::BIGINT * 37) % 2000),
       1 + ((g::BIGINT * 7919) % 30000),
       ts,
       ts + INTERVAL '14 days',
       ts + INTERVAL '6 days',
       'returned'
FROM generate_series(1, 300000) AS g
CROSS JOIN LATERAL (
    SELECT TIMESTAMPTZ '2024-01-01 08:00:00+00'
           + (g % 700) * INTERVAL '1 day' AS ts
) AS s;

INSERT INTO library_perf.write_indexed
    (member_id, copy_id, borrowed_on, due_on, returned_on, status)
SELECT 1 + ((g::BIGINT * 37) % 2000),
       1 + ((g::BIGINT * 7919) % 30000),
       ts,
       ts + INTERVAL '14 days',
       ts + INTERVAL '6 days',
       'returned'
FROM generate_series(1, 300000) AS g
CROSS JOIN LATERAL (
    SELECT TIMESTAMPTZ '2024-01-01 08:00:00+00'
           + (g % 700) * INTERVAL '1 day' AS ts
) AS s;

\echo '=== C6.9 Add the three loan B-trees to the indexed probe only ==='
CREATE INDEX idx_write_borrowed_on ON library_perf.write_indexed (borrowed_on);
CREATE INDEX idx_write_returned_on ON library_perf.write_indexed (returned_on)
    WHERE status = 'returned';
CREATE INDEX idx_write_copy_id ON library_perf.write_indexed (copy_id);

VACUUM (ANALYZE) library_perf.write_plain;
VACUUM (ANALYZE) library_perf.write_indexed;

\echo '=== C6.10 Isolated probe WITHOUT indexes — round 1 ==='
BEGIN;
EXPLAIN (ANALYZE)
INSERT INTO library_perf.write_plain
    (member_id, copy_id, borrowed_on, due_on, returned_on, status)
SELECT 1 + ((g::BIGINT * 37) % 2000),
       1 + ((g::BIGINT * 7919) % 30000),
       ts,
       ts + INTERVAL '14 days',
       ts + INTERVAL '6 days',
       'returned'
FROM generate_series(1, 100000) AS g
CROSS JOIN LATERAL (
    SELECT TIMESTAMPTZ '2025-06-01 08:00:00+00'
           + (g % 50) * INTERVAL '1 day' AS ts
) AS s;
ROLLBACK;

\echo '=== C6.11 Isolated probe WITH indexes — round 1 ==='
BEGIN;
EXPLAIN (ANALYZE)
INSERT INTO library_perf.write_indexed
    (member_id, copy_id, borrowed_on, due_on, returned_on, status)
SELECT 1 + ((g::BIGINT * 37) % 2000),
       1 + ((g::BIGINT * 7919) % 30000),
       ts,
       ts + INTERVAL '14 days',
       ts + INTERVAL '6 days',
       'returned'
FROM generate_series(1, 100000) AS g
CROSS JOIN LATERAL (
    SELECT TIMESTAMPTZ '2025-06-01 08:00:00+00'
           + (g % 50) * INTERVAL '1 day' AS ts
) AS s;
ROLLBACK;

\echo '=== C6.12 Isolated probe WITHOUT indexes — round 2 ==='
BEGIN;
EXPLAIN (ANALYZE)
INSERT INTO library_perf.write_plain
    (member_id, copy_id, borrowed_on, due_on, returned_on, status)
SELECT 1 + ((g::BIGINT * 37) % 2000),
       1 + ((g::BIGINT * 7919) % 30000),
       ts,
       ts + INTERVAL '14 days',
       ts + INTERVAL '6 days',
       'returned'
FROM generate_series(1, 100000) AS g
CROSS JOIN LATERAL (
    SELECT TIMESTAMPTZ '2025-06-01 08:00:00+00'
           + (g % 50) * INTERVAL '1 day' AS ts
) AS s;
ROLLBACK;

\echo '=== C6.13 Isolated probe WITH indexes — round 2 ==='
BEGIN;
EXPLAIN (ANALYZE)
INSERT INTO library_perf.write_indexed
    (member_id, copy_id, borrowed_on, due_on, returned_on, status)
SELECT 1 + ((g::BIGINT * 37) % 2000),
       1 + ((g::BIGINT * 7919) % 30000),
       ts,
       ts + INTERVAL '14 days',
       ts + INTERVAL '6 days',
       'returned'
FROM generate_series(1, 100000) AS g
CROSS JOIN LATERAL (
    SELECT TIMESTAMPTZ '2025-06-01 08:00:00+00'
           + (g % 50) * INTERVAL '1 day' AS ts
) AS s;
ROLLBACK;

\echo '=== C6.14 Isolated probe WITHOUT indexes — round 3 ==='
BEGIN;
EXPLAIN (ANALYZE)
INSERT INTO library_perf.write_plain
    (member_id, copy_id, borrowed_on, due_on, returned_on, status)
SELECT 1 + ((g::BIGINT * 37) % 2000),
       1 + ((g::BIGINT * 7919) % 30000),
       ts,
       ts + INTERVAL '14 days',
       ts + INTERVAL '6 days',
       'returned'
FROM generate_series(1, 100000) AS g
CROSS JOIN LATERAL (
    SELECT TIMESTAMPTZ '2025-06-01 08:00:00+00'
           + (g % 50) * INTERVAL '1 day' AS ts
) AS s;
ROLLBACK;

\echo '=== C6.15 Isolated probe WITH indexes — round 3 ==='
BEGIN;
EXPLAIN (ANALYZE)
INSERT INTO library_perf.write_indexed
    (member_id, copy_id, borrowed_on, due_on, returned_on, status)
SELECT 1 + ((g::BIGINT * 37) % 2000),
       1 + ((g::BIGINT * 7919) % 30000),
       ts,
       ts + INTERVAL '14 days',
       ts + INTERVAL '6 days',
       'returned'
FROM generate_series(1, 100000) AS g
CROSS JOIN LATERAL (
    SELECT TIMESTAMPTZ '2025-06-01 08:00:00+00'
           + (g % 50) * INTERVAL '1 day' AS ts
) AS s;
ROLLBACK;

\echo '=== C6.16 Clean up the probe schema ==='
DROP SCHEMA library_perf CASCADE;

\echo '=== C6.17 Final state: Component C indexes present ==='
SELECT indexname FROM pg_indexes
WHERE schemaname = 'library' AND indexname LIKE 'idx_perf_%'
ORDER BY indexname;

SELECT 'Write-cost benchmark complete; tuned state restored' AS status;
