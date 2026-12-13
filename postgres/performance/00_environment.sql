-- ============================================================================
-- Library Network — Component C (performance & tuning)
-- 00_environment.sql : record the environment the measurements were taken in
-- ============================================================================

\pset pager off

\echo '=== C0. Engine and database ==='
SELECT version() AS postgres_version;
SELECT current_database() AS database, current_user AS run_as,
       now() AS captured_at;
SELECT pg_size_pretty(pg_database_size(current_database())) AS database_size;

\echo '=== C0. Relevant planner / memory settings (unchanged lab defaults) ==='
SELECT name, setting, unit
FROM pg_settings
WHERE name IN ('shared_buffers', 'work_mem', 'maintenance_work_mem',
               'effective_cache_size', 'random_page_cost',
               'max_parallel_workers_per_gather', 'default_statistics_target',
               'server_version', 'max_connections')
ORDER BY name;

\echo '=== C0. Row counts of the tables used by the study ==='
SELECT 'library.loan'       AS relation, count(*) AS rows FROM library.loan
UNION ALL SELECT 'library.loan_event', count(*) FROM library.loan_event
UNION ALL SELECT 'library.copy',       count(*) FROM library.copy
UNION ALL SELECT 'library.title',      count(*) FROM library.title
UNION ALL SELECT 'library.member',     count(*) FROM library.member
UNION ALL SELECT 'library.branch',     count(*) FROM library.branch
ORDER BY relation;

\echo '=== C0. Hardware visible to the PostgreSQL container ==='
SELECT pg_size_pretty(pg_size_bytes(current_setting('shared_buffers'))) AS shared_buffers;
