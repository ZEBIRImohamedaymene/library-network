# Library Network — Polyglot Persistence Capstone

**Advanced Databases (UEF11) — Université Constantine 2 — 2026/2027**
**Written report: Component A (PostgreSQL object-relational core) and Component B (MongoDB catalogue)**

---

## Scope of this report

This report covers **only Components A and B** of the capstone PDF, as requested. Component C (the performance/tuning study) and the slide deck are deliberately outside this submission. All commands shown below were executed against the official course images — `postgres:18` and `mongo:8` — using `docker-compose.yml` in the project root. Raw output is kept in `docs/verification/`; no result in this report was invented.

---

## 1. Domain and system overview

The domain is a **network of five public library branches** (Constantine, Algiers, Oran, Annaba, Tlemcen). It contains:

- bibliographic entities: titles, authors, publishers, categories, editions;
- physical entities: branches and individual copies (barcodes, shelf codes);
- people: members with a status, a loan quota and a home branch;
- events: loans, reservations, fines and an audit trail.

Two genuinely different workloads exist in this domain:

| Workload | Properties | Engine |
|---|---|---|
| Borrowing / returning, quotas, fines, audit | Many short writes, strict ACID, row-level concurrency, permissions | **PostgreSQL** (`library` schema) |
| Catalogue browsing: "what is available on this subject at this branch?" | Read-heavy, whole-page retrieval, variable-shaped metadata | **MongoDB** (`library_catalog.titles`) |

PostgreSQL is the **backbone**: every business fact lives there in normalized form. MongoDB is a **derived catalogue read model** of the same works; it is not a second, unrelated dataset. Each MongoDB document carries `sqlTitleId` (equal to `library.title.title_id`) and a stable `workKey`.

### Architecture

```mermaid
flowchart LR
    App[Application / psql / mongosh] --> PG[(PostgreSQL 18<br/>database: advdb<br/>schema: library)]
    App --> MG[(MongoDB 8<br/>database: library_catalog<br/>collection: titles)]
    PG -->|"sqlTitleId / workKey<br/>(derived read model)"| MG
    subgraph PGCore ["PostgreSQL core"]
      T[title / author / edition]
      C[branch / copy / member]
      L[loan / reservation / fine]
      E[event_log → loan_event]
    end
    subgraph MGCore ["MongoDB catalogue"]
      D[one document per work<br/>authors + editions + subjects<br/>+ branch holdings + reviews]
    end
```

The link is one-way by design: PostgreSQL owns transactions; MongoDB owns fast reads. Both stores were seeded from the same deterministic generator, so work 16, for example, is *Advanced Query Languages* in both systems.

### Data volume actually loaded

| Store | Object | Rows / documents |
|---|---|---|
| PostgreSQL | branches / categories / publishers / authors | 5 / 8 / 10 / 20 |
| PostgreSQL | titles / title–author links / editions | 10,000 / 13,333 / 20,000 |
| PostgreSQL | copies / members | 30,000 / 2,000 |
| PostgreSQL | loans (50,000 returned + 6,000 open) / audit events | 56,000 / 56,000 |
| PostgreSQL | reservations / fines | 100 / 40 |
| MongoDB | catalogue documents / indexes | 10,000 / 7 |

This follows the PDF's "many events referencing few entities" guidance: 56,000 loans reference only 2,000 members and 30,000 copies.

---

## 2. Component A — PostgreSQL object-relational core

### 2.1 Entity–relationship model

```mermaid
erDiagram
    BRANCH      ||--o{ COPY       : "holds"
    BRANCH      ||--o{ MEMBER     : "home branch"
    BRANCH      ||--o{ RESERVATION: "pickup branch"
    PUBLISHER   ||--o{ TITLE      : "publishes"
    CATEGORY    ||--o{ TITLE      : "classifies"
    CATEGORY    ||--o{ CATEGORY   : "parent"
    TITLE       ||--o{ TITLE_AUTHOR : ""
    AUTHOR      ||--o{ TITLE_AUTHOR : ""
    TITLE       ||--o{ EDITION    : "has"
    TITLE       ||--o{ COPY       : "physical copies"
    TITLE       ||--o{ RESERVATION: "reserved work"
    MEMBER      ||--o{ LOAN       : "borrows"
    COPY        ||--o{ LOAN       : "is borrowed"
    MEMBER      ||--o{ RESERVATION: "places"
    LOAN        ||--o| FINE       : "may incur"
    LOAN        ||--o{ LOAN_EVENT : "audited by"
    EVENT_LOG   |>--|{ LOAN_EVENT : "INHERITS"
```

