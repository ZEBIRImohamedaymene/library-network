# Component C — Performance & Tuning Study

**Library Network — Polyglot Persistence Capstone**
**Advanced Databases (UEF11) — Université Constantine 2 — 2026/2027**

This document is the written report for **Component C** of the capstone. It
complements `report/REPORT.md`, which covers Components A (PostgreSQL
object-relational core) and B (MongoDB catalogue). Nothing in the schema, the
seed data of A/B, the MongoDB model or the A/B Docker images was changed for
this study: Component C only **adds** indexes and a separate, idempotent volume
generator to the existing `library` database and measures the result.

The optional **Citus distribution bonus** is documented in §9. It runs on a
separate, opt-in compose stack with its own rebuilt `library.loan` table, so it
does not change the A/B schema, the Docker setup or any number in §1–§8.

Every number in §1–§8 comes from an execution on the standard lab image
(`postgres:18`, PostgreSQL 18.6) with unchanged server settings. The §9 numbers
come from the Citus 15 / PostgreSQL 18.7 bonus stack and are labelled there.
Raw output is in `postgres/performance/outputs/` and
`postgres/performance/citus/outputs/`; no result was hand-written.

---

## 1. Objective

The task is to prove, with measurements, that:

1. the main event table is large enough that a missing index is visibly
   expensive;
2. three representative queries can be measured with
   `EXPLAIN (ANALYZE, BUFFERS)` before tuning;
3. the right B-tree and GIN indexes remove the expensive access paths and the
   same queries become materially faster;
4. the indexes have a real cost, which must be understood rather than ignored.

---

## 2. Environment and data volume

| Item | Value |
|---|---|
| Engine | PostgreSQL 18.6 (Debian 18.6-1.pgdg13+2), `postgres:18` |
| Container | `library-network-postgres`, database `advdb`, user `student` |
| `shared_buffers` / `work_mem` | 128 MB / 4 MB (lab defaults, unchanged) |
| `effective_cache_size` / `random_page_cost` | 4 GB / 4.0 (unchanged) |
| `max_parallel_workers_per_gather` | 2 (unchanged) |
| Database size after the full study | 328 MB |

The A/B seed already loads 5 branches, 2,000 members, 10,000 titles and 30,000
copies. `postgres/performance/01_generate_volume.sql` scales the **main event
table** `library.loan` from 56,000 to **1,000,000 rows** with deterministic
`generate_series` history. It is idempotent: re-running it adds nothing.

Every generated loan is a **returned** loan, because a physical copy may only
have one *open* loan at a time (`uq_loan_one_open_per_copy`). The insert goes
through the normal table, so the audit trigger fires and the inherited
`loan_event` child grows to 1,000,000 rows as well.

| Relation | Rows | Physical footprint (heap / with indexes) |
|---|---:|---:|
| `library.loan` (main event table) | 1,000,000 | 80 MB / 134 MB |
| `library.loan_event` (audit child) | 1,000,000 | 120 MB / 153 MB |
| `library.copy` | 30,000 | 2.6 MB / 6.0 MB |
| `library.title` | 10,000 | 2.2 MB / 2.9 MB |
| `library.member` | 2,000 | 0.6 MB |
| `library.branch` | 5 | — |

Loan mix: **994,000 returned** and **6,000 open** (active), spread over
2024–2026. This follows the PDF's "many events referencing few entities" rule:
one million events point at only 2,000 members and 30,000 copies.

> **Why 1,000,000 and not 50,000?** At 56,000 rows a sequential scan is cheap
> enough that an index would show little benefit. At 1,000,000 rows the
> un-indexed queries below scan the whole table and take 49–811 ms; that is
> the "before" the study needs. The volume is inside the PDF's
> 100,000–1,000,000 guidance for the main event table.

---

## 3. The three representative queries

The three queries are realistic library operations, not synthetic benchmarks.
They exercise different access patterns, which is why they need different
index types.

| # | Operation | Access pattern | Index it needs |
|---|---|---|---|
| **Q1** | Weekly circulation report: how many loans were created per day during one week? | Range predicate on a timestamp + aggregate | B-tree on `loan(borrowed_on)` |
| **Q2** | Latest-returns desk feed: the 50 most recently returned loans, with member, title and branch | `ORDER BY … DESC LIMIT 50` over one status | Partial B-tree on `loan(returned_on) WHERE status='returned'` |
| **Q3** | Circulation of works in one precise subject facet: find every work tagged `inheritance`, then count its copies and loans | Array containment + two joins | **GIN** on `title(subjects)` plus two supporting B-trees |

