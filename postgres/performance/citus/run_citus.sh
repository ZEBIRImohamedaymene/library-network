#!/usr/bin/env bash
# ============================================================================
# Library Network — Component C bonus (Citus distribution)
# run_citus.sh : reproduce the single-node vs distributed comparison.
#
#   docker compose --profile citus up -d
#   bash postgres/performance/citus/run_citus.sh
#
# The script rebuilds library.loan on the Citus coordinator as a normal local
# table, measures Q1, adds the borrowed_on B-tree, measures again, distributes
# the table over two workers, and repeats the same query with and without the
# index.  Every output file is produced by a real execution.
# ============================================================================

set -euo pipefail

cd "$(dirname "$0")/../../.."

COORD="${CITUS_COORDINATOR:-library-network-citus}"
WORKER1="${CITUS_WORKER1:-library-network-citus-worker-1}"
WORKER2="${CITUS_WORKER2:-library-network-citus-worker-2}"
DB_USER="${DB_USER:-student}"
DB_NAME="${DB_NAME:-advdb}"
OUT="postgres/performance/citus/outputs"

mkdir -p "$OUT"

run_file() {
    local sql_file="$1"
    local out_file="$2"
    echo ">>> ${sql_file} -> ${out_file}"
    docker exec -i "${COORD}" psql -U "${DB_USER}" -d "${DB_NAME}" \
        -X -v ON_ERROR_STOP=1 < "${sql_file}" > "${out_file}" 2>&1
}

echo "=================================================================="
echo " Component C bonus — Citus single-node vs distributed"
echo " coordinator: ${COORD}   database: ${DB_NAME}"
echo " started:     $(date -u '+%Y-%m-%d %H:%M:%S UTC')"
echo "=================================================================="

if ! docker ps --format '{{.Names}}' | grep -qx "${COORD}"; then
    echo "ERROR: ${COORD} is not running." >&2
    echo "Start the bonus stack with: docker compose --profile citus up -d" >&2
    exit 1
fi

# Wait for the coordinator and both workers to accept connections.
for container in "${COORD}" "${WORKER1}" "${WORKER2}"; do
    if ! docker ps --format '{{.Names}}' | grep -qx "${container}"; then
        echo "ERROR: ${container} is not running." >&2
        echo "Start the bonus stack with: docker compose --profile citus up -d" >&2
        exit 1
    fi
    ready=0
    for _ in $(seq 1 60); do
        if docker exec "${container}" pg_isready -U "${DB_USER}" -d "${DB_NAME}" >/dev/null 2>&1; then
            ready=1
            break
        fi
        sleep 2
    done
    if [ "${ready}" -ne 1 ]; then
        echo "ERROR: ${container} did not become ready." >&2
        exit 1
    fi
done

run_file postgres/performance/citus/00_cluster.sql "${OUT}/00_cluster.txt"
run_file postgres/performance/citus/01_build_local.sql "${OUT}/01_build_local.txt"
run_file postgres/performance/citus/02_measure_local.sql "${OUT}/02_measure_local.txt"
run_file postgres/performance/citus/03_distribute.sql "${OUT}/03_distribute.txt"
run_file postgres/performance/citus/04_measure_distributed.sql "${OUT}/04_measure_distributed.txt"
run_file postgres/performance/citus/05_status.sql "${OUT}/05_status.txt"

{
    echo "Citus bonus — execution times extracted from the captured plans"
    echo "generated: $(date -u '+%Y-%m-%d %H:%M:%S UTC')"
    echo
    echo "----- SINGLE-NODE (local table on the coordinator) -----"
    grep -E "^(===|--- run| Execution Time)" "${OUT}/02_measure_local.txt" || true
    echo
    echo "----- DISTRIBUTED (8 shards on 2 workers) -----"
    grep -E "^(===|--- run| Execution Time)" "${OUT}/04_measure_distributed.txt" || true
} > "${OUT}/06_timing_summary.txt"

echo "=================================================================="
echo " Done. Captured output is in ${OUT}/"
echo " Report: report/performance_results.md"
echo "=================================================================="
