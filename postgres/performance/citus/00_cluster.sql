-- ============================================================================
-- Library Network — Component C bonus (Citus distribution)
-- 00_cluster.sql : create the extension and register the two workers.
--
-- Runs on the Citus coordinator (library-network-citus, port 5433).
-- Idempotent: re-running it only re-affirms the coordinator host and skips
-- workers that are already registered.
-- ============================================================================

\set ON_ERROR_STOP on
\pset pager off
\timing on

\echo '=== Citus 00.1 Ensure the extension exists on the coordinator ==='
CREATE EXTENSION IF NOT EXISTS citus;

-- Workers must know how to reach the coordinator; the compose service name
-- `citus` resolves on the shared library-network Docker network.
\echo '=== Citus 00.2 Register the coordinator hostname ==='
SELECT citus_set_coordinator_host('citus', 5432);

\echo '=== Citus 00.3 Register the two workers (skip if already present) ==='
DO $$
BEGIN
    IF NOT EXISTS (
        SELECT 1 FROM pg_dist_node
        WHERE nodename = 'citus-worker-1' AND nodeport = 5432
    ) THEN
        PERFORM citus_add_node('citus-worker-1', 5432);
    END IF;

    IF NOT EXISTS (
        SELECT 1 FROM pg_dist_node
        WHERE nodename = 'citus-worker-2' AND nodeport = 5432
    ) THEN
        PERFORM citus_add_node('citus-worker-2', 5432);
    END IF;
END;
$$;

\echo '=== Citus 00.4 Cluster membership ==='
SELECT nodename, nodeport, noderole, isactive
FROM pg_dist_node
ORDER BY nodename;

SELECT 'Citus cluster ready' AS status;