### Q1 — weekly circulation

```sql
SELECT date_trunc('day', l.borrowed_on) AS day,
       count(*) AS loans
FROM library.loan l
WHERE l.borrowed_on >= TIMESTAMPTZ '2024-09-02 00:00:00+00'
  AND l.borrowed_on <  TIMESTAMPTZ '2024-09-09 00:00:00+00'
GROUP BY 1
ORDER BY 1;
```

### Q2 — latest 50 returns

```sql
SELECT l.loan_id, m.full_name, t.title, b.name AS branch, l.returned_on
FROM library.loan l
JOIN library.member m ON m.member_id = l.member_id
JOIN library.copy   c ON c.copy_id  = l.copy_id
JOIN library.title  t ON t.title_id = c.title_id
JOIN library.branch b ON b.branch_id = c.branch_id
WHERE l.status = 'returned'
ORDER BY l.returned_on DESC
LIMIT 50;
```

### Q3 — precise subject facet and its circulation

```sql
SELECT t.title_id, t.title, count(l.loan_id) AS loan_count
FROM library.title t
JOIN library.copy c      ON c.title_id = t.title_id
LEFT JOIN library.loan l ON l.copy_id  = c.copy_id
WHERE t.subjects @> ARRAY['inheritance']
GROUP BY t.title_id, t.title
ORDER BY loan_count DESC;
```

`subjects` is the `TEXT[]` collection column from Component A §2.3, and `@>`
is exactly the operator a GIN multikey index accelerates. The facet is a
curated, precise term; the generated titles only use eight broad tags, so a
precise term is the realistic way for a reader to ask "show me this subject"
without matching a quarter of the catalogue.

---

## 4. Baseline — before tuning

Captured with `EXPLAIN (ANALYZE, BUFFERS)` in
`postgres/performance/02_measure_before.sql`; the Component C indexes are
dropped and `VACUUM (ANALYZE)` is run first, so the state is genuinely
untuned. Each query runs twice; the second run is reported (the first warms
the buffer cache). Full plans: `outputs/02_measure_before.txt`.

| Query | Execution time | Plan shape (measured run) | Shared buffers |
|---|---:|---|---|
| Q1 | **49.095 ms** | `Parallel Seq Scan on loan l` (1,000,000 rows read; 9,053 kept) → partial hash aggregate → gather merge | hit 1,093 / read 9,221 |
| Q2 | **811.502 ms** | `Parallel Seq Scan on loan` for `status='returned'` → four hash joins (member, copy, title, branch) → `top-N heapsort` over the whole returned history (~994,000 rows) → `Limit 50` | hit 3,637 / read 8,657 |
| Q3 | **149.059 ms** | `Hash Right Join` with a full `Seq Scan on loan l` (1,000,000 rows) and `Seq Scan on title` (10,000 rows, 9,999 filtered out) | hit 2,632 / read 8,281 |

Key plan evidence:

```
Q1:  ->  Parallel Seq Scan on loan l
           Filter: borrowed_on >= '2024-09-02' AND borrowed_on < '2024-09-09'
           Rows Removed by Filter: 330316
     Execution Time: 49.095 ms

Q2:  ->  Parallel Seq Scan on loan l
           Filter: (status = 'returned')
     ->  Sort  ... top-N heapsort  Memory: 36kB
     Execution Time: 811.502 ms

Q3:  ->  Seq Scan on loan l  (actual rows=1000000)
     ->  Seq Scan on title t
           Filter: (subjects @> '{inheritance}'::text[])
           Rows Removed by Filter: 9999
     Execution Time: 149.059 ms
```

Interpretation:

- Q1 reads **all** 1,000,000 loans to keep 9,053 (0.9 %). The predicate is
  highly selective, so a B-tree on `borrowed_on` can jump straight to the week.
- Q2 reads and sorts the **entire returned history** just to take 50 rows.
  Sorting ~994,000 rows for a 50-row answer is the dominant cost.
- Q3 scans the whole loan table **for one title**. A single `title` row joins
  to three `copy` rows and then to only 99 loans; the plan does 1,000,000 row
  reads to find them.

---

## 5. Indexes added

File: `postgres/performance/03_indexes.sql`.

