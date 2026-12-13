-- ============================================================================
-- Library Network — Component C bonus (Citus distribution)
-- 03_distribute.sql : convert the hot table into a distributed table.
--
-- library.loan is hash-distributed by loan_id over 8 shards, spread across
-- the two workers (4 shards each).  The data and the borrowed_on B-tree are
-- moved with the table, so the distributed query uses the same index.
-- ============================================================================

\set ON_ERROR_STOP on
\pset pager off
\timing on

\echo '=== Citus 03.1 Distribute library.loan by loan_id ==='
SET citus.shard_count = 8;
SET citus.shard_replication_factor = 1;

SELECT create_distributed_table('library.loan', 'loan_id');

-- The original local heap is no longer visible to queries after the move;
-- truncate it so the coordinator does not keep a second copy on disk.
SELECT truncate_local_data_after_distributing_table('library.loan');

ANALYZE library.loan;

\echo '=== Citus 03.2 Distributed table metadata ==='
SELECT table_name::TEXT AS table_name,
       citus_table_type,
       distribution_column,
       shard_count,
       table_size
FROM citus_tables
WHERE table_name = 'library.loan'::regclass;

SELECT 'library.loan is distributed' AS status;
