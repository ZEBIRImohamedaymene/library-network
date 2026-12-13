-- ============================================================================
-- Library Network — Component C (performance & tuning)
-- 05_index_sizes.sql : storage and usage trade-off material
-- ============================================================================

\set ON_ERROR_STOP on
\pset pager off

\echo '=== C5.1 Size of every index on the tuned tables ==='
SELECT c.relname AS index_name,
       pg_size_pretty(pg_relation_size(c.oid)) AS index_size,
       pg_size_pretty(pg_total_relation_size(t.oid)) AS table_total
FROM pg_class c
JOIN pg_index i        ON i.indexrelid = c.oid
JOIN pg_class t        ON t.oid = i.indrelid
JOIN pg_namespace n    ON n.oid = c.relnamespace
WHERE n.nspname = 'library'
  AND t.relname IN ('loan', 'copy', 'title')
ORDER BY t.relname, pg_relation_size(c.oid) DESC;

\echo '=== C5.2 Component C indexes compared with their table ==='
SELECT t.relname AS table_name,
       c.relname AS index_name,
       pg_size_pretty(pg_relation_size(c.oid)) AS index_size,
       round(100.0 * pg_relation_size(c.oid)
             / nullif(pg_relation_size(t.oid), 0), 1) AS pct_of_table
FROM pg_class c
JOIN pg_index i     ON i.indexrelid = c.oid
JOIN pg_class t     ON t.oid = i.indrelid
JOIN pg_namespace n ON n.oid = c.relnamespace
WHERE n.nspname = 'library'
  AND c.relname LIKE 'idx_perf_%'
ORDER BY pg_relation_size(c.oid) DESC;

\echo '=== C5.3 Index usage counters since the server started ==='
SELECT indexrelname AS index_name,
       idx_scan AS scans,
       pg_size_pretty(pg_relation_size(indexrelid)) AS size
FROM pg_stat_user_indexes
WHERE schemaname = 'library'
  AND indexrelname LIKE 'idx_perf_%'
ORDER BY idx_scan DESC;

\echo '=== C5.4 Main table footprint after indexing ==='
SELECT relname AS object,
       pg_size_pretty(pg_relation_size(c.oid)) AS heap_size,
       pg_size_pretty(pg_total_relation_size(c.oid)) AS total_with_indexes
FROM pg_class c
JOIN pg_namespace n ON n.oid = c.relnamespace
WHERE n.nspname = 'library'
  AND c.relname IN ('loan', 'loan_event', 'copy', 'title')
ORDER BY pg_total_relation_size(c.oid) DESC;
