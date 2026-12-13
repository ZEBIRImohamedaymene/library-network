-- ============================================================================
-- Library Network — Component A
-- 02_logic.sql : PL/pgSQL functions, trigger functions, triggers, procedure
-- ============================================================================

\set ON_ERROR_STOP on

-- ---------------------------------------------------------------------------
-- "Method" over the composite type (Chapter 3): PostgreSQL has no MEMBER
-- FUNCTION syntax, so an ordinary function taking the composite value plays
-- the same role without binding implementation to the table.
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION library.format_address(p library.address_t)
RETURNS TEXT LANGUAGE sql IMMUTABLE STRICT
SET search_path = pg_catalog
AS $$
    SELECT concat_ws(', ', p.street, p.city,
                     coalesce(p.postal_code || ' ', '') || p.country);
$$;

-- ---------------------------------------------------------------------------
-- Function 1: derived business value — how many copies can be borrowed now( disponible ).
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION library.available_copies(p_title_id INT)
RETURNS INT LANGUAGE plpgsql STABLE
SET search_path = library, pg_catalog
AS $$
DECLARE
    v_count INT;
BEGIN
    IF p_title_id IS NULL THEN
        RAISE EXCEPTION 'title_id must not be NULL' USING ERRCODE = '22004';
    END IF;

    SELECT count(*)::INT INTO v_count
    FROM library.copy c
    WHERE c.title_id = p_title_id
      AND c.status = 'available';

    RETURN v_count;
END;
$$;

-- ---------------------------------------------------------------------------
-- Function 2: derived value used by the librarian dashboard / fine collection( total t3 ghramat t3 li salf l ktab ) .
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION library.member_fines(p_member_id INT)
RETURNS NUMERIC LANGUAGE plpgsql STABLE
SET search_path = library, pg_catalog
AS $$
DECLARE
    v_total NUMERIC;
BEGIN
    SELECT coalesce(sum(f.amount), 0) INTO v_total
    FROM library.fine f
    JOIN library.loan l ON l.loan_id = f.loan_id
    WHERE l.member_id = p_member_id
      AND f.paid_on IS NULL;

    RETURN coalesce(v_total, 0);
END;
$$;

-- ---------------------------------------------------------------------------
-- CRITICAL OPERATION — transaction-safe borrowing.
--
-- Anomaly prevented: a lost update / double checkout of one copy.  Without
-- locking, two READ COMMITTED transactions can both read copy.status =
-- 'available', both insert a loan, and the copy is handed to two members.
--
-- Protocol (always in this order, so no deadlock cycle can form):
--   1. SELECT ... FOR UPDATE on the member row (status + loan quota stable);
--   2. SELECT ... FOR UPDATE on the copy row (serialises competing borrows);
--   3. conditional UPDATE ... WHERE status = 'available' (recheck after lock);
--   4. insert the loan and let the partial unique index be the final backstop.
-- The caller owns the transaction: BEGIN; SELECT library.borrow_copy(...);
-- COMMIT;  Rolling back releases every row lock and undoes all four steps.
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION library.borrow_copy(
    p_member_id INT,
    p_copy_id   INT,
    p_loan_days INT DEFAULT 14
)
RETURNS BIGINT LANGUAGE plpgsql
SET search_path = library, pg_catalog
AS $$
DECLARE
    v_member  library.member%ROWTYPE;
    v_copy    library.copy%ROWTYPE;
    v_active  INT;
    v_loan_id BIGINT;
