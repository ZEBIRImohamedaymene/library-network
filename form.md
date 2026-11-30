# Advanced Databases — Final Project · Parts 1 & 2 (Polyglot Capstone)

## Part 1 — PostgreSQL object-relational core

### 1. How many tables does your schema have? *

**14 tables** in total (`12` normalized 3NF business tables: `branch`, `publisher`, `category`, `author`, `title`, `title_author`, `edition`, `member`, `copy`, `loan`, `reservation`, `fine`, plus `2` audit inheritance tables: `event_log` and `loan_event`).

---

### 2. Which object-relational features did you use? *

- [x] **Composite type**
- [x] **Array / collection column**
- [x] **Table inheritance**
- [ ] None — with a written justification

---

### 3. Paste the CREATE TYPE / array / INHERITS definitions, and say WHY each one fits your domain *

```text
1. Composite type:
CREATE TYPE library.address_t AS (
    street TEXT, city TEXT, postal_code TEXT, country TEXT
);
Used on library.branch and library.member. Both need an address, and in our system we always read and display an address as one unit (using format_address()), never searching by street alone. Using a composite type saves us from repeating the same four columns in both tables.

2. Array column:
subjects TEXT[] NOT NULL DEFAULT '{}'
CONSTRAINT title_subject_count CHECK (cardinality(subjects) BETWEEN 1 AND 8)
(Also phones TEXT[] on branch and member.)
Each book has a small list of 1 to 8 subject tags that we only read as a set for filtering, not update individually. An array keeps the schema cleaner than adding a separate junction table just for tags.

3. Table inheritance:
CREATE TABLE library.loan_event (
    loan_id    BIGINT NOT NULL,
    old_status TEXT,
    new_status TEXT CHECK (new_status IN ('active', 'returned', 'overdue', 'lost'))
) INHERITS (library.event_log);
We used inheritance for audit logging because loan events share the general event columns (timestamp, type, branch, member) while adding loan-specific details, and nothing has a foreign key pointing to an audit row. We avoided inheritance for copies and members since PostgreSQL doesn't inherit primary keys across child tables and we need strict foreign keys from loan to copy.
```

---

### 4. List your PL/pgSQL: each function, trigger and procedure, and what it does *

```text
Functions:
- library.format_address(address_t) — formats a composite address into a single readable string.
- library.available_copies(title_id) — returns how many copies of a given title are currently available to borrow.
- library.member_fines(member_id) — returns a member's total unpaid fines (returns 0 instead of NULL).
- library.borrow_copy(member_id, copy_id, days) — locks the member and copy rows (FOR UPDATE), checks member status/loan quota and copy availability, updates the copy to 'on_loan', and inserts the loan safely under concurrency.
- library.return_copy(loan_id) — locks the loan, marks it as returned, sets the copy back to 'available', and creates a late fine if it was returned past due_on.

Triggers:
- trg_audit_loan (AFTER INSERT OR UPDATE on library.loan, calling trg_audit_loan()) — automatically logs loan creation and status changes into the inherited library.loan_event audit table.
- trg_copy_status_guard (BEFORE UPDATE on library.copy, calling trg_copy_status_guard()) — blocks setting a copy's status back to 'available' if an open loan still exists for it.
- trg_normalise_email (BEFORE INSERT OR UPDATE on library.member, calling trg_normalise_email()) — trims and lowercases member email addresses before saving.

Procedure:
- library.nightly_batch() — marks expired active loans as 'overdue', issues late fines for overdue loans that don't have one yet, refreshes the library.mv_branch_stats materialized view, and prints a summary notice.
```

---

### 5. THE transaction-safe operation: which operation? which anomaly does it prevent? how (isolation level or locking)? *

```text
The critical operation is borrowing a book copy in library.borrow_copy(member_id, copy_id, days).

It prevents a lost update / double-checkout anomaly. Under PostgreSQL's default READ COMMITTED mode, two members could try to borrow the same copy at the exact same time, both see status = 'available', and both end up with a loan for the same physical book.

To prevent this, we use explicit row-level locking (SELECT ... FOR UPDATE):
First we lock the member row with FOR UPDATE so we can safely check their status and loan quota (always locking member before copy to avoid deadlocks). Then we lock the copy row with FOR UPDATE—if a second session tries to borrow that same copy, it has to wait until the first transaction finishes. After locking, we update the copy with WHERE status = 'available' and insert the loan, so the waiting session sees the updated status ('on_loan') and fails cleanly. We also added a partial unique index on library.loan(copy_id) WHERE status IN ('active', 'overdue') as a final backstop so the database never allows two open loans on the same copy.
```

---

### 6. Paste your view and materialized view definitions *

