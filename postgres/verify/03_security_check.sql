-- ============================================================================
-- Component A — Security & privilege enforcement test.
-- Verifies that roles are blocked from modifying tables they do not own/have
-- grants on, and that Row-Level Security isolates lib_reader.
--
-- Run from library-network/:
--   docker exec -i library-network-postgres psql -U student -d advdb < postgres/verify/03_security_check.sql
--
-- All writes are inside a transaction that rolls back at the end.
-- ============================================================================

\set ON_ERROR_STOP on
\pset pager off

BEGIN;

\echo '=== 1. lib_reader: blocked from modifying tables & staff views ==='
SET LOCAL ROLE lib_reader;

DO $$
BEGIN
    BEGIN
        INSERT INTO library.title
            (isbn13, title, publisher_id, category_id, published_year, subjects)
        VALUES ('9789999999999', 'Unauthorized Book', 1, 1, 2026, ARRAY['test']);
        RAISE EXCEPTION 'FAIL: lib_reader was allowed to INSERT into library.title';
    EXCEPTION WHEN insufficient_privilege THEN
        RAISE NOTICE 'PASS: lib_reader blocked from INSERT on library.title';
    END;

    BEGIN
        UPDATE library.loan SET status = 'returned' WHERE loan_id = 1;
        RAISE EXCEPTION 'FAIL: lib_reader was allowed to UPDATE library.loan';
    EXCEPTION WHEN insufficient_privilege THEN
        RAISE NOTICE 'PASS: lib_reader blocked from UPDATE on library.loan';
    END;

    BEGIN
        DELETE FROM library.copy WHERE copy_id = 1;
        RAISE EXCEPTION 'FAIL: lib_reader was allowed to DELETE from library.copy';
    EXCEPTION WHEN insufficient_privilege THEN
        RAISE NOTICE 'PASS: lib_reader blocked from DELETE on library.copy';
    END;

    BEGIN
        PERFORM count(*) FROM library.vw_member_loans;
        RAISE EXCEPTION 'FAIL: lib_reader was allowed to SELECT from library.vw_member_loans';
    EXCEPTION WHEN insufficient_privilege THEN
        RAISE NOTICE 'PASS: lib_reader blocked from SELECT on library.vw_member_loans';
    END;
END $$;

\echo '=== 2. lib_reader: RLS restricts member and loan to app.member_id ==='
SET LOCAL app.member_id = '1';
SELECT count(*) AS visible_members,
       (SELECT count(DISTINCT member_id) FROM library.loan) AS distinct_loan_members
FROM library.member;

RESET ROLE;

\echo '=== 3. lib_librarian: blocked from reference/member tables, allowed on operational tables ==='
SET LOCAL ROLE lib_librarian;

DO $$
BEGIN
    BEGIN
        INSERT INTO library.branch (name, city, address, phones)
        VALUES ('Fake Branch', 'Nowhere', ROW('s','c','p','DZ')::library.address_t, ARRAY['000']);
        RAISE EXCEPTION 'FAIL: lib_librarian was allowed to INSERT into library.branch';
    EXCEPTION WHEN insufficient_privilege THEN
        RAISE NOTICE 'PASS: lib_librarian blocked from INSERT on library.branch';
    END;

    BEGIN
        DELETE FROM library.title WHERE title_id = 1;
        RAISE EXCEPTION 'FAIL: lib_librarian was allowed to DELETE from library.title';
    EXCEPTION WHEN insufficient_privilege THEN
        RAISE NOTICE 'PASS: lib_librarian blocked from DELETE on library.title';
    END;

    BEGIN
        UPDATE library.member SET status = 'suspended' WHERE member_id = 1;
        RAISE EXCEPTION 'FAIL: lib_librarian was allowed to UPDATE library.member';
    EXCEPTION WHEN insufficient_privilege THEN
        RAISE NOTICE 'PASS: lib_librarian blocked from UPDATE on library.member';
    END;
END $$;

-- Confirm operational write IS permitted (rolled back below)
UPDATE library.copy SET shelf_code = shelf_code WHERE copy_id = 1;
SELECT 'PASS: lib_librarian allowed to UPDATE operational table library.copy' AS check_result;

RESET ROLE;
ROLLBACK;

\echo '=== Security check finished (all changes rolled back) ==='