BEGIN
    --ida kan member_id wla copy_id null, nkatbou exception
    IF p_member_id IS NULL OR p_copy_id IS NULL THEN
        RAISE EXCEPTION 'member_id and copy_id are required'
            USING ERRCODE = '22004';
    END IF;
    -- ida kant i3ara t3 l loan_days kharjat 3la 60 wla 1, nkatbou exception
    IF p_loan_days IS NULL OR p_loan_days NOT BETWEEN 1 AND 60 THEN
        RAISE EXCEPTION 'loan duration must be between 1 and 60 days'
            USING ERRCODE = '22023';
    END IF;

    -- Lock 1: member (first, for a global, consistent lock order).
    SELECT * INTO v_member
    FROM library.member
    WHERE member_id = p_member_id
    FOR UPDATE;
    -- nata1kdou bli member kayn, wla nkatbou exception
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Member % does not exist', p_member_id
            USING ERRCODE = '23503';
    END IF;
    -- hna nconfarmiw bli status dyal member huwa active, wla nkatbou exception ( ida kan suspended wla banned)
    IF v_member.status <> 'active' THEN
        RAISE EXCEPTION 'Member % is % and cannot borrow', p_member_id, v_member.status
            USING ERRCODE = '23514';
    END IF;
    -- hna n7ssbou ch7al dyal loans kayn 3nd member f l status dyalhom huwa active wla overdue  
    SELECT count(*)::INT INTO v_active
    FROM library.loan
    WHERE member_id = p_member_id
      AND status IN ('active', 'overdue');
    -- hna nconfarmiw bli member ma wslch l limit dyal loans, wla nkatbou exception
    IF v_active >= v_member.max_loans THEN
        RAISE EXCEPTION 'Member % has reached the loan limit (%)', p_member_id, v_member.max_loans
            USING ERRCODE = '23514';
    END IF;

    -- Lock 2: the copy.  A competing borrow blocks here until we commit.
    SELECT * INTO v_copy
    FROM library.copy
    WHERE copy_id = p_copy_id
    FOR UPDATE;
    -- hna nconfarmiw bli copy kayn, wla nkatbou exception
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Copy % does not exist', p_copy_id
            USING ERRCODE = '23503';
    END IF;
    -- hna nconfarmiw bli status dyal copy huwa available, wla nkatbou exception ( ida kan on_loan wla lost)
    IF v_copy.status <> 'available' THEN
        RAISE EXCEPTION 'Copy % is not available (status %)', p_copy_id, v_copy.status
            USING ERRCODE = '23514';
    END IF;

    -- Re-check in the UPDATE itself: under READ COMMITTED the statement sees
    -- the row version current at execution time, so a stale snapshot cannot
    -- overwrite a concurrent state change.

    -- nbadlou status dyal copy mn available l on_loan 
    UPDATE library.copy
    SET status = 'on_loan'
    WHERE copy_id = p_copy_id
      AND status = 'available'; -- re-check: if another transaction changed it, this update does nothing
    -- ida matbadletch status dyal copy, nkatbou exception ( re check failed, copy changed concurrently)
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Copy % changed concurrently; borrow aborted', p_copy_id
            USING ERRCODE = '40001';
    END IF;
    -- nsajlou l loan f table dyal loan, w nreturniw l loan_id
    INSERT INTO library.loan(member_id, copy_id, borrowed_on, due_on)
    VALUES (p_member_id, p_copy_id, now(), now() + make_interval(days => p_loan_days))
    RETURNING loan_id INTO v_loan_id;

    RETURN v_loan_id;
END;
$$;

-- ---------------------------------------------------------------------------
-- Companion business operation: returning locks the loan row, stamps the
-- return, frees the copy, and creates a late fine when applicable.
-- ---------------------------------------------------------------------------
-- masoula 3la irja3 l copy 
CREATE OR REPLACE FUNCTION library.return_copy(p_loan_id BIGINT)
RETURNS NUMERIC LANGUAGE plpgsql
SET search_path = library, pg_catalog
AS $$
DECLARE
    v_loan     library.loan%ROWTYPE;
    v_fine     NUMERIC := 0;
    v_late_days INT;
BEGIN
    SELECT * INTO v_loan
    FROM library.loan
    WHERE loan_id = p_loan_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Loan % does not exist', p_loan_id USING ERRCODE = '23503';
    END IF;
    IF v_loan.status NOT IN ('active', 'overdue') THEN
        RAISE EXCEPTION 'Loan % is already %', p_loan_id, v_loan.status
            USING ERRCODE = '23514';
    END IF;

    UPDATE library.loan
    SET status = 'returned', returned_on = now()
    WHERE loan_id = p_loan_id;

    UPDATE library.copy
    SET status = 'available'
    WHERE copy_id = v_loan.copy_id
      AND status = 'on_loan';

    v_late_days := greatest(0, floor(extract(epoch FROM (now() - v_loan.due_on)) / 86400)::INT);

    IF v_late_days > 0 THEN
        v_fine := least(9999.99, (v_late_days * 200.00)::NUMERIC);
        INSERT INTO library.fine(loan_id, amount, issued_on)
        VALUES (p_loan_id, v_fine, now());
    END IF;

    RETURN v_fine;
END;
$$;

-- ---------------------------------------------------------------------------
-- Trigger function 1: audit every loan status change through the inheritance
-- parent.  Rows physically land in library.loan_event but are visible when
-- querying library.event_log.
-- ---------------------------------------------------------------------------
-- Audit every loan status change (ychouf opertion t3 i3ara w ysaje tarikh automatique).
CREATE OR REPLACE FUNCTION library.trg_audit_loan()
RETURNS trigger LANGUAGE plpgsql
SET search_path = library, pg_catalog
AS $$
DECLARE
    v_branch  INT;
    v_old     TEXT;
    v_kind    TEXT;
