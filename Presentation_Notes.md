# Library Network — Speaker Notes

These notes match `Library_Network_Presentation.pptx` slide by slide. Every figure comes from the project's own schema, seed scripts, verification logs or captured performance output. Suggested pace: about 20 minutes for the slides, then the 10-minute demo.

---

## Slide 1 — Title

Open with the one-sentence story: one library network, split by workload rather than by fashion. PostgreSQL is the transactional backbone, MongoDB is a catalogue read model, and Component C measures what the indexes and the Citus experiment actually do. Point to the anchors on the right — 5 branches, 14 base tables, 10,000 documents and 1,000,000 loans — then introduce the team.

## Slide 2 — The system in one slide

This is the roadmap. Components A, B and C are one system: the same work exists in both stores and both are seeded from the same deterministic rule. Preview the defence logic — model, transaction safety, NoSQL justification, plan-level tuning, and an honest Citus result. Point to the four evidence folders so the jury knows nothing on the slides is hand-waved.

## Slide 3 — Domain and data volume

Describe the domain in one breath: branches, titles, copies, members and events. The key shape is many events over few entities — 56,000 loans point at only 2,000 members and 30,000 copies. The two workloads are genuinely different: borrowing is short, write-heavy and needs ACID; catalogue browsing is read-heavy and page-shaped. That split is what justifies polyglot persistence.

## Slide 4 — Architecture: one system, two stores

Walk the diagram left to right. The application writes through PostgreSQL; MongoDB is a derived read model, not a second source of truth. The link is explicit: `sqlTitleId = title.title_id`, `workKey = LIB-T-00016`, and `holdings.lastSynced` marks the snapshot. Say clearly that the arrow is one-way and not automatically synchronised in this project; a production refresh would be scheduled or event-driven.

## Slide 5 — Schema map: 14 tables in four clusters

Use the map as the schema tour, not a full ERD. Left to right: bibliographic reference data, physical holdings and people, circulation events, then the audit pair. Each cluster owns a business fact — `title_author` resolves the author M:N, `edition` holds per-format facts, `copy` is the physical unit with its own barcode, and `loan` is written on every borrow. All 45 PK/FK/CHECK/UNIQUE constraints are real and verified.

## Slide 6 — 3NF and constraints that do real work

Do not recite 3NF theory; show it through placement. Edition facts live with editions, copy facts with copies, and the author M:N is factored into `title_author`. Constraints are not decoration: verification A5 deliberately tried an invalid barcode and a duplicate branch name and both were rejected. Mention the partial unique index on `loan(copy_id)` for open loans; it returns on slide 9.

## Slide 7 — Object-relational features where they fit

`address_t` is a value object shared by branch and member; `subjects TEXT[]` is a small set read as a whole; inheritance is used only for audit because audit rows have no global business key and nothing references them by FK. Defend the exclusion: PostgreSQL does not inherit a parent primary key, `SELECT *` from a parent includes child rows, and copy identity must remain one exact row for the loan FK.

## Slide 8 — PL/pgSQL: five functions, three triggers, one procedure

Pick two routines and explain the real work. `borrow_copy` is the critical one and gets its own slide. `return_copy` locks the loan, stamps `returned_on`, frees the copy and computes a late fine. The audit trigger writes one inherited `loan_event` row per loan event, the guard refuses to free a copy with an open loan, and `nightly_batch()` is the procedure where transaction control belongs to the caller. Observed: 3,271 overdue, 0 fines, stats refreshed.

## Slide 9 — The critical operation: borrowing one copy

Name the anomaly first: double checkout / lost update under plain READ COMMITTED. Walk the protocol: lock member, validate status and quota, lock copy, conditional update, insert loan. The partial unique index is the final backstop. The captured log shows session A borrowing loan 56003, session B failing with `Copy 6 is not available (status on_loan)`, and exactly one open loan for copy 6. Lock order is always member → copy, so no deadlock cycle forms.

## Slide 10 — Views, materialized view and the nightly batch

Distinguish the live views from the materialized one. `vw_available_copies` is the public shelf with 24,000 rows in the seed. `vw_member_loans` is a staff view with a derived overdue flag, deliberately not granted to readers because a view runs with its owner's rights. `mv_branch_stats` is the reporting snapshot: five identical branch rows in the deterministic seed (6,000 copies, 4,800 available, 400 members, 1,200 open loans). Freshness is only as good as the last explicit refresh.

## Slide 11 — Security: roles, grants and row-level security

Explain least privilege. The librarian reads everything but may modify only operational tables; member data is not writable at the desk. The reader gets the catalogue plus member and loan, narrowed by RLS to `current_setting('app.member_id')` — the observed session sees exactly 1 member and 28 loans. Emphasise `REVOKE ALL ... FROM PUBLIC` before any grant. Also mention the view-owner caveat: `vw_member_loans` stays ungranted to readers because it would bypass RLS.

## Slide 12 — MongoDB: one document = one catalogue page

Read the document as a page a reader would see: description, authors, editions, subject facets, branch holdings and reviews. The design rule is aggregate boundary — these sub-objects are always fetched with the work and have no independent lifecycle in this workload. The link fields are essential: `_id` and `sqlTitleId` both equal 16, and `workKey` is stable. Say what is absent: members, loans and fines stay in PostgreSQL, and holdings are a snapshot.

## Slide 13 — MongoDB indexes match the access pattern

Do not list all seven as equal. The two workhorses are `subjects.label` for facets and the compound `holdings.branches` index for “available at this branch”; both are multikey, indexing each array element. The text index supports relevance-ranked search. The unique `workKey` index is not mainly a query accelerator — it protects the reconciliation contract with PostgreSQL.

## Slide 14 — Five queries into the document model

