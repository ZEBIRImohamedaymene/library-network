-- ============================================================================
-- Component A — executable verification of every requirement.
-- Run: docker exec -i library-network-postgres psql -U student -d advdb \
--        < postgres/verify/01_verify.sql
-- All statement effects are rolled back at the end: the script is repeatable.
-- ============================================================================

\set ON_ERROR_STOP on
\pset pager off

\echo '=== A1. Normalized tables / constraints ==='
SELECT table_name FROM information_schema.tables
WHERE table_schema = 'library' AND table_type = 'BASE TABLE'
ORDER BY table_name;

SELECT tc.table_name, tc.constraint_type, count(*) AS n
FROM information_schema.table_constraints tc
WHERE tc.table_schema = 'library'
GROUP BY 1, 2 ORDER BY 1, 2;

\echo '=== A2. Composite type and array column ==='
SELECT a.attname, format_type(a.atttypid, a.atttypmod) AS type
FROM pg_attribute a
WHERE a.attrelid = 'library.branch'::regclass AND a.attnum > 0
  AND a.attname IN ('address', 'phones');
SELECT t.typname, a.attname, format_type(a.atttypid, a.atttypmod) AS type
FROM pg_type t JOIN pg_attribute a ON a.attrelid = t.typrelid
WHERE t.typname = 'address_t' AND a.attnum > 0 ORDER BY a.attnum;

\echo '=== A3. Inheritance: rows physically stored in the child ==='
SELECT tableoid::regclass AS physical_table, count(*) AS events
FROM library.event_log GROUP BY 1 ORDER BY 1;

\echo '=== A4. Functions over values ==='
SELECT library.format_address(
         ROW('12 Rue Didouche','Constantine','25000','DZ')::library.address_t) AS formatted;
SELECT library.available_copies(2) AS copies_of_title_2;
SELECT library.member_fines(1) AS unpaid_fines_member_1;

\echo '=== A5. CHECK / UNIQUE are really enforced ==='
DO $$
BEGIN
    BEGIN
        INSERT INTO library.copy(copy_id, title_id, branch_id, barcode, acquired_on, shelf_code)
        OVERRIDING SYSTEM VALUE VALUES (999999, 1, 1, 'BAD-BARCODE', CURRENT_DATE, 'A-01');
        RAISE EXCEPTION 'CHECK on barcode was NOT enforced';
    EXCEPTION WHEN check_violation THEN
        RAISE NOTICE 'CHECK enforced: invalid barcode rejected';
    END;
    BEGIN
        INSERT INTO library.branch(branch_id, name, city, address, phones)
        OVERRIDING SYSTEM VALUE
        VALUES (999999, 'Central Constantine', 'X', ROW('s','c','p','DZ')::library.address_t, ARRAY['031']);
        RAISE EXCEPTION 'UNIQUE on branch.name was NOT enforced';
    EXCEPTION WHEN unique_violation THEN
        RAISE NOTICE 'UNIQUE enforced: duplicate branch name rejected';
    END;
END $$;

BEGIN;  -- all remaining writes are rolled back

\echo '=== A6. Transaction-safe borrow + trigger audit + companion function ==='
SELECT copy_id, status FROM library.copy WHERE copy_id = 6;
SELECT library.borrow_copy(2, 6, 14) AS new_loan_id;
SELECT status FROM library.copy WHERE copy_id = 6;
SELECT count(*) AS audit_rows_from_trigger
FROM library.loan_event WHERE loan_id = (SELECT max(loan_id) FROM library.loan);
SELECT library.return_copy((SELECT max(loan_id) FROM library.loan)) AS fine_amount;
SELECT status FROM library.copy WHERE copy_id = 6;

\echo '=== A7. Guard trigger refuses to free a copy with an open loan ==='
DO $$
BEGIN
    BEGIN
        UPDATE library.copy SET status = 'available' WHERE copy_id = 1;
        RAISE EXCEPTION 'copy guard trigger did not fire';
    EXCEPTION WHEN check_violation THEN
        RAISE NOTICE 'Guard trigger enforced: copy 1 still has an open loan';
    END;
END $$;

\echo '=== A8. Procedure ==='
CALL library.nightly_batch();

\echo '=== A9. View and materialized view ==='
SELECT count(*) AS available_from_view FROM library.vw_available_copies;
SELECT * FROM library.mv_branch_stats ORDER BY branch_id;

\echo '=== A10. Roles, grants, row-level security ==='
SELECT rolname, rolcanlogin, rolbypassrls FROM pg_roles
WHERE rolname LIKE 'lib_%' ORDER BY rolname;
SELECT tablename AS table_name, rowsecurity FROM pg_tables
WHERE schemaname = 'library' AND rowsecurity ORDER BY tablename;
SELECT policyname, tablename, roles FROM pg_policies
WHERE schemaname = 'library' ORDER BY tablename, policyname;

SET app.member_id = '1';
SET ROLE lib_reader;
SELECT current_user AS active_role,
       (SELECT count(*) FROM library.member) AS visible_members,
       (SELECT count(*) FROM library.loan)   AS visible_loans;
RESET ROLE;
RESET app.member_id;

ROLLBACK;

\echo '=== Verification script finished (all writes rolled back) ==='
