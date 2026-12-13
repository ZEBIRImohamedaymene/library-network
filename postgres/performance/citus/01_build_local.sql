-- ============================================================================
-- Library Network — Component C bonus (Citus distribution)
-- 01_build_local.sql : build the hot table as a normal local table first.
--
-- This is the "single-node" control: a plain PostgreSQL table on the Citus
-- coordinator, before create_distributed_table is called.  The 1,000,000
-- rows use the same deterministic generator as Component C so the query
-- returns a comparable weekly circulation shape.
-- ============================================================================

\set ON_ERROR_STOP on
\pset pager off
\timing on

\echo '=== Citus 01.1 Reset and create the local table ==='
DROP TABLE IF EXISTS library.loan CASCADE;
CREATE SCHEMA IF NOT EXISTS library;

CREATE TABLE library.loan (
    loan_id     BIGINT PRIMARY KEY,
    member_id   INT NOT NULL,
    copy_id     INT NOT NULL,
    borrowed_on TIMESTAMPTZ NOT NULL,
    due_on      TIMESTAMPTZ NOT NULL,
    returned_on TIMESTAMPTZ,
    status      TEXT NOT NULL
);

\echo '=== Citus 01.2 Load 1,000,000 deterministic loans ==='
INSERT INTO library.loan
    (loan_id, member_id, copy_id, borrowed_on, due_on, returned_on, status)
SELECT g,
       1 + ((g::BIGINT * 37) % 2000),
       1 + ((g::BIGINT * 7919) % 30000),
       ts,
       ts + INTERVAL '14 days',
       ts + ((g % 30) + 1) * INTERVAL '1 day',
       'returned'
FROM generate_series(1, 1000000) AS g
CROSS JOIN LATERAL (
    SELECT TIMESTAMPTZ '2024-01-01 08:00:00+00'
           + ((g * 13) % 730) * INTERVAL '1 day'
           + (g % 8) * INTERVAL '1 hour' AS ts
) AS s;

ANALYZE library.loan;

\echo '=== Citus 01.3 Local table contents ==='
SELECT count(*) AS loans,
       count(*) FILTER (WHERE status = 'returned') AS returned,
       min(borrowed_on)::date AS first_loan,
       max(borrowed_on)::date AS last_loan
FROM library.loan;

SELECT 'Local single-node table ready' AS status;