```sql
-- View 1 (live): public catalogue of copies currently on the shelf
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

-- View 2 (live): loan overview with a derived is_overdue flag for staff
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

-- Materialized view: branch-level snapshot refreshed by nightly_batch()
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
```

---

### 7. Security: which roles, and which table(s) have row-level security? Paste the GRANT/REVOKE and the policy. *

**Roles:** `lib_admin`, `lib_librarian`, `lib_reader`  
**Tables with Row-Level Security:** `library.member`, `library.loan`

```sql
ALTER ROLE lib_admin BYPASSRLS;

GRANT USAGE ON SCHEMA library TO lib_admin, lib_librarian, lib_reader;

REVOKE ALL ON ALL TABLES IN SCHEMA library FROM PUBLIC;
REVOKE ALL ON ALL ROUTINES IN SCHEMA library FROM PUBLIC;

GRANT ALL ON ALL TABLES IN SCHEMA library TO lib_admin;
GRANT ALL ON ALL SEQUENCES IN SCHEMA library TO lib_admin;
GRANT ALL ON ALL ROUTINES IN SCHEMA library TO lib_admin;

GRANT SELECT ON ALL TABLES IN SCHEMA library TO lib_librarian;
GRANT INSERT, UPDATE, DELETE ON
    library.loan, library.copy, library.reservation, library.fine, library.loan_event
    TO lib_librarian;
GRANT USAGE, SELECT ON ALL SEQUENCES IN SCHEMA library TO lib_librarian;
GRANT EXECUTE ON ALL ROUTINES IN SCHEMA library TO lib_librarian;

GRANT SELECT ON
    library.branch, library.category, library.publisher, library.author,
    library.title, library.title_author, library.edition, library.copy,
    library.vw_available_copies
    TO lib_reader;
GRANT SELECT ON library.member, library.loan TO lib_reader;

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
```

---

### 8. Exact command(s) to load and run Part 1 on the lab *

```bash
# Clean rebuild and auto-load PostgreSQL (01_schema.sql .. 04_seed.sql)
docker compose down -v
docker compose up -d

# Run the Part 1 verification checklist (all writes roll back)
docker exec -i library-network-postgres psql -U student -d advdb < postgres/verify/01_verify.sql

# Run the two-session concurrency demo for borrow_copy()
bash postgres/verify/02_concurrency_demo.sh
```

---

### 9. Anything in Part 1 that does not work yet / known issues (optional)

None — all schema constraints, PL/pgSQL routines, triggers, concurrency control, views, materialized view, and RLS policies run and pass cleanly after `docker compose down -v && docker compose up -d`.

---

## Part 2 — MongoDB catalogue (NoSQL store)

### 10. Which SLICE of your domain lives in the NoSQL store?

```text
The read-only bibliographic catalogue lives in MongoDB (library_catalog.titles). Each document represents one book/work with its title, ISBN, publisher info, embedded authors, editions, subject tags, per-branch availability snapshot, and reader reviews—so a full catalogue page can be loaded in a single document read.

All transactional data (members, physical copies, borrowing/returning loans, reservations, fines, and audit logs) stays in PostgreSQL.
```

---

### 11. WHY this engine for this slice — what would PostgreSQL lose? *

```text
Catalogue browsing is read-heavy and always fetches one whole book page with variable nested data (authors, editions, subjects, branch availability, and reviews). MongoDB stores all of this in one document, so a page loads in a single indexed read without joins, and multikey/text indexes handle nested filtering and search naturally. Keeping this in PostgreSQL would require 6–7-way joins with row fan-out and app-side reassembly (or awkward JSONB workarounds), plus schema migrations whenever metadata fields change.
```

---

### 12. Paste your native model (document shape, graph nodes + relationships, or wide-column tables) *

```javascript
{
  _id: 16,
  sqlTitleId: 16,
  workKey: "LIB-T-00016",
  title: "Advanced Query Languages",
  subtitle: "Volume 2",
  isbn13: "9780000000016",
  summary: "A metadata reference for the shared library network.",
  authors: [
    { authorId: 16, name: "Nadia Bensalem", role: "author" }
  ],
  publication: {
    publisher: "Oxford University Press",
    country: "DZ",
    year: 2021,
    language: "fr"
  },
  subjects: [
    { scheme: "local", code: "S1", label: "research" },
    { scheme: "local", code: "S2", label: "databases" }
  ],
  editions: [
    { editionNo: 1, format: "paperback", language: "fr", pages: 345, releasedOn: ISODate("...") },
    { editionNo: 2, format: "ebook", language: "fr", pages: 362, releasedOn: ISODate("...") }
  ],
  holdings: {
    totalCopies: 3,
    totalAvailable: 3,
    lastSynced: ISODate("2026-11-29T00:00:00Z"),
    branches: [
      { branchId: 1, name: "Central Constantine", city: "Constantine", copies: 1, availableCopies: 1 },
      { branchId: 2, name: "Algiers Harbour", city: "Algiers", copies: 1, availableCopies: 1 },
      { branchId: 3, name: "Oran University", city: "Oran", copies: 1, availableCopies: 1 }
    ]
  },
  reviews: [
    { memberId: 103, rating: 4, comment: "metadata collection note", reviewedOn: ISODate("...") }
  ],
  metrics: {
    loansLastYear: 31,
    reservations: 2
  }
}
```

