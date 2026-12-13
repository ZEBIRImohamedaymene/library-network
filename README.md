# Library Network — Advanced Databases Capstone (Components A, B & C)

**Scope:** Component A (PostgreSQL object-relational core), Component B
(MongoDB catalogue) and Component C (performance & tuning study). The slide
deck is **intentionally not included**, as requested.

The project runs on the exact engines of the official course lab —
`postgres:18` and `mongo:8` — with the same credentials. The original
`../advdb-lab` directory is **not modified**. This folder contains its own
compose file only so that a clean `docker compose down -v && docker compose up -d`
rebuilds this project on its own.

## 1. Directory structure

```
library-network/
├── docker-compose.yml              # postgres:18 + mongo:8 (lab versions)
├── postgres/
│   ├── initdb/                     # auto-run on first PostgreSQL start
│   │   ├── 01_schema.sql           # 12 3NF tables, types, inheritance
│   │   ├── 02_logic.sql            # functions, triggers, procedure
│   │   ├── 03_views_security.sql   # views, matview, roles, RLS
│   │   └── 04_seed.sql             # reference rows + generated volume
│   ├── verify/
│   │   ├── 01_verify.sql           # executable requirement checklist
│   │   ├── 02_concurrency_demo.sh  # two-session double-checkout test
│   │   └── outputs/                # captured output from a real run
│   └── performance/                # Component C — opt-in after a clean up
│       ├── run_performance.sh      # runs the whole study in order
│       ├── 00_environment.sql      # engine, settings, row counts
│       ├── 01_generate_volume.sql  # scale loan to 1,000,000 rows (idempotent)
│       ├── 02_measure_before.sql   # Q1–Q3 with EXPLAIN (ANALYZE, BUFFERS)
│       ├── 03_indexes.sql          # B-tree, partial B-tree and GIN indexes
│       ├── 04_measure_after.sql    # the same three queries, tuned
│       ├── 05_index_sizes.sql      # storage cost of every index
│       ├── 06_write_cost.sql       # real and isolated write-cost benchmarks
│       └── outputs/                # captured output from a real run
├── mongo/
│   ├── initdb/01_catalog.js        # native catalogue + indexes, auto-run
│   └── queries/01_catalog_queries.js
├── docs/verification/              # captured real output (no invented results)
├── report/
│   ├── REPORT.md                   # written report (Components A & B)
│   └── performance_results.md      # Component C study: plans, timings, trade-offs
└── README.md
```

## 2. Clean rebuild

From this folder (`library-network/`):

```bash
docker compose down -v
docker compose up -d
docker compose ps
```

Both containers report healthy/running. PostgreSQL loads the four `.sql`
files in lexicographic order; MongoDB loads `01_catalog.js`. On slow machines
allow 30–60 s before running verification.

> If the official lab is running at the same time, stop it first: both use the
> standard host ports 5432 and 27017. No port or version was changed here.

## 3. Connect

```bash
docker exec -it library-network-postgres psql -U student -d advdb
docker exec -it library-network-mongo   mongosh -u student -p student
```

Credentials (identical to the lab): PostgreSQL `student/student`, database
`advdb`; MongoDB root user `student/student`.

## 4. Verify Component A

```bash
docker exec -i library-network-postgres psql -U student -d advdb \
  < postgres/verify/01_verify.sql
```

The script prints one section per requirement and rolls back all of its
writes, so it can be run repeatedly.

Transaction-safety demonstration (two concurrent `psql` sessions):

```bash
bash postgres/verify/02_concurrency_demo.sh
```

Expected behaviour: session A locks copy 2, sleeps 4 s and borrows it;
session B blocks on the same copy and then fails with
`Copy 2 is not available (status on_loan)`. The final state shows exactly one
open loan for that copy.

## 5. Verify Component B

```bash
docker exec -i library-network-mongo mongosh -u student -p student \
  < mongo/queries/01_catalog_queries.js
```

The script prints nine labelled results (five find filters, one atomic update
and four aggregation pipelines). It restores the one availability value it
changes, so it is also repeatable.

## 6. Run Component C — performance & tuning

Component C is **opt-in**: a clean `docker compose up -d` still loads the
normal A/B seed (5 branches, 2,000 members, 10,000 titles, 30,000 copies,
56,000 loans). Nothing is tuned by default and no configuration value changes.
Run the whole study after the containers are healthy:

```bash
bash postgres/performance/run_performance.sh
```

The script is idempotent and performs, in order:

1. records the engine, settings and row counts;
2. scales `library.loan` to **1,000,000 rows** (and the audit child
   `loan_event` to the same size);
3. drops the Component C indexes and captures the baseline
   `EXPLAIN (ANALYZE, BUFFERS)` plans for Q1–Q3;
4. creates three B-trees, one partial B-tree and one GIN index;
5. re-runs the same three queries and measures index sizes;
6. runs the write-cost benchmarks and leaves the tuned state in place.

Captured output lands in `postgres/performance/outputs/`, and the written
study with the before/after table and the trade-off discussion is
`report/performance_results.md`.

> The volume generator is meant for the performance study only. To return to
> the A/B baseline data, rebuild with `docker compose down -v && docker compose up -d`.

## 7. How the two databases relate

PostgreSQL is the transactional backbone: branches, members, titles, copies,
loans, reservations and fines live there with full ACID guarantees.
MongoDB holds a **catalogue read model**: one document per work, with authors,
editions, subject tags, per-branch holdings and reviews embedded. Each
document carries `sqlTitleId` and a stable `workKey` back to
`library.title.title_id` / `isbn13`. Both stores are seeded from the same
deterministic generator, so work 1 is the same book in both systems; only the
shape and the query workload differ. The MongoDB `holdings` snapshot is
derived from the same copy-numbering rule as PostgreSQL (three copies per
title, open loans on copy ids with `id % 25 IN (0,1,2,3,4)`).

## 8. Deliverables map

| PDF requirement | Where |
|---|---|
| ≥ 6 tables in 3NF, PK/FK/CHECK/UNIQUE | `postgres/initdb/01_schema.sql` |
| Composite type, array, inheritance | `01_schema.sql`, report §3.4 |
| ≥ 2 functions, 1 trigger, 1 procedure | `postgres/initdb/02_logic.sql` |
| Transaction-safe critical operation | `library.borrow_copy()` in `02_logic.sql`, demo script |
| View + materialized view | `postgres/initdb/03_views_security.sql` |
| 3 roles, GRANT/REVOKE, RLS | `03_views_security.sql` |
| Native MongoDB model + ≥ 5 queries + aggregation | `mongo/initdb/01_catalog.js`, `mongo/queries/01_catalog_queries.js` |
| Justification of MongoDB choice | `report/REPORT.md` §4 |
| Realistic volume for the performance study | `postgres/performance/01_generate_volume.sql`, `outputs/01_volume_load.txt` |
| Three queries measured with `EXPLAIN (ANALYZE, BUFFERS)` before tuning | `postgres/performance/02_measure_before.sql`, `outputs/02_measure_before.txt` |
| Correct indexes incl. GIN, re-measured with before/after report | `postgres/performance/03_indexes.sql`, `04_measure_after.sql`, `report/performance_results.md` §6 |
| Index trade-off discussed (storage + write cost) | `postgres/performance/05_index_sizes.sql`, `06_write_cost.sql`, `report/performance_results.md` §7 |
| Final checklist | `report/REPORT.md` §6, `report/performance_results.md` §9 |
