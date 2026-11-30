# Library Network Presentation — Speaker Notes

These notes match `Library_Network_Presentation.pptx` slide by slide. All technical claims are taken from files in this repository; no screenshots or team-member names were found in the project.

## Slide 1 — Title
Say: “This is the Library Network polyglot database project for Advanced Databases. It covers Component A, the PostgreSQL object-relational core, and Component B, the MongoDB catalogue. The repository does not contain team names, so add them to the cover before the defense.”

## Slide 2 — Project overview and objectives
Say: “We modelled one library network with five branches and then split it by workload. PostgreSQL holds the transactional facts; MongoDB serves a catalogue read model. The objective was not to use two databases for novelty, but to put each workload in the engine that fits it.” Mention the verified volumes shown on the slide.

## Slide 3 — Why this domain
Say: “The domain is convincing because the two workloads are obvious. Borrowing and returning need strict ACID behaviour, while browsing a catalogue page needs a complete work description in one read. The 56,000 loans over only 2,000 members and 30,000 copies also follow the course guidance about many events referencing few entities.”

## Slide 4 — Architecture and technologies
Walk through the diagram from client to both stores: “PostgreSQL 18 is database `advdb`, schema `library`; MongoDB 8 is `library_catalog`. The link is `sqlTitleId` / `workKey`, and both stores were seeded deterministically. We kept the official lab versions, credentials and ports.”

## Slide 5 — PostgreSQL schema and relationships
Say: “There are 14 base tables: 12 business tables and the 2 audit-inheritance tables. The important relationships are branch to copy/member, title to edition/copy, the many-to-many author link, and loan with its audit events. The verification output counted 45 constraints.”

## Slide 6 — 3NF, constraints and data types
Say: “The schema is in 3NF because edition and copy facts stay in their own tables and the author relationship is factored into `title_author`. Constraints are real: the verify script rejected an invalid barcode and a duplicate branch name. Composite addresses and the `TEXT[]` collections are deliberate object-relational choices.”

## Slide 7 — Object-relational features
Say: “We used inheritance only for the audit stream. All 56,000 audit rows physically reside in `loan_event`, but are visible through `event_log`. We deliberately did not inherit `copy` or `member`, because PostgreSQL does not inherit parent primary keys and `SELECT` from a parent includes children, which would weaken foreign-key identity.”

## Slide 8 — Functions, triggers and procedure
Say: “There are five functions, three triggers and one procedure. The functions return derived business values or perform borrow/return; the triggers audit loans, protect copy status and normalize email. The procedure handles batch work: overdue loans, late fines once, and materialized-view refresh.”

## Slide 9 — Transaction-safe borrowing
Name the anomaly first: “double checkout or lost update under READ COMMITTED.” Then explain the five steps: lock member, validate quota, lock copy, conditional update, insert loan. Show the captured concurrency output: session A borrowed loan id 56003, session B failed with `Copy 6 is not available`, and exactly one open loan remained. The report text names loan 56002 and the A6 output names 56004; quote the captured live log and disclose the conflict.

## Slide 10 — Views, security and batch
Say: “We provide two live views and one materialized view. `mv_branch_stats` is refreshed by `nightly_batch()` and shows 24,000 available shelf rows and five identical branch snapshots (6,000 copies, 4,800 available, 400 members, 1,200 open loans) in the seed. Three roles are created, PUBLIC privileges are revoked, and RLS lets a reader see only their own member row and 28 loans.”

## Slide 11 — MongoDB document model
Say: “A catalogue page is stored as one document. Authors, editions, subjects, branch holdings and reviews are embedded because they are read with the work. Loans, members and fines are intentionally not copied; MongoDB availability is a snapshot marked by `lastSynced`.”

## Slide 12 — MongoDB indexes
Say: “The seed creates 10,000 documents and seven indexes including `_id_`. The text index supports relevance-ranked search, and the multikey indexes on `subjects.label` and `holdings.branches` support the dominant facet and availability predicates. The unique `workKey` index protects the stable link.”

## Slide 13 — Queries and the atomic write
Say: “Q1 to Q5 show direct queries into embedded arrays and subdocuments. Q6 is the only write: it uses `arrayFilters` to decrement the branch-1 availability counter, prints the before/after document, then restores it. This makes the verification script repeatable.”

## Slide 14 — Aggregation pipelines
Say: “Four of the nine operations are aggregation pipelines. Q7 rolls holdings up by branch, Q8 averages embedded review ratings by subject, and Q9 ranks works by the computed demand field. Quote only the observed results: 6,000 titles held, 6,000 copies and 4,800 available per branch, and top demand 62.”

## Slide 15 — PostgreSQL vs MongoDB
This is the key defense slide: “PostgreSQL owns correctness and writes; MongoDB owns the read shape. The mapping table is the contract between them. We do not claim automatic synchronization; the next step would be a scheduled or change-event refresh.”

## Slide 16 — Docker environment
Say: “A single compose file starts `postgres:18` and `mongo:8` with the lab credentials. Init scripts are mounted read-only and run only when the volumes are empty, so `down -v` gives a clean rebuild. This avoids changing the original lab directory.”

## Slide 17 — Live demonstrations
Say: “If time permits, show the borrow race first; it is the clearest proof of transaction safety. The MongoDB atomic update is the clearest document demo because it visibly changes an embedded counter. Reader RLS is a quick third demo if the professor asks about security.”

## Slide 18 — Testing and evidence
Say: “Every result in this deck comes from a script or captured output file. The PostgreSQL verification script covers A1 to A10 and rolls back all writes. The Mongo script prints nine labelled results and ends with `Component B verification finished.` No image screenshots exist in the repository, so the deck uses real text outputs.”

## Slide 19 — Challenges and technical decisions
Say: “Each major choice has a reason: inheritance only for audit, a fixed lock order for borrowing, denormalization for one-read catalogue pages, and deterministic seeds for reproducibility. This shows we understood trade-offs rather than simply checking requirement boxes.”

## Slide 20 — Conclusion
Close with: “The main lesson is to keep integrity in PostgreSQL and shape in MongoDB. Transaction safety needs an explicit protocol and a database-level backstop. Document modelling improves the read path but creates a consistency boundary that must be stated honestly.” Then invite questions.