---

### 13. Paste 5 meaningful queries you can run (include an aggregation, a traversal, or a partition-key query)

```javascript
// 1. Aggregation: available 'databases' titles at branch 1, projecting only that branch
db.titles.aggregate([
  { $match: {
      'subjects.label': 'databases',
      'holdings.branches': { $elemMatch: { branchId: 1, availableCopies: { $gt: 0 } } }
  } },
  { $limit: 3 },
  { $project: {
      _id: 0, title: 1, isbn13: 1, 'authors.name': 1,
      branch1: { $filter: {
          input: '$holdings.branches', as: 'b',
          cond: { $eq: ['$$b.branchId', 1] }
      } }
  } }
]);

// 2. Full-text search ranked by relevance score
db.titles.find(
  { $text: { $search: 'Database' } },
  { _id: 0, title: 1, score: { $meta: 'textScore' } }
).sort({ score: { $meta: 'textScore' } }).limit(3);

// 3. Query inside embedded authors array
db.titles.find(
  { 'authors.name': 'Amina Benali' },
  { _id: 0, sqlTitleId: 1, title: 1, 'authors.$': 1 }
).limit(3);

// 4. Atomic nested array update: decrement branch-1 availability for work 16
db.titles.updateOne(
  { _id: 16, 'holdings.branches': { $elemMatch: { branchId: 1, availableCopies: { $gt: 0 } } } },
  { $inc: { 'holdings.branches.$[br].availableCopies': -1, 'holdings.totalAvailable': -1 } },
  { arrayFilters: [{ 'br.branchId': 1 }] }
);

// 5. Aggregation: total copies vs available copies rolled up per branch
db.titles.aggregate([
  { $unwind: '$holdings.branches' },
  { $group: {
      _id: { branchId: '$holdings.branches.branchId', name: '$holdings.branches.name' },
      titlesHeld: { $sum: 1 },
      copies: { $sum: '$holdings.branches.copies' },
      available: { $sum: '$holdings.branches.availableCopies' }
  } },
  { $sort: { '_id.branchId': 1 } }
]);
```

---

### 14. Exact command(s) to load and run Part 2 *

```bash
# Clean rebuild and auto-load MongoDB (mongo/initdb/01_catalog.js)
docker compose down -v
docker compose up -d

# Run all Part 2 queries and aggregations
docker exec -i library-network-mongo mongosh -u student -p student < mongo/queries/01_catalog_queries.js
```

---

## Self-assessment & logistics

### 15. Which part are you most confident about? Least confident?

```text
Most confident: The 3NF + object-relational schema, PL/pgSQL business logic, the concurrency-safe borrow_copy() flow, and the MongoDB document model and aggregation queries.

Least confident: Explaining the subtle edge cases of Row-Level Security with session variables (current_setting('app.member_id', true)) and how views run with the view owner's privileges by default—which is why we had to be careful not to grant vw_member_loans to lib_reader so it wouldn't accidentally bypass RLS.
```

---

### 16. For EACH member: which parts can you personally explain in the defense?

```text
Djeridi Ali — can explain the 3NF relational schema, object-relational features (composite types, arrays, table inheritance vs. why we didn't use it on copy/member), and MongoDB queries.
Aymen — can explain the PL/pgSQL functions, triggers, nightly_batch() procedure, transaction-safe borrow_copy() locking protocol, and MongoDB catalogue structure.
Ahmed — can explain the views, materialized view, roles/GRANT/REVOKE, Row-Level Security policies, and MongoDB aggregation pipelines.
```

---

### 17. How many minutes do you need for your live demo?

```text
10 minutes (enough to run the clean rebuild / verification script, the two-session concurrency test, the RLS demo, and the MongoDB queries).
```

---

### 18. Anything you want the teacher to look at before the session? (optional)

```text
The full written report is in report/REPORT.md, and all verification outputs captured from live runs are saved in docs/verification/. Everything rebuilds cleanly with docker compose down -v && docker compose up -d using the standard postgres:18 and mongo:8 lab images.
```


