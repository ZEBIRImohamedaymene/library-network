-- ============================================================================
-- Library Network — Component A
-- 01_schema.sql : normalized relational core + object-relational features
-- Runs automatically on first start of library-network-postgres (empty PGDATA).
-- Engine: PostgreSQL 18 (identical to the course lab).
-- ============================================================================

\set ON_ERROR_STOP on

CREATE SCHEMA IF NOT EXISTS library;

-- ---------------------------------------------------------------------------
-- Composite type (Chapter 3): one structured value used by two entities.
-- A single address is an atomic business value here; it is always read and
-- printed as a whole, never searched by street independently of the city.
-- ---------------------------------------------------------------------------
DROP TYPE IF EXISTS library.address_t CASCADE;
CREATE TYPE library.address_t AS (
    street      TEXT,
    city        TEXT,
    postal_code TEXT,
    country     TEXT
);

-- Sequence shared by the event inheritance hierarchy (see below).
DROP SEQUENCE IF EXISTS library.event_id_seq;
CREATE SEQUENCE library.event_id_seq AS BIGINT START WITH 1;

-- ---------------------------------------------------------------------------
-- Lookup / reference entities
-- ---------------------------------------------------------------------------
DROP TABLE IF EXISTS library.fine CASCADE;
DROP TABLE IF EXISTS library.reservation CASCADE;
DROP TABLE IF EXISTS library.loan_event CASCADE;
DROP TABLE IF EXISTS library.loan CASCADE;
DROP TABLE IF EXISTS library.copy CASCADE;
DROP TABLE IF EXISTS library.edition CASCADE;
DROP TABLE IF EXISTS library.title_author CASCADE;
DROP TABLE IF EXISTS library.title CASCADE;
DROP TABLE IF EXISTS library.author CASCADE;
DROP TABLE IF EXISTS library.category CASCADE;
DROP TABLE IF EXISTS library.publisher CASCADE;
DROP TABLE IF EXISTS library.member CASCADE;
DROP TABLE IF EXISTS library.branch CASCADE;
DROP TABLE IF EXISTS library.event_log CASCADE;

CREATE TABLE library.branch (
    branch_id INT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    name      TEXT               NOT NULL UNIQUE,
    city      TEXT               NOT NULL,
    address   library.address_t  NOT NULL,
    phones    TEXT[]             NOT NULL DEFAULT '{}',
    CONSTRAINT branch_phone_count CHECK (cardinality(phones) BETWEEN 1 AND 5)
);

CREATE TABLE library.publisher (
    publisher_id INT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    name         TEXT NOT NULL UNIQUE,
    country_code TEXT NOT NULL CHECK (country_code ~ '^[A-Z]{2}$')
);

CREATE TABLE library.category (
    category_id       INT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    name              TEXT NOT NULL UNIQUE,
    parent_category_id INT REFERENCES library.category(category_id),
    CONSTRAINT category_not_itself CHECK (parent_category_id IS DISTINCT FROM category_id)
);

CREATE TABLE library.author (
    author_id  INT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    full_name  TEXT NOT NULL UNIQUE,
    birth_year INT CHECK (birth_year BETWEEN 1800 AND 2100)
);

-- ---------------------------------------------------------------------------
-- Title-level bibliographic data.  subjects is the collection column
-- (Chapter 3): it is a set of controlled-vocabulary tags read as a whole.
-- ---------------------------------------------------------------------------
CREATE TABLE library.title (
    title_id      INT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    isbn13        TEXT   NOT NULL UNIQUE CHECK (isbn13 ~ '^[0-9]{13}$'),
    title         TEXT   NOT NULL CHECK (length(trim(title)) > 0),
    subtitle      TEXT,
    publisher_id  INT    NOT NULL REFERENCES library.publisher(publisher_id),
    category_id   INT    NOT NULL REFERENCES library.category(category_id),
    published_year INT   NOT NULL CHECK (published_year BETWEEN 1450 AND 2100),
    subjects      TEXT[] NOT NULL DEFAULT '{}',
    summary       TEXT,
    CONSTRAINT title_subject_count CHECK (cardinality(subjects) BETWEEN 1 AND 8)
);

CREATE TABLE library.title_author (
    title_id         INT  NOT NULL REFERENCES library.title(title_id) ON DELETE CASCADE,
    author_id        INT  NOT NULL REFERENCES library.author(author_id),
    contribution_role TEXT NOT NULL DEFAULT 'author'
        CHECK (contribution_role IN ('author', 'editor', 'translator')),
    PRIMARY KEY (title_id, author_id)
);

CREATE TABLE library.edition (
    edition_id INT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    title_id   INT  NOT NULL REFERENCES library.title(title_id) ON DELETE CASCADE,
    edition_no INT  NOT NULL CHECK (edition_no >= 1),
    format     TEXT NOT NULL CHECK (format IN ('hardcover', 'paperback', 'ebook', 'audiobook')),
    language   TEXT NOT NULL CHECK (length(language) = 2),
    pages      INT  CHECK (pages IS NULL OR pages > 0),
    released_on DATE NOT NULL,
    CONSTRAINT edition_unique UNIQUE (title_id, edition_no, format)
);

