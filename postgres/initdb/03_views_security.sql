-- ============================================================================
-- Library Network — Component A
-- 03_views_security.sql : views, materialised view, roles, privileges, RLS
-- ============================================================================

\set ON_ERROR_STOP on

-- ---------------------------------------------------------------------------
-- View (live): the public catalogue of what is physically on the shelf.
-- ---------------------------------------------------------------------------
CREATE OR REPLACE VIEW library.vw_available_copies AS
SELECT c.copy_id,
       t.title_id,
       t.title,
       t.isbn13,
       t.subjects,
       b.branch_id,
       b.name AS branch_name,
       b.city,
       c.barcode,
       c.shelf_code,
       c.acquired_on
FROM library.copy c
JOIN library.title  t ON t.title_id = c.title_id
JOIN library.branch b ON b.branch_id = c.branch_id
WHERE c.status = 'available';

-- ---------------------------------------------------------------------------
-- View (live): one row per loan with a derived overdue flag.  Used by staff.
-- ---------------------------------------------------------------------------
CREATE OR REPLACE VIEW library.vw_member_loans AS
SELECT l.loan_id,
       l.member_id,
       m.full_name AS member_name,
       l.copy_id,
       c.barcode,
       t.title_id,
       t.title,
       b.name AS branch_name,
       l.borrowed_on,
       l.due_on,
       l.returned_on,
       l.status,
       (l.returned_on IS NULL AND l.due_on < now()) AS is_overdue
FROM library.loan l
JOIN library.member m ON m.member_id = l.member_id
JOIN library.copy   c ON c.copy_id  = l.copy_id
JOIN library.title  t ON t.title_id = c.title_id
JOIN library.branch b ON b.branch_id = c.branch_id;

-- ---------------------------------------------------------------------------
-- Materialised view: branch-level snapshot, refreshed by nightly_batch().
-- ---------------------------------------------------------------------------
DROP MATERIALIZED VIEW IF EXISTS library.mv_branch_stats;
CREATE MATERIALIZED VIEW library.mv_branch_stats AS
SELECT b.branch_id,
       b.name AS branch_name,
       b.city,
       (SELECT count(*) FROM library.copy c WHERE c.branch_id = b.branch_id) AS copy_count,
       (SELECT count(*) FROM library.copy c
         WHERE c.branch_id = b.branch_id AND c.status = 'available') AS available_count,
       (SELECT count(*) FROM library.member m
         WHERE m.home_branch_id = b.branch_id) AS member_count,
       (SELECT count(*) FROM library.loan l
         JOIN library.copy c ON c.copy_id = l.copy_id
         WHERE c.branch_id = b.branch_id AND l.status IN ('active', 'overdue')) AS open_loans
FROM library.branch b
WITH DATA;

CREATE UNIQUE INDEX uq_mv_branch_stats ON library.mv_branch_stats(branch_id);

-- ---------------------------------------------------------------------------
-- Three roles.  lib_admin owns the operational batch job, lib_librarian runs
-- the day-to-day desk work, lib_reader is the end user behind RLS.
-- ---------------------------------------------------------------------------
DO $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'lib_admin') THEN
        CREATE ROLE lib_admin;
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'lib_librarian') THEN
        CREATE ROLE lib_librarian;
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'lib_reader') THEN
        CREATE ROLE lib_reader NOLOGIN;
    END IF;
END
$$;

-- The administrator may inspect every row regardless of RLS predicates.
ALTER ROLE lib_admin BYPASSRLS;

GRANT USAGE ON SCHEMA library TO lib_admin, lib_librarian, lib_reader;

-- Explicit revoke first: nothing is inherited from PUBLIC by accident.
REVOKE ALL ON ALL TABLES IN SCHEMA library FROM PUBLIC;
REVOKE ALL ON ALL ROUTINES IN SCHEMA library FROM PUBLIC;

GRANT ALL ON ALL TABLES IN SCHEMA library TO lib_admin;
GRANT ALL ON ALL SEQUENCES IN SCHEMA library TO lib_admin;
GRANT ALL ON ALL ROUTINES IN SCHEMA library TO lib_admin;

-- Librarian: read everything, change only operational tables.
GRANT SELECT ON ALL TABLES IN SCHEMA library TO lib_librarian;
GRANT INSERT, UPDATE, DELETE ON
    library.loan, library.copy, library.reservation, library.fine, library.loan_event
    TO lib_librarian;
GRANT USAGE, SELECT ON ALL SEQUENCES IN SCHEMA library TO lib_librarian;
GRANT EXECUTE ON ALL ROUTINES IN SCHEMA library TO lib_librarian;

-- Reader: catalogue browsing plus only their own member row and loans (RLS).
GRANT SELECT ON
    library.branch, library.category, library.publisher, library.author,
    library.title, library.title_author, library.edition, library.copy,
    library.vw_available_copies
    TO lib_reader;
GRANT SELECT ON library.member, library.loan TO lib_reader;

-- ---------------------------------------------------------------------------
-- Row-Level Security.  A reader sets the session value once:
--   SET app.member_id = '42';  SET ROLE lib_reader;
-- and then sees only member 42 and that member's loans.  Staff see everything
-- through their own permissive policies; admin bypasses RLS entirely.
-- ---------------------------------------------------------------------------
ALTER TABLE library.member ENABLE ROW LEVEL SECURITY;
ALTER TABLE library.loan   ENABLE ROW LEVEL SECURITY;

CREATE POLICY member_reader_self ON library.member
    FOR SELECT TO lib_reader
    USING (member_id = nullif(current_setting('app.member_id', true), '')::INT);

CREATE POLICY loan_reader_self ON library.loan
    FOR SELECT TO lib_reader
    USING (member_id = nullif(current_setting('app.member_id', true), '')::INT);

CREATE POLICY member_librarian_all ON library.member
    FOR ALL TO lib_librarian USING (true) WITH CHECK (true);

CREATE POLICY loan_librarian_all ON library.loan
    FOR ALL TO lib_librarian USING (true) WITH CHECK (true);

SELECT 'Component A views + security loaded: 2 views, 1 matview, 3 roles, RLS on 2 tables' AS status;