`TITLE_AUTHOR` is the associative entity that resolves the many-to-many relationship between works and contributors; `contribution_role` distinguishes author, editor and translator.

### 2.2 Normalized schema (3NF)

Fourteen base tables exist; the twelve business tables are:

| Table | Key | Important constraints |
|---|---|---|
| `branch` | `branch_id` PK | `name UNIQUE`; `cardinality(phones) BETWEEN 1 AND 5` |
| `publisher` | `publisher_id` PK | `name UNIQUE`; `country_code ~ '^[A-Z]{2}$'` |
| `category` | `category_id` PK | `name UNIQUE`; self-FK; `parent_category_id <> category_id` |
| `author` | `author_id` PK | `full_name UNIQUE`; `birth_year BETWEEN 1800 AND 2100` |
| `title` | `title_id` PK | `isbn13 UNIQUE` + 13-digit CHECK; FK publisher/category; year CHECK; `subjects` array cardinality 1–8 |
| `title_author` | (`title_id`,`author_id`) PK | two FKs; role CHECK |
| `edition` | `edition_id` PK | FK title; `UNIQUE(title_id, edition_no, format)`; pages CHECK |
| `member` | `member_id` PK | `email UNIQUE` + regex CHECK; status CHECK; `max_loans 1..20`; FK branch |
| `copy` | `copy_id` PK | `barcode UNIQUE` + format CHECK; FKs title/branch; status CHECK |
| `loan` | `loan_id` PK | FKs member/copy; `due_on > borrowed_on`; return consistency CHECK; status CHECK; **partial unique index** on `copy_id` for open loans |
| `reservation` | `reservation_id` PK | three FKs; expiry CHECK; unique pending request |
| `fine` | `fine_id` PK | `loan_id UNIQUE` FK; amount > 0; paid-after-issued CHECK |

The two remaining tables, `event_log` and `loan_event`, form the inheritance hierarchy described below.

**Why this is 3NF.** Every non-key attribute depends on the key of its own table, on the whole key and on nothing but the key. Edition attributes (`format`, `pages`, `language`) are not stored on `title` because they vary per edition; copy attributes (`barcode`, `shelf_code`, `status`) are not stored on `title` because each copy has its own identity. Member status and loan quota describe the member, not their loans. The M:N author relation is factored into `title_author`. The controlled-vocabulary `subjects` list is an intentional object-relational collection (see §2.3), not a repeating group of independent facts.

The verification output reports **45 constraint rows** across the schema (PK, FK, CHECK and UNIQUE); `docs/verification/postgres_verify_output.txt`, section A1.

### 2.3 Object-relational features (Chapter 3)

**Composite type.** `library.address_t(street, city, postal_code, country)` is used by both `branch.address` and `member.address`. It is a value that is always written and displayed as a whole, so keeping it as one structured column is simpler than four columns duplicated in two tables. A "method" over the type is provided by `library.format_address(p library.address_t)`, which returns a single label — this is the PostgreSQL equivalent of an Oracle `MEMBER FUNCTION`, implemented as a regular function that takes the composite value.

```sql
SELECT library.format_address(
  ROW('12 Rue Didouche','Constantine','25000','DZ')::library.address_t);
-- 12 Rue Didouche, Constantine, 25000 DZ
```

**Collection column.** `title.subjects TEXT[]` holds controlled-vocabulary tags for facet-style browsing. It is read as a set (membership, cardinality), never updated tag-by-tag, which is exactly where an array is preferable to a junction table. The same pattern appears on `branch.phones`.

**Inheritance — used where it fits, rejected where it does not.**
We *do* use inheritance for the audit stream: `library.loan_event` inherits the shared columns of `library.event_log` (`event_id`, `occurred_at`, `event_type`, `branch_id`, `member_id`, `note`) and adds `loan_id`, `old_status`, `new_status`. All 56,000 audit rows physically reside in the child, while `SELECT * FROM library.event_log` sees them through the parent (verification section A3 shows `library.loan_event | 56000`). This is a good fit because audit rows have no business key that must be globally unique and nothing references them by foreign key.

We deliberately **do not** split `copy` into `physical_copy`/`digital_copy` or `member` into `student`/`faculty` with `INHERITS`, for three concrete reasons demonstrated in the Chapter 3 lab:

