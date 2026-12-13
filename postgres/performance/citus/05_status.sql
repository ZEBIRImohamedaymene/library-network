-- ============================================================================
-- Library Network — Component C bonus (Citus distribution)
-- 05_status.sql : cluster, shard and row-count evidence.
-- ============================================================================

\set ON_ERROR_STOP on
\pset pager off

\echo '=== Citus 05.1 Cluster membership ==='
SELECT nodename, nodeport, noderole, isactive
FROM pg_dist_node
ORDER BY nodename;

\echo '=== Citus 05.2 Distributed table metadata ==='
SELECT table_name::TEXT AS table_name,
       citus_table_type,
       distribution_column,
       shard_count,
       table_size
FROM citus_tables
WHERE table_name = 'library.loan'::regclass;

\echo '=== Citus 05.3 Shard placement across the two workers ==='
SELECT nodename, nodeport,
       count(*) AS shards,
       pg_size_pretty(sum(shard_size)) AS shard_bytes
FROM citus_shards
WHERE table_name = 'library.loan'::regclass
GROUP BY nodename, nodeport
ORDER BY nodename;

\echo '=== Citus 05.4 Row count through the coordinator ==='
SELECT count(*) AS loans FROM library.loan;

SELECT 'Citus status captured' AS status;