```sql
-- Q1: range scan / index-only scan on the loan timestamp
CREATE INDEX idx_perf_loan_borrowed_on
    ON library.loan (borrowed_on);

-- Q2: only returned rows can answer "latest returns"; the index supplies
-- the ORDER BY, so LIMIT 50 stops after 50 index entries
CREATE INDEX idx_perf_loan_returned_on
    ON library.loan (returned_on)
    WHERE status = 'returned';

-- Q3: multikey array containment (@>, &&, <@)
CREATE INDEX idx_perf_title_subjects
    ON library.title USING gin (subjects);

-- Q3 join support: title -> its copies -> their loans
CREATE INDEX idx_perf_copy_title ON library.copy (title_id);
CREATE INDEX idx_perf_loan_copy   ON library.loan (copy_id);
```

Why each one:

- **`idx_perf_loan_borrowed_on` (B-tree).** Q1 filters a contiguous timestamp
  range and needs only `borrowed_on`; the index can answer the query with an
  **Index Only Scan** (`Heap Fetches: 0` after `VACUUM`).
- **`idx_perf_loan_returned_on` (partial B-tree).** The predicate
  `status='returned'` is in the index definition; the index is ordered by
  `returned_on`, so `ORDER BY returned_on DESC LIMIT 50` becomes a short
  backward index scan. The partial predicate expresses the business rule "only
  returned loans belong in the returns feed" and keeps the index independent
  of the small but frequently updated open-loan working set.
- **`idx_perf_title_subjects` (GIN).** `subjects` is `TEXT[]`; only GIN
  supports `@>` containment over array elements efficiently.
- **`idx_perf_copy_title` and `idx_perf_loan_copy` (B-trees).** Without them
  Q3 can find the right title with GIN but must still scan 30,000 copies and
  1,000,000 loans. With them the planner can use nested loops: one title →
  three copies → 99 loans. `idx_perf_loan_copy` is deliberately a **full**
  index; the existing `uq_loan_one_open_per_copy` is partial and only helps
  open loans.

---

## 6. After tuning — same queries, same data

Captured by `postgres/performance/04_measure_after.sql` after creating the
indexes and refreshing statistics. Full plans:
`outputs/04_measure_after.txt`.

| Query | Before | After | Speed-up | Reduction | New plan (measured run) |
|---|---:|---:|---:|---:|---|
| Q1 | 49.095 ms | **3.709 ms** | **13.2×** | 92.4 % | `Index Only Scan using idx_perf_loan_borrowed_on` (9,053 rows, `Heap Fetches: 0`, 11 buffers) |
| Q2 | 811.502 ms | **1.065 ms** | **762×** | 99.87 % | `Index Scan Backward using idx_perf_loan_returned_on` + 4 memoized PK lookups, `Limit 50` |
| Q3 | 149.059 ms | **0.425 ms** | **351×** | 99.72 % | `Bitmap Index Scan on idx_perf_title_subjects` → `Index Scan idx_perf_copy_title` → `Index Scan idx_perf_loan_copy` |

Key plan evidence:

```
Q1:  ->  Index Only Scan using idx_perf_loan_borrowed_on on loan l
           Index Cond: (borrowed_on >= ... AND borrowed_on < ...)
           Heap Fetches: 0
     Execution Time: 3.709 ms        (was 49.095 ms)

Q2:  ->  Limit
       ->  Nested Loop
         ->  Index Scan Backward using idx_perf_loan_returned_on on loan l
               (actual rows=50)
     Execution Time: 1.065 ms        (was 811.502 ms)

Q3:  ->  Nested Loop Left Join
         ->  Bitmap Heap Scan on title t
               ->  Bitmap Index Scan on idx_perf_title_subjects
                     Index Cond: (subjects @> '{inheritance}'::text[])
         ->  Index Scan using idx_perf_copy_title on copy c
         ->  Index Scan using idx_perf_loan_copy on loan l
     Execution Time: 0.425 ms        (was 149.059 ms)
```

The plan **shape** changed in exactly the intended way:

- full scans of `loan` disappeared from all three queries;
- Q1 touches 11 buffers instead of ~10,300;
- Q2 stops after 50 index entries instead of sorting the whole history;
- Q3 turns one million row reads into 1 + 3 + 99 row lookups.

Both states returned the same rows: Q1 seven daily counts, Q2 fifty loans, Q3
one title with 99 loans. The speed-up therefore comes from a better access
path, not from returning less data.