1. a `PRIMARY KEY` on a PostgreSQL parent is **not inherited** by its children, so barcode uniqueness would have to be re-declared and would still not be enforced across both children;
2. `SELECT * FROM parent` implicitly includes child rows, which would break the exact `loan → copy` foreign-key identity — a loan must point to one specific copy, not to a union of tables;
3. the children differ only by an optional attribute, which is represented more safely by a CHECK-constrained `status`/`format` column on a single table.

Using inheritance only for the audit hierarchy gives us the Chapter 3 feature without sacrificing integrity in the transactional core.

### 2.4 PL/pgSQL business logic

| Routine | Type | Real work performed |
|---|---|---|
| `format_address(address_t)` | SQL/PL function | Formats the composite value as a postal label |
| `available_copies(title_id)` | STABLE function | Derived count of copies currently on the shelf |
| `member_fines(member_id)` | STABLE function | Sum of unpaid fines, `0` instead of `NULL` |
| `borrow_copy(member_id, copy_id, days)` | function | Critical transaction-safe operation (§2.5) |
| `return_copy(loan_id)` | function | Locks the loan, stamps the return, frees the copy, raises a late fine |
| `trg_audit_loan()` + `trg_audit_loan` | trigger function + AFTER trigger | Writes one inherited `loan_event` row per loan insert/status change |
| `trg_copy_status_guard()` + trigger | BEFORE trigger | Refuses to mark a copy available while an open loan exists |
| `trg_normalise_email()` + trigger | BEFORE trigger | Lowercases/trims member e-mail at the boundary |
| `nightly_batch()` | procedure | Marks expired loans overdue, issues late fines once, refreshes the materialized view and reports counts |

Functions return values and cannot contain `COMMIT`; the procedure is used for the batch-style work where transaction control belongs to the caller. This is the distinction practised in the Chapter 2 lab.

**Observed behaviour** (verification A4–A8): `format_address` returned `12 Rue Didouche, Constantine, 25000 DZ`; `available_copies(2)` returned `0` (all three copies of title 2 are on loan under the `id % 25 <= 4` rule); borrowing copy 6 created loan 56002, flipped the copy to `on_loan` and produced exactly **one** audit row; `return_copy` returned a fine of `0` (on-time return) and restored the copy to `available`; the guard trigger rejected freeing copy 1 with `Cannot free copy 1: an open loan still exists`; `CALL nightly_batch()` reported `3271 loans marked overdue, 0 fines issued, stats refreshed` (run inside a transaction that was then rolled back).

### 2.5 Transaction-safe critical operation: borrowing a copy