BEGIN
    SELECT c.branch_id INTO v_branch FROM library.copy c WHERE c.copy_id = NEW.copy_id;

    IF TG_OP = 'INSERT' THEN
        v_old  := NULL;
        v_kind := 'LOAN_CREATED';
    ELSIF NEW.status = 'returned' THEN
        v_old  := OLD.status;
        v_kind := 'LOAN_RETURNED';
    ELSE
        v_old  := OLD.status;
        v_kind := 'LOAN_OVERDUE';
    END IF;

    INSERT INTO library.loan_event(
        event_type, branch_id, member_id, note, loan_id, old_status, new_status)
    VALUES (
        v_kind, v_branch, NEW.member_id,
        format('loan %s -> %s', NEW.loan_id, NEW.status),
        NEW.loan_id, v_old, NEW.status);

    RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_audit_loan ON library.loan;
CREATE TRIGGER trg_audit_loan
    AFTER INSERT OR UPDATE OF status, returned_on ON library.loan
    FOR EACH ROW EXECUTE FUNCTION library.trg_audit_loan();

-- ---------------------------------------------------------------------------
-- Trigger function 2: invariant guard.  No client may mark a copy available
-- while an open loan still points at it (protects the same invariant as the
-- borrow function from outside that function).
-- ---------------------------------------------------------------------------
-- tamna3na nraj3ou status dyal copy l available ila kayn chi loan mazel active wla overdue
CREATE OR REPLACE FUNCTION library.trg_copy_status_guard()
RETURNS trigger LANGUAGE plpgsql
SET search_path = library, pg_catalog
AS $$
BEGIN
    IF NEW.status = 'available'
       AND EXISTS (SELECT 1 FROM library.loan l
                   WHERE l.copy_id = OLD.copy_id
                     AND l.status IN ('active', 'overdue')) THEN
        RAISE EXCEPTION 'Cannot free copy %: an open loan still exists', OLD.copy_id
            USING ERRCODE = '23514';
    END IF;
    RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_copy_status_guard ON library.copy;
CREATE TRIGGER trg_copy_status_guard
    BEFORE UPDATE OF status ON library.copy
    FOR EACH ROW EXECUTE FUNCTION library.trg_copy_status_guard();

-- ---------------------------------------------------------------------------
-- Trigger function 3: normalise emails at the boundary.
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION library.trg_normalise_email()
RETURNS trigger LANGUAGE plpgsql
SET search_path = pg_catalog
AS $$
BEGIN
    NEW.email := lower(trim(NEW.email));
    RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_normalise_email ON library.member;
CREATE TRIGGER trg_normalise_email
    BEFORE INSERT OR UPDATE OF email ON library.member
    FOR EACH ROW EXECUTE FUNCTION library.trg_normalise_email();

-- ---------------------------------------------------------------------------
-- PROCEDURE: nightly batch job.  Unlike a function it can contain transaction
-- control; we deliberately leave that to the caller so CALL works inside an
-- explicit BEGIN/COMMIT as well.  It performs three real tasks: flip expired
-- loans, issue late fines once, and refresh the reporting materialised view.
-- ---------------------------------------------------------------------------
-- masoula 3la l batch t3 l library, kayn 3 operations: 1. nbadlou status dyal loans li expired l overdue, 2. ncreatew fines li ma tcreatewch, 3. nrefreshiw l reporting materialized view.
CREATE OR REPLACE PROCEDURE library.nightly_batch()
LANGUAGE plpgsql
SET search_path = library, pg_catalog
AS $$
DECLARE
    v_overdue INT;
    v_fines   INT;
BEGIN
    UPDATE library.loan
    SET status = 'overdue'
    WHERE status = 'active'
      AND due_on < now();
    GET DIAGNOSTICS v_overdue = ROW_COUNT;
    
    INSERT INTO library.fine(loan_id, amount, issued_on)
    SELECT l.loan_id,
           least(9999.99,
                 (greatest(1, floor(extract(epoch FROM (now() - l.due_on)) / 86400)::INT) * 200.00)::NUMERIC),
           now()
    FROM library.loan l
    LEFT JOIN library.fine f ON f.loan_id = l.loan_id
    WHERE l.status IN ('overdue', 'returned')
      AND l.returned_on > l.due_on
      AND f.fine_id IS NULL;
    GET DIAGNOSTICS v_fines = ROW_COUNT;

    REFRESH MATERIALIZED VIEW library.mv_branch_stats;

    RAISE NOTICE 'nightly_batch: % loans marked overdue, % fines issued, stats refreshed',
                 v_overdue, v_fines;
END;
$$;

SELECT 'Component A logic loaded: 5 functions, 3 triggers, 1 procedure' AS status;