The warm-up runs in the capture file are slower (Q2 after: 15.1 ms; Q3 after:
8.2 ms). The gap between run 1 and run 2 is buffer warming and memoization —
the same reason the baseline reports run 2, so the comparison is fair. Even
using the warm-up numbers, every tuned query is still faster than its
baseline.

---

## 7. Trade-offs introduced by the indexes

Indexes are not free. This study measures both costs: **storage** and **write
cost**.

### 7.1 Storage

From `outputs/05_index_sizes.txt` (after the final `VACUUM`):

| Component C index | Size | As % of its table's heap |
|---|---:|---:|
| `idx_perf_loan_copy` | 7,320 kB | 8.9 % |
| `idx_perf_loan_borrowed_on` | 7,048 kB | 8.6 % |
| `idx_perf_loan_returned_on` (partial) | 6,808 kB | 8.3 % |
| `idx_perf_copy_title` | 496 kB | 18.4 % |
| `idx_perf_title_subjects` (GIN) | 80 kB | 3.6 % |
| **Total** | **21,752 kB ≈ 21.2 MiB** | |

The tuned `library.loan` relation is **134 MB** for an **80 MB** heap. The
three Component C indexes on `loan` account for about **21 MB** (roughly 26 %
of the heap); the remaining ~33 MB of index overhead is the pre-existing
primary key and Component A's indexes. The whole database grows to 328 MB
after the full study. This is the obvious price of turning three full scans
into index lookups.

The partial index deserves an honest note: in the current distribution
994,000 of 1,000,000 loans are already returned, so the partial predicate saves
only ~0.6 % of entries. Its value here is the **ordering and the explicit
predicate**, not space. In a system that archives old loans or keeps many open
loans, the same definition would be much smaller than a full index.

### 7.2 Write cost

Two measurements are in `outputs/06_write_cost.txt`.

**Real insert path (20,000 returned loans, each round rolled back):**

| Rounds | Without C indexes | With C indexes |
|---|---:|---:|
| 1 | 1,450.94 ms | 1,709.99 ms |
| 2 | 1,072.44 ms | 1,327.08 ms |
| 3 | 1,110.48 ms | 1,392.93 ms |
| **Median** | **1,110.49 ms** | **1,392.93 ms** |

Adding the three loan indexes costs about **282 ms per 20,000 rows
(+25.4 %, ≈ 14 µs per row)** on the real path. The absolute insert cost is
high because every loan also fires the audit trigger and writes one inherited
`loan_event` row plus foreign-key checks; index maintenance is a smaller
fraction of that total.

**Isolated index-maintenance probe (100,000 rows, two identical tables, one
with the same three B-trees):**

| Rounds | Without indexes | With indexes |
|---|---:|---:|
| 1 | 1,294.67 ms | 2,392.76 ms |
| 2 | 1,787.03 ms | 1,830.64 ms |
| 3 | 1,081.59 ms | 2,551.81 ms |
| **Median** | **1,294.67 ms** | **2,392.76 ms** |

Isolated from the trigger and foreign keys, the three B-trees add about
**1.10 s per 100,000 rows (+85 %, ≈ 11 µs per row)**. The run-to-run variance
is visible (the Docker Desktop VM is shared with the host), which is why the
median is reported and both directions of the measurement are kept in the
capture. The important result is consistent across both experiments:
**maintaining the three loan indexes together costs roughly 11–14 µs per
inserted loan in this environment** (about 4–5 µs per index).

**Judgement.** This is the right trade for the library: loans are written a few
thousand times a day, while the circulation report, the returns desk and the
catalogue facet are read continuously, and the indexes save hundreds of
milliseconds per read. For an append-only high-write table (the course's
ride-position example), the same three B-trees would be a poor choice and one
would partition by time and keep only the partition-level indexes needed.

The GIN index also has a higher per-row update cost than a B-tree. It is
acceptable here because `title` is a read-mostly catalogue table: titles are
inserted once and rarely changed, while subject search is a core read path.

---

## 8. Reproducing the study

From `library-network/`:

```bash
# 1. Clean rebuild of A + B (unchanged)
docker compose down -v
docker compose up -d

# 2. Whole Component C study (volume -> baseline -> indexes -> after -> trade-offs)
bash postgres/performance/run_performance.sh
```

The script writes every capture into `postgres/performance/outputs/`:

| File | Content |
|---|---|
| `00_environment.txt` | engine, settings, row counts |
| `01_volume_load.txt` | scale-up to 1,000,000 loans |
| `02_measure_before.txt` | three queries, untuned, with buffers |
| `03_indexes.txt` | index definitions actually created |
| `04_measure_after.txt` | the same three queries, tuned |
| `05_index_sizes.txt` | index sizes and usage counters |
| `06_write_cost.txt` | real and isolated write-cost benchmarks |
| `07_timing_summary.txt` | one-line timing index for the tables above |

Individual steps can also be run in order with `psql`, e.g.:

```bash
docker exec -i library-network-postgres psql -U student -d advdb \
  < postgres/performance/02_measure_before.sql
```

The volume generator is idempotent, and `02_measure_before.sql` drops the
Component C indexes before measuring, so the study can be re-run on the same
database without a rebuild. To return to the A/B baseline, rebuild with
`docker compose down -v && docker compose up -d`.

**No server configuration was tuned.** `shared_buffers`, `work_mem`,
`random_page_cost`, the PostgreSQL image and the Docker Compose file are
exactly the course-lab defaults. The only transient setting is a
session-local `maintenance_work_mem = '256MB'` used by `03_indexes.sql` while
the indexes are built; it affects index creation time only, not the measured
queries. The lasting changes are the indexes and the generated rows.

---

## 9. Optional bonus — distributing the hot table with Citus

The bonus asks for one hot table to be distributed with Citus and for the
same query to be compared between a single-node and a distributed setup. This
was done on a **separate, opt-in stack** so that Components A, B and the main
study above are untouched:

```bash
docker compose --profile citus up -d       # 1 coordinator + 2 workers
bash postgres/performance/citus/run_citus.sh
```

A normal `docker compose up -d` still starts only PostgreSQL and MongoDB: the
three Citus services exist only under the `citus` profile (see
`docker-compose.yml`). The coordinator is published on host port **5433** to
avoid the main PostgreSQL on 5432. The image is
`citusdata/citus:15.0-pg18` (Citus 15, PostgreSQL 18.7), the closest Citus
build to the lab's PostgreSQL 18. The bonus cluster uses its own volumes and
its own rebuilt `library.loan` table; it does not read the host database.

### 9.1 Cluster and table setup

The coordinator is registered with its compose hostname, then the two workers
are added (script `citus/00_cluster.sql`, idempotent):

```sql
CREATE EXTENSION IF NOT EXISTS citus;
SELECT citus_set_coordinator_host('citus', 5432);
SELECT citus_add_node('citus-worker-1', 5432);
SELECT citus_add_node('citus-worker-2', 5432);
```

`pg_dist_node` then contains one coordinator and two workers
(`outputs/citus/00_cluster.txt`). `library.loan` is rebuilt on the coordinator
as a **plain local table** with the same deterministic 1,000,000-loan volume
and the same weekly-circulation shape as Component C
(`citus/01_build_local.sql`), measured, and only then distributed:

```sql
SET citus.shard_count = 8;
SET citus.shard_replication_factor = 1;
SELECT create_distributed_table('library.loan', 'loan_id');
SELECT truncate_local_data_after_distributing_table('library.loan');
```

The result (`outputs/citus/05_status.txt`) is a hash-distributed table with
**8 shards**, 4 per worker, about **55 MB per worker** and **1,000,000 rows**
read through the coordinator:

| Cluster node | Role | Shards | Shard bytes |
|---|---|---:|---:|
| `citus` | coordinator | — | — |
| `citus-worker-1` | worker | 4 | 55 MB |
| `citus-worker-2` | worker | 4 | 55 MB |

`loan_id` is the primary key and is uniformly distributed, so hash
distribution gives two balanced shards sets. It is **not** the column Q1
filters on, which matters for the interpretation below.

### 9.2 The same query, four states

The bonus reuses **Q1** exactly (weekly circulation by day). It was measured
with `EXPLAIN (ANALYZE, BUFFERS)` in two states on the single-node table
(without and with the `borrowed_on` B-tree), and in the same two states after
distribution. As in §4/§6, each query runs twice and the second, warm run is
reported. Raw plans: `outputs/citus/02_measure_local.txt` and
`outputs/citus/04_measure_distributed.txt`; the extracted timings are in
`outputs/citus/06_timing_summary.txt`.