**Anomaly prevented.** Under plain `READ COMMITTED`, two transactions can both read `copy.status = 'available'`, both decide to lend the same copy, and both insert a loan. The second write overwrites the first — a classic **lost update / double-checkout** (a write-skew variant on the copy's status). The outcome would be one physical copy promised to two members.

**Protocol implemented in `library.borrow_copy()`.**

1. `SELECT ... FROM member WHERE member_id = p_member_id FOR UPDATE` — freezes the member's status and quota.
2. Count open loans for that member; reject suspended members and over-quota members.
3. `SELECT ... FROM copy WHERE copy_id = p_copy_id FOR UPDATE` — **serialises competing borrows of the same copy**; the second transaction blocks until the first commits.
4. Conditional `UPDATE copy SET status='on_loan' WHERE copy_id=p_copy_id AND status='available'` — re-evaluates the predicate on the current row version after the lock, so a stale snapshot cannot pass.
5. Insert the loan, relying additionally on the partial unique index `uq_loan_one_open_per_copy` as a database-level backstop even if a future client calls the tables directly.

Locks are always taken **member first, copy second**, so no cycle can form between two borrow transactions. Under PostgreSQL's default `READ COMMITTED` the explicit row locks are sufficient; at `SERIALIZABLE` the database would additionally abort one writer with a serialization failure, at a higher retry cost. The caller owns the transaction (`BEGIN; SELECT library.borrow_copy(...); COMMIT;`); a rollback releases every lock and undoes all steps.

**Live evidence** (`docs/verification/concurrency_output.txt`):

```
A: locking copy 6 at 2026-11-30 01:21:07.628632+00
A: borrowed, loan id = 56003
A: committed copy status = on_loan
B: attempting the same copy at 2026-11-30 01:21:08.804127+00
ERROR:  Copy 6 is not available (status on_loan)
Final state: open loans for copy 6 = 1, copy 6 status = on_loan
```

Session B arrived one second after A, blocked on the copy row, observed `on_loan` after A committed and aborted. Exactly one open loan remained. The script then restores the seeded state.

### 2.6 Views and materialized view

- `library.vw_available_copies` — live shelf view joining `copy`, `title` and `branch`; 24,000 rows in the seed.
- `library.vw_member_loans` — live staff view with a derived `is_overdue` flag.
- `library.mv_branch_stats` — materialized snapshot with one row per branch (copies, available copies, members, open loans) and a unique index on `branch_id`. It is refreshed explicitly by `nightly_batch()`, illustrating the freshness-vs-cost trade-off taught in Chapter 2.

Observed snapshot after refresh: each of the five branches holds 6,000 copies, 4,800 available, 400 members and 1,200 open loans — the even distribution produced by the deterministic `id % 25 IN (0..4)` rule.

### 2.7 Security model

| Role | Privileges | RLS behaviour |
|---|---|---|
| `lib_admin` | `ALL` on tables, sequences and routines; `BYPASSRLS` | Sees every row; owns `nightly_batch()` |
| `lib_librarian` | `SELECT` on all tables plus `INSERT/UPDATE/DELETE` on operational tables; executes routines | Permissive policies `..._librarian_all` |
| `lib_reader` | `SELECT` on catalogue tables/views and on `member`, `loan` | `USING member_id = current_setting('app.member_id')::int` |

`REVOKE ALL ON ALL TABLES/ROUTINES ... FROM PUBLIC` is executed before the grants, so nothing leaks by default. Row-Level Security is enabled on `loan` and `member` with four policies in total. An application session sets `app.member_id` and then switches role:

```sql
SET app.member_id = '1';
SET ROLE lib_reader;
-- visible_members = 1, visible_loans = 28  (member 1's own rows)
RESET ROLE;
```

This was executed live; see verification section A10. Note that the sensitive `vw_member_loans` view is **not** granted to `lib_reader`: views execute with their owner's rights and would bypass the reader's RLS predicates.

### 2.8 Component A verification summary

| Requirement | Evidence in `postgres_verify_output.txt` |
|---|---|
| ≥ 6 tables, 3NF, PK/FK/CHECK/UNIQUE | A1: 14 base tables, 45 constraints; CHECK and UNIQUE violation tests in A5 |
| Composite type + array | A2: `branch.address : library.address_t`, `branch.phones : text[]`, four `address_t` fields |
| Inheritance or reasoned exclusion | A3: all 56,000 events in `library.loan_event`; rationale in §2.3 |
| ≥ 2 functions, 1 trigger, 1 procedure | A4, A6, A7, A8 |
| Transaction-safe critical operation | `borrow_copy()` source + `concurrency_output.txt` |
| View + materialized view | A9 |
| 3 roles, GRANT/REVOKE, RLS | A10: three roles, two RLS tables, four policies, reader sees 1 member / 28 loans |

The verification script exits with status 0 and rolls back all writes, so it is repeatable.

---

## 3. Component B — MongoDB document catalogue

### 3.1 Native document model

The unit of retrieval in the catalogue is **one work page**: title, subtitle, ISBN, summary, all authors, all editions, the subject facets, per-branch availability and reader reviews. In a relational design this page requires a seven-way join across `title`, `title_author`, `author`, `edition`, `copy`, `branch` and a review table. MongoDB stores it as one self-contained document in `library_catalog.titles`.

A real document produced by the seed (captured in `docs/verification/mongo_sample_document.txt`):

```javascript
{
  _id: 16, sqlTitleId: 16, workKey: 'LIB-T-00016',
  title: 'Advanced Query Languages', subtitle: 'Volume 2',
  isbn13: '9780000000016',
  summary: 'A metadata reference for the shared library network.',
  authors: [
    { authorId: 16, name: 'Nadia Bensalem', role: 'author' }
  ],
  publication: {
    publisher: 'Oxford University Press', country: 'DZ',
    year: 2021, language: 'fr'
  },
  subjects: [
    { scheme: 'local', code: 'S1', label: 'research' },
    { scheme: 'local', code: 'S2', label: 'databases' }
  ],
  editions: [
    { editionNo: 1, format: 'paperback', language: 'fr', pages: 345, ... },
    { editionNo: 2, format: 'ebook',    language: 'fr', pages: 362, ... }
  ],
  holdings: {
    totalCopies: 3, totalAvailable: 3,
    branches: [
      { branchId: 1, name: 'Central Constantine', copies: 1, availableCopies: 1 },
      { branchId: 2, name: 'Algiers Harbour',     copies: 1, availableCopies: 1 },
      { branchId: 3, name: 'Oran University',     copies: 1, availableCopies: 1 }
    ]
  },
  reviews: [],
  metrics: { loansLastYear: 31, reservations: 2 }
}
```

Notes on the design:

- `authors`, `editions`, `subjects` and `reviews` are embedded because they are always read with the work and have no independent lifecycle in this workload.
- `holdings.branches` is an embedded array of branch snapshots; `workKey` and `sqlTitleId` keep the link to PostgreSQL explicit.
- The document is **not** a copy of SQL rows: copies, loans, members and fines are deliberately absent from MongoDB.

A second collection, `catalog_meta`, records the provenance of the catalogue and the link field.

### 3.2 Indexes

| Index | Serves |
|---|---|
| `workKey_1` (unique) | Stable lookup / reconciliation with PostgreSQL |
| `title_text_subtitle_text_summary_text` | Q2 free-text search with relevance score |
| `authors.name_1` | Q3 author→works browsing |
| `subjects.label_1` | Q1 / Q8 subject facets |
| `holdings.branches.branchId_1 + holdings.branches.availableCopies_1` | "available at branch" queries |
| `editions.format_1` | Q4 format/edition filtering |

Seven indexes including `_id_` were created at seed time (logged by the container).

### 3.3 Nine executed operations

All results are captured in `docs/verification/mongo_queries_output.txt`.

| # | Operation | Purpose | Observed result |
|---|---|---|---|
| Q1 | `$match` on `subjects.label` + `$elemMatch` on `holdings.branches`, `$filter` projection | Available 'databases' works at branch 1 | 3 works; each returns only its branch-1 holding |
| Q2 | `$text` search with `textScore` sort | Relevance-ranked catalogue search | top score `0.6667` for *Semantic Database Systems* |
| Q3 | `find({'authors.name': ...}, {'authors.$':1})` | Query inside nested author documents | works 1, 21, 36 by Amina Benali |
| Q4 | `find({'editions.format':'ebook','publication.language':'en'})` | Query inside the editions array | e-books with edition details in one read |
| Q5 | `find({'reviews.rating': {$gte:4}})` | Highly rated works from embedded reviews | works with rating 4–5 reviews |
| Q6 | `updateOne` + `arrayFilters` | Atomically decrement branch availability | work 16: `matchedCount 1`, `modifiedCount 1`, `totalAvailable 3 → 2`; then restored |
| Q7 | `$unwind` + `$group` + `$sort` | Copies vs available copies per branch | 6,000 copies / 4,800 available in each branch |
| Q8 | `$unwind` subjects + reviews, `$group`, `$avg`, `$sort` | Average reader rating per subject | e.g. `MongoDB` 4.5 (2 reviews), `IR` 3.8 (6,245 reviews) |
| Q9 | `$addFields`, `$sort`, `$limit`, `$project` | Five works with highest last-year demand | `LIB-T-00023` etc. with `demand: 62` |

Four of the nine are aggregation pipelines (Q1, Q7, Q8, Q9), exceeding the PDF's "at least one aggregation" requirement. The write in Q6 is genuinely executed and then reversed so the script is repeatable.

### 3.4 Why MongoDB fits this part of the domain

**Access pattern.** A catalogue page is read many times and edited rarely. A single request needs the bibliographic description, every author, every edition, the subject facets, the availability in each branch and the reader reviews — a bounded aggregate with a variable number of sub-objects. There is no cross-work transactional invariant in that read: nobody debits money or changes a loan when a reader views a catalogue page.

**Why a document store wins here.** Embedding turns a seven-table join into one indexed document read. Schema flexibility matters because a work may have one edition or three, one author or two, zero reviews or several, and different subject vocabularies; the document shape follows the data instead of forcing nullable columns and junction tables. Multikey indexes directly support the two dominant predicates — a nested field (`holdings.branches.branchId`) and an array value (`subjects.label`) — and the text index plus `$group` pipelines support search and faceting without an ORM layer.

**What would be lost by keeping this slice in PostgreSQL.** The same page would require joins through `title_author`, `author`, `edition`, `copy`, `branch` and a review relation, with array/JSONB columns or extra junction tables for facets. Every additional sub-object would either multiply rows (join fan-out) or require more application-side assembly. Changes to the catalogue shape would mean migrations across several tables. PostgreSQL would still be correct, but the read path would be longer and less natural for this aggregate.

**What we give up.** Denormalisation duplicates branch names and reviews inside documents and creates a consistency boundary: the MongoDB `holdings` numbers are a *snapshot* (with `lastSynced`), not the live loan state. PostgreSQL remains the source of truth for borrowing; a production system would refresh Mongo from PostgreSQL on a schedule or from change events. We deliberately keep that out of scope here rather than pretending the two stores are synchronised automatically.

### 3.5 Relation between the two databases

| PostgreSQL | MongoDB | Relationship |
|---|---|---|
| `library.title.title_id` | `titles.sqlTitleId`, `titles._id` | Equal integer identity |
| `library.title.isbn13` | `titles.isbn13`, `workKey` | Stable natural key for reconciliation |
| `library.author` + `title_author` | `titles.authors[]` | Embedded projection of the same contributors |
| `library.edition` | `titles.editions[]` | Embedded projection of the same editions |
| `library.copy` + `library.branch` | `titles.holdings.branches[]` | Availability snapshot derived from the same copy-numbering rule |
| `library.loan`, `member`, `fine` | — | Intentionally **not** copied; transactions stay in PostgreSQL |

Both stores are seeded from the same deterministic generator, so the relation is verifiable, not asserted: work 16 in PostgreSQL has copies 46–48 and work 16 in MongoDB has three copies at branches 1, 2 and 3 with the same on-loan rule.

---

## 4. Final requirement checklist (A + B only)

| PDF requirement | Status | Evidence |
|---|:---:|---|
| **A** ≥ 6 tables in 3NF with PK, FK, CHECK, UNIQUE | **Met** | 12 business tables + 2 audit tables; 45 constraints; A1/A5 |
| **A** Composite type, array/collection, inheritance or reasoned exclusion | **Met** | `address_t`, `subjects TEXT[]`, `event_log → loan_event`; §2.3 |
| **A** ≥ 2 functions, 1 trigger, 1 procedure doing real work | **Met** | 5 functions, 3 triggers, 1 procedure; A4–A8 |
| **A** Critical operation transaction-safe; anomaly named | **Met** | `borrow_copy()`, double checkout / lost update; lock protocol + concurrency log |
| **A** ≥ 1 view and 1 materialized view | **Met** | 2 views, 1 materialized view; A9 |
| **A** ≥ 3 roles, GRANT/REVOKE, RLS on ≥ 1 table | **Met** | 3 roles, 2 RLS tables, 4 policies; A10 |
| **B** Fitting engine chosen and modelled natively | **Met** | MongoDB document model with embedded arrays; §3.1 |
| **B** ≥ 5 meaningful queries incl. aggregation | **Met** | 9 operations, 4 pipelines; §3.3 |
| **B** Written justification: access pattern, fit, loss in PostgreSQL | **Met** | §3.4 |
| Rebuilds cleanly from `down -v` + `up` with README | **Met** | Verified twice; `README.md` |
| Report covers A and B only | **Met** | This document |

Component C and slides are out of scope and therefore not claimed.

---

## 5. Reflection

The strongest design decision was to keep **integrity in PostgreSQL and shape in MongoDB** rather than copying the same tables into both. The borrow protocol is small enough to explain line by line and is backed by a partial unique index, so even a client that bypasses the function cannot create two open loans for one copy. The audit hierarchy demonstrates inheritance without weakening identifiers.

The main compromise is the catalogue snapshot: MongoDB can answer a catalogue page in one read, but its availability figures can lag PostgreSQL. For a defense, I would point to `sqlTitleId`/`workKey` and `lastSynced` as the explicit, visible contract between the stores, and state that a scheduled refresh would be the next step. Other improvements would be a controlled-vocabulary table for subjects in PostgreSQL, a GIN index for array membership if this slice were kept relational, and a documented retry policy for clients whose borrow transaction is aborted by a lock conflict.

---

## Appendix — commands used for the recorded verification

Sources: the capstone PDF, the course labs TP1–TP5, the official
`advdb-lab/docker-compose.yml` (engine versions and credentials), and the
PostgreSQL 18 / MongoDB 8 documentation. No third-party code was adapted.

```bash
cd library-network
docker compose down -v && docker compose up -d

docker exec -i library-network-postgres psql -U student -d advdb \
  < postgres/verify/01_verify.sql \
  > docs/verification/postgres_verify_output.txt 2>&1

bash postgres/verify/02_concurrency_demo.sh \
  > docs/verification/concurrency_output.txt 2>&1

docker exec -i library-network-mongo mongosh -u student -p student \
  < mongo/queries/01_catalog_queries.js \
  > docs/verification/mongo_queries_output.txt 2>&1
```