-- ---------------------------------------------------------------------------
-- Members and physical copies
-- ---------------------------------------------------------------------------
CREATE TABLE library.member (
    member_id     INT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    full_name     TEXT              NOT NULL CHECK (length(trim(full_name)) > 2),
    email         TEXT              NOT NULL UNIQUE
                  CHECK (email ~ '^[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}$'),
    phones        TEXT[]            NOT NULL DEFAULT '{}',
    address       library.address_t,
    joined_on     DATE              NOT NULL DEFAULT CURRENT_DATE,
    status        TEXT              NOT NULL DEFAULT 'active'
                  CHECK (status IN ('active', 'suspended', 'expired')),
    max_loans     INT               NOT NULL DEFAULT 5 CHECK (max_loans BETWEEN 1 AND 20),
    home_branch_id INT              NOT NULL REFERENCES library.branch(branch_id)
);

CREATE TABLE library.copy (
    copy_id       INT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    title_id      INT  NOT NULL REFERENCES library.title(title_id),
    branch_id     INT  NOT NULL REFERENCES library.branch(branch_id),
    barcode       TEXT NOT NULL UNIQUE CHECK (barcode ~ '^BC-[0-9]{6}$'),
    acquired_on   DATE NOT NULL,
    shelf_code    TEXT NOT NULL CHECK (shelf_code ~ '^[A-Z]-[0-9]{2}$'),
    status        TEXT NOT NULL DEFAULT 'available'
                  CHECK (status IN ('available', 'on_loan', 'reserved', 'lost', 'maintenance'))
);

-- ---------------------------------------------------------------------------
-- Event table.  It is the parent of a REAL inheritance hierarchy:
-- loan_event inherits the shared audit columns and adds loan-specific ones.
-- Inheritance is used here — not for copies/members — because audit rows have
-- no cross-child unique business key and no foreign key points at them.
-- See report/REPORT.md section 3.4 for the full justification.
-- ---------------------------------------------------------------------------
CREATE TABLE library.event_log (
    event_id    BIGINT      NOT NULL DEFAULT nextval('library.event_id_seq'),
    occurred_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    event_type  TEXT        NOT NULL CHECK (event_type IN ('LOAN_CREATED', 'LOAN_RETURNED', 'LOAN_OVERDUE')),
    branch_id   INT,
    member_id   INT,
    note        TEXT
);

CREATE TABLE library.loan_event (
    loan_id    BIGINT NOT NULL,
    old_status TEXT,
    new_status TEXT CHECK (new_status IN ('active', 'returned', 'overdue', 'lost'))
) INHERITS (library.event_log);

CREATE INDEX idx_loan_event_loan ON library.loan_event(loan_id);
CREATE INDEX idx_event_log_time  ON library.event_log(occurred_at DESC);
CREATE INDEX idx_loan_event_time ON library.loan_event(occurred_at DESC);

-- ---------------------------------------------------------------------------
-- Loans and derived operational tables
-- ---------------------------------------------------------------------------
CREATE TABLE library.loan (
    loan_id     BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    member_id   INT         NOT NULL REFERENCES library.member(member_id),
    copy_id     INT         NOT NULL REFERENCES library.copy(copy_id),
    borrowed_on TIMESTAMPTZ NOT NULL DEFAULT now(),
    due_on      TIMESTAMPTZ NOT NULL,
    returned_on TIMESTAMPTZ,
    status      TEXT        NOT NULL DEFAULT 'active'
                CHECK (status IN ('active', 'returned', 'overdue', 'lost')),
    CONSTRAINT loan_due_after_borrow  CHECK (due_on > borrowed_on),
    CONSTRAINT loan_return_after_borrow CHECK (returned_on IS NULL OR returned_on >= borrowed_on),
    CONSTRAINT loan_status_matches_return CHECK ((status = 'returned') = (returned_on IS NOT NULL))
);

-- Database-level backstop for the borrow operation: a copy can have at most
-- one non-returned loan.  The PL/pgSQL function locks the copy explicitly;
-- this partial unique index makes the invariant hold even for a future client
-- that bypasses the function.
CREATE UNIQUE INDEX uq_loan_one_open_per_copy
    ON library.loan(copy_id) WHERE status IN ('active', 'overdue');
CREATE INDEX idx_loan_member_status ON library.loan(member_id, status);
CREATE INDEX idx_loan_due ON library.loan(due_on) WHERE status IN ('active', 'overdue');

CREATE TABLE library.reservation (
    reservation_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    member_id      INT NOT NULL REFERENCES library.member(member_id),
    title_id       INT NOT NULL REFERENCES library.title(title_id),
    branch_id      INT NOT NULL REFERENCES library.branch(branch_id),
    placed_on      TIMESTAMPTZ NOT NULL DEFAULT now(),
    expires_on     TIMESTAMPTZ NOT NULL,
    status         TEXT NOT NULL DEFAULT 'pending'
                   CHECK (status IN ('pending', 'fulfilled', 'cancelled', 'expired')),
    CONSTRAINT reservation_expiry CHECK (expires_on > placed_on),
    CONSTRAINT reservation_unique_pending UNIQUE (member_id, title_id, status)
);

CREATE TABLE library.fine (
    fine_id  BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    loan_id  BIGINT NOT NULL UNIQUE REFERENCES library.loan(loan_id),
    amount   NUMERIC(6,2) NOT NULL CHECK (amount > 0),
    issued_on TIMESTAMPTZ NOT NULL DEFAULT now(),
    paid_on  TIMESTAMPTZ,
    CONSTRAINT fine_paid_after_issue CHECK (paid_on IS NULL OR paid_on >= issued_on)
);

SELECT 'Component A schema loaded: 12 tables + 1 composite type + inheritance' AS status;