| Setup | `borrowed_on` B-tree | Plan (measured run) | Execution time |
|---|---|:---|---:|
| Single node — local table on coordinator | no | `Parallel Seq Scan on loan`, 1,000,000 rows, 9,588 kept | **32.061 ms** |
| Single node — local table on coordinator | yes | `Bitmap Index Scan` → `Bitmap Heap Scan`, 6,691 heap blocks | **12.307 ms** |
| Distributed — 8 shards on 2 workers | yes | `Custom Scan (Citus Adaptive)`, `Task Count: 8`, 896 bytes returned; worker task 2.371 ms | **13.278 ms** |
| Distributed — 8 shards on 2 workers | no | `Custom Scan (Citus Adaptive)`, `Task Count: 8`; per-shard `Seq Scan`, 123,948 rows filtered; worker task 13.922 ms | **36.729 ms** |

Key plan evidence:

```
Single node, indexed:
  ->  Bitmap Index Scan on idx_citus_loan_borrowed_on
        Index Cond: (borrowed_on >= ... AND borrowed_on < ...)
  Execution Time: 12.307 ms

Distributed, indexed:
  ->  Custom Scan (Citus Adaptive)
        Task Count: 8
        Tuple data received from nodes: 896 bytes
        ->  Task ... Node: host=citus-worker-2
              ->  Bitmap Heap Scan on loan_102011 l
                    ->  Bitmap Index Scan on idx_citus_loan_borrowed_on_102011
              Execution Time: 2.371 ms         (worker task)
  Execution Time: 13.278 ms                    (coordinator total)

Distributed, no index:
        Task Count: 8
        ->  Task ... ->  Seq Scan on loan_102014 l
              Rows Removed by Filter: 123948
              Execution Time: 13.922 ms        (worker task)
  Execution Time: 36.729 ms                    (coordinator total)
```

Within the bonus, the index effect is consistent and large: **2.6×** faster on
the single node (32.061 → 12.307 ms) and **2.8×** faster when distributed
(36.729 → 13.278 ms). Distribution itself did **not** make this query faster:

- distributed indexed (13.278 ms) is **7.9 % slower** than single-node indexed
  (12.307 ms);
- distributed unindexed (36.729 ms) is **14.6 % slower** than single-node
  unindexed (32.061 ms).

### 9.3 Why distribution did not help Q1

The measured cause is visible in the plans, and it is the expected one:

1. **No shard pruning.** Q1 filters `borrowed_on`, but the table is
   distributed by `loan_id`. All 8 shards contain rows for the target week, so
   `Task Count: 8` means every shard must run. A distribution column can only
   prune work when the query filters on that same column.
2. **Coordination costs more than the work saved.** The indexed worker task
   finishes in 2.371 ms, but the coordinator reports 13.278 ms: roughly 11 ms
   of planning, fan-out, task management and result combination for only 896
   bytes returned. Two workers on one Docker Desktop VM also share the same
   CPU and disk, so eight shard tasks compete for the same cores rather than
   adding hardware.
3. **The dataset fits in memory.** The distributed table is about 110 MB
   across both workers. There is no I/O bottleneck for parallelism to hide;
   the single-node buffer cache already answers Q1 in 12 ms.

The honest conclusion is that **Citus is not a faster single-node PostgreSQL
for this workload**; it is a way to scale beyond one node. It would win when
(a) the table is larger than one machine's memory/disk, (b) more workers run
on separate hosts, or (c) the query filters on the distribution column — for
example distributing `loan` by `branch_id` for branch-scoped reports, or by
`borrowed_on` for time-window queries, so Citus can prune to one or a few
shards. Choosing `loan_id` here prioritises even shard sizes and point
lookups over Q1 pruning, which is exactly the trade-off the measurements show.

### 9.4 Caveats

- The bonus runs with `shard_replication_factor = 1`: there is no standby
  copy and no failover test. It demonstrates distribution, not high
  availability.
- Trust authentication (`POSTGRES_HOST_AUTH_METHOD: trust`) is enabled **only**
  inside the isolated Citus containers, because `citus_add_node` must connect
  from the coordinator to the workers. Components A and B keep their original
  password authentication.
- All three Citus nodes share one Docker Desktop VM, so worker "parallelism"
  consumes the same physical resources. Absolute times vary by 10–20 % between
  runs, as in §7.2.
- These numbers are **not** mixed into the Component C baseline/after table:
  the Citus table is a separately built 1,000,000-row table, and its indexed
  plan uses a `Bitmap Heap Scan` rather than Component C's `Index Only Scan`,
  so cross-table millisecond comparisons would not be like-for-like. The
  controlled comparison is the one inside the bonus — same Citus coordinator,
  same table, same query, before/after index and before/after distribution.

