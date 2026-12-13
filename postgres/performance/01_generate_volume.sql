-- ============================================================================
-- Library Network — Component C (performance & tuning)
-- 01_generate_volume.sql : scale the main event table (library.loan) to
-- 1,000,000 rows so that an un-indexed query is visibly expensive.
--
-- Safe to re-run: it only adds the rows needed to reach TARGET_LOANS, and it
-- never touches rows produced by 04_seed.sql (loan_id 1 .. 56,000).
--
-- Everything is generated deterministically, so a re-run on a clean rebuild
-- produces the same distribution.  Rows are inserted through the normal table
-- (the audit trigger fires), therefore every generated loan also has its
-- LOAN_CREATED audit row, exactly like a real circulation history.
--
-- Run from the project root:
--   docker exec -i library-network-postgres psql -U student -d advdb \
--     < postgres/performance/01_generate_volume.sql
-- ============================================================================

\set ON_ERROR_STOP on
\pset pager off
\timing on

\echo '=== C0. Volume before scale-up ==='
SELECT (SELECT count(*) FROM library.loan)       AS loans,
       (SELECT count(*) FROM library.copy)       AS copies,
       (SELECT count(*) FROM library.member)     AS members,
       (SELECT count(*) FROM library.title)      AS titles,
       (SELECT count(*) FROM library.loan_event) AS loan_events;

BEGIN;

-- One million total loans: 56,000 seeded + generated historical returns.
-- Returned loans are used because a copy may only have one *open* loan
-- (uq_loan_one_open_per_copy); history may repeat the same copy freely.
WITH target AS (
    SELECT 1000000::BIGINT AS target_loans
),
base AS (
    SELECT coalesce(max(loan_id), 0)::BIGINT AS max_loan_id
    FROM library.loan
),
todo AS (
    SELECT b.max_loan_id AS first_id,
           greatest(0, t.target_loans - b.max_loan_id) AS n
    FROM target t CROSS JOIN base b
),
gen AS (
    SELECT todo.first_id + i AS loan_id,
           i,
           TIMESTAMPTZ '2024-01-01 08:00:00+00'
               + ((i * 13) % 730) * INTERVAL '1 day'
               + (i % 8) * INTERVAL '1 hour' AS borrowed_on
    FROM todo
    CROSS JOIN generate_series(1, (SELECT n FROM todo)) AS i
)
INSERT INTO library.loan
    (loan_id, member_id, copy_id, borrowed_on, due_on, returned_on, status)
OVERRIDING SYSTEM VALUE
SELECT g.loan_id,
       1 + ((g.i * 37) % 2000)                     AS member_id,
       1 + ((g.i * 7919) % 30000)                  AS copy_id,
       g.borrowed_on,
       g.borrowed_on + INTERVAL '14 days'          AS due_on,
       g.borrowed_on + ((g.i % 30) + 1) * INTERVAL '1 day' AS returned_on,
       'returned'
FROM gen g;

COMMIT;

-- The generator used OVERRIDING SYSTEM VALUE, so move the identity sequence
-- past the generated ids; otherwise the next normal INSERT would collide
-- with the generated range.
SELECT setval(pg_get_serial_sequence('library.loan', 'loan_id'),
              (SELECT max(loan_id) FROM library.loan));

-- Fresh statistics are mandatory before measuring plans.
VACUUM (ANALYZE) library.loan;
VACUUM (ANALYZE) library.loan_event;
ANALYZE library.copy;
ANALYZE library.title;
ANALYZE library.member;
ANALYZE library.branch;

\echo '=== C0. Volume after scale-up ==='
SELECT (SELECT count(*) FROM library.loan)       AS loans,
       (SELECT count(*) FROM library.copy)       AS copies,
       (SELECT count(*) FROM library.member)     AS members,
       (SELECT count(*) FROM library.title)      AS titles,
       (SELECT count(*) FROM library.loan_event) AS loan_events;

SELECT min(borrowed_on)::date AS first_loan,
       max(borrowed_on)::date AS last_loan,
       count(*) FILTER (WHERE status = 'returned') AS returned_loans,
       count(*) FILTER (WHERE status IN ('active', 'overdue')) AS open_loans
FROM library.loan;

\echo '=== C0. Physical size of the main tables ==='
SELECT relname AS object,
       pg_size_pretty(pg_total_relation_size(c.oid)) AS total_size
FROM pg_class c
JOIN pg_namespace n ON n.oid = c.relnamespace
WHERE n.nspname = 'library'
  AND c.relname IN ('loan', 'loan_event', 'copy', 'title', 'member')
ORDER BY pg_total_relation_size(c.oid) DESC;

SELECT 'Component C volume ready' AS status;