Use Q1 as the representative query: a facet on `subjects.label` plus a nested `$elemMatch` on `holdings.branches`, with `$filter` returning only branch 1. Q2 shows relevance search, Q3 reaches into the author subdocument, Q4 into editions, Q5 into reviews. The point is not that SQL cannot express the filters; the page comes back assembled in one read, with no seven-way join and no application-side stitching.

## Slide 15 — Aggregation and one atomic write

Q6 is the only write and is deliberately conditional: the filter requires `availableCopies > 0` at branch 1, `arrayFilters` selects that branch element, and `$inc` decrements the element and the total. Captured output: matched 1, modified 1, total 3 → 2, branch 1 1 → 0; the script restores it. Q7 rolls up holdings per branch and matches the 6,000/4,800 snapshot. Q8 averages embedded reviews by subject; Q9 ranks by the stored demand metric, led by demand 62.

## Slide 16 — Why MongoDB here — and what it costs

This is the key Component B defence. Do not say MongoDB is faster in general. Say: for a catalogue page with a bounded but variable set of sub-objects, read far more often than written, with no cross-work transaction, one indexed document read fits better than a seven-way join. Then state the loss: duplicated branch names and reviews, and a holdings snapshot that can lag the loan ledger. PostgreSQL would still be correct; the argument is the read path.

## Slide 17 — Component C: a volume that makes indexes matter

Explain the method before the numbers. The seed has 56,000 loans, but that is too small for a convincing index study. The generator is deterministic, inserts through the normal table and therefore fires the audit trigger, so `loan_event` also reaches one million. Component C indexes were dropped for the baseline, the table was vacuumed and analysed, and the warm second run is reported in both states. Only indexes and rows changed; no server setting was tuned.

## Slide 18 — Baseline: three seq scans, three different pains

Name the pain in each plan rather than reading the whole `EXPLAIN`. Q1 reads 1,000,000 rows to keep 9,053 — selective predicate, full scan — 49.095 ms. Q2 still costs 811.502 ms for `LIMIT 50` because it sorts almost the entire returned history first. Q3 scans one million loans to find 99 loans for one title — 149.059 ms. The buffer counts confirm the heap was really read.

## Slide 19 — The indexes: one per access path

Explain why each type fits. Q1 filters a contiguous timestamp range and needs only `borrowed_on`, so a B-tree can be index-only. Q2 filters one status and orders by `returned_on`; the partial index encodes that predicate and supplies the order, so `LIMIT 50` stops early. Q3 is array containment, and only GIN handles `@>` efficiently. The two support B-trees are easy to forget: without them the planner finds the title with GIN but then scans 30,000 copies and 1,000,000 loans.

## Slide 20 — After tuning: same rows, different algorithms

Lead with the algorithmic change, not the multiplier. Q1 becomes an Index Only Scan with zero heap fetches: 3.709 ms (13.2×). Q2 walks backwards and stops after 50 index entries: 1.065 ms (762×). Q3 becomes 1 title → 3 copies → 99 loans: 0.425 ms (351×). Confirm that result cardinalities are unchanged — 7 daily counts, 50 loans, 1 title with 99 loans — so this is a path improvement, not a different query.

## Slide 21 — The price of speed: storage and writes

This is the required trade-off. The five Component C indexes total 21,752 kB ≈ 21.2 MiB; `loan` becomes 134 MB for an 80 MB heap. On the real insert path, with the audit trigger and foreign keys, adding the three loan indexes costs about 282 ms per 20,000 rows, +25.4%, roughly 14 µs/row. Isolated from the trigger, the B-trees add about 1.10 s per 100,000 rows, +85%, about 11 µs/row. The partial index barely saves space here; its value is ordering. For an append-only high-write stream, the same B-trees would be a poor choice.

## Slide 22 — Citus bonus: distribute the hot table

Present the bonus as an experiment, not a win. One coordinator plus two workers in an opt-in compose profile; `library.loan` is distributed by `loan_id` into 8 hash shards, 4 per worker, about 55 MB each. The same Q1 is measured in four states: 32.061 ms local unindexed, 12.307 ms local indexed, 13.278 ms distributed indexed, 36.729 ms distributed unindexed. The index helps 2.6× and 2.8×, but distribution is 7.9% slower indexed and 14.6% slower unindexed. There is no shard pruning because Q1 filters `borrowed_on`, not `loan_id`; all eight tasks run, and the coordinator spends about 11 ms to manage a 2.371 ms worker task and return 896 bytes. Citus scales beyond one node; it is not a faster single node here.

## Slide 23 — What we would change next

Use this slide to show judgement. The catalogue snapshot is the main compromise: one read is excellent, but availability can lag. The Citus experiment taught us that a distribution column must match the pruning predicate. The index study is read-optimised; the next step is monthly partitioning and archiving. On security, the `app.member_id` session contract and the view-owner caveat need documentation, and clients need a retry rule for aborted transactions. End with the biggest lesson: integrity in PostgreSQL, shape in MongoDB, explicit consistency boundary, and read the plan.

## Slide 24 — Requirement checklist — core lines met

Do not read the whole table. Say that column one is the brief, column two is where it lives, and column three is the captured evidence. If time is short, highlight three rows: the transaction-safe borrow, the native MongoDB model with nine operations, and the GIN index behind the 762× Q2 result. Remind the jury that the Citus bonus is a separate opt-in profile, so the normal rebuild is unchanged. All verification writes roll back.

## Slide 25 — Live demo and close

Close by running the demo in this order: clean rebuild, A verification, the two-session race, MongoDB operations, then Q2 before/after and Citus status if time remains. The two-session race is the most persuasive single moment. The handoff line maps each member to a first area, but every member should be ready to answer on all three components. Then stop talking and invite questions. Keep the evidence paths visible.