### 9.5 Reproducing and stopping the bonus

```bash
# from library-network/
docker compose --profile citus up -d
bash postgres/performance/citus/run_citus.sh

# keep the bonus data for inspection
docker compose --profile citus stop

# remove the bonus stack and its volumes
docker compose --profile citus down -v
```

| File | Content |
|---|---|
| `postgres/performance/citus/00_cluster.sql` | extension + coordinator/worker registration |
| `postgres/performance/citus/01_build_local.sql` | local 1,000,000-loan table |
| `postgres/performance/citus/02_measure_local.sql` | Q1 before/after index, single node |
| `postgres/performance/citus/03_distribute.sql` | `create_distributed_table`, 8 shards |
| `postgres/performance/citus/04_measure_distributed.sql` | Q1 before/after index, distributed |
| `postgres/performance/citus/05_status.sql` | cluster, shard placement, row count |
| `postgres/performance/citus/run_citus.sh` | runs the whole bonus pipeline |
| `postgres/performance/citus/outputs/` | captured output from a real run |

The scripts are idempotent: `01_build_local.sql` drops and rebuilds the
bonus table, and `03_distribute.sql` can re-distribute it. The bonus stack is
independent of the A/B containers, so it can be left running or removed
without affecting the main project.

---

## 10. Component C requirement checklist

| PDF requirement | Status | Evidence |
|---|:---:|---|
| Realistic data volume loaded | **Met** | 1,000,000 loans + 1,000,000 audit rows, 328 MB database; `01_generate_volume.sql`, `outputs/01_volume_load.txt` |
| Three queries measured with `EXPLAIN (ANALYZE, BUFFERS)` before tuning | **Met** | Q1/Q2/Q3 in `02_measure_before.sql`; full plans in `outputs/02_measure_before.txt` |
| Correct indexes added, including a GIN index | **Met** | 3 B-trees + 1 partial B-tree + 1 GIN on `title(subjects)`; `03_indexes.sql` |
| Re-measured and before/after reported | **Met** | §6 table: 13.2×, 762×, 351×; `outputs/04_measure_after.txt` |
| One index trade-off discussed | **Met** | §7: 21.2 MiB storage and 11–14 µs/row write cost, plus partial-index and GIN notes |
| Code rebuilds from `down -v` / `up` with README | **Met** | `README.md` §2, §6 and §7; volume, index and Citus scripts are idempotent |
| Bonus: Citus distribution | **Met (bonus)** | §9: `library.loan` distributed by `loan_id` into 8 shards on 2 workers; Q1 single-node 32.061 → 12.307 ms, distributed 36.729 → 13.278 ms; `postgres/performance/citus/` |

---

## 11. Reflection

The surprising result is Q2: a `LIMIT 50` on a 1,000,000-row table cost
**811 ms** before tuning because the plan sorted the whole returned history.
The index did not just make the scan faster; it changed the algorithm from
"sort everything, keep 50" to "walk backwards, stop after 50". That is the
clearest illustration in this project of why the plan matters more than the
raw index count.

Two limitations should be stated rather than hidden. First, the numbers are
warm-cache numbers from a single Docker Desktop VM; the direction and the plan
shapes are stable, but absolute milliseconds vary by 10–20 % between runs (the
write benchmark shows this explicitly). Second, the GIN demonstration uses a
precise curated subject. With only 10,000 titles and eight broad generated
tags, a common tag can match a large fraction of the catalogue, and at that
selectivity a sequential scan is legitimately cheaper; GIN pays off for the
precise facets a real catalogue search uses, and at catalogue scale (100k+
works) it keeps that path flat.

What I would do next: partition `loan` by `borrowed_on` month, keep the
`borrowed_on` and `returned_on` indexes per partition, and archive old
partitions — this would reduce the index footprint while preserving the read
paths. I would also measure with `pg_prewarm` and a fixed checkpoint schedule
to tighten the write-cost confidence interval. Neither is needed to meet
Component C, and both would go beyond what the course lab provides.

---

### Sources

PostgreSQL 18 documentation (`EXPLAIN`, `CREATE INDEX`, GIN and partial
indexes, planner statistics), the UEF11 Chapter 7 material, and the project's
own Component A schema and seed scripts. No third-party code or external
dataset was used.
