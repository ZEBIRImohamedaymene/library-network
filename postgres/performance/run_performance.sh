#!/usr/bin/env bash
# ============================================================================
# Library Network — Component C (performance & tuning)
# run_performance.sh : reproduce the whole tuning study from the project root.
#
#   bash postgres/performance/run_performance.sh
#
# Sequence:
#   1. record the environment
#   2. load the realistic event volume (idempotent; ~1,000,000 loans)
#   3. drop the Component C indexes, capture the untuned baseline
#   4. create the indexes
#   5. re-run the same queries
#   6. capture index sizes and the write-cost benchmark
#
# Every file in outputs/ is produced by a real execution; nothing is
# hand-written.  The container and credentials are the course-lab defaults.
# ============================================================================

set -euo pipefail

cd "$(dirname "$0")/../.."

CONTAINER="${CONTAINER:-library-network-postgres}"
DB_USER="${DB_USER:-student}"
DB_NAME="${DB_NAME:-advdb}"
OUT="postgres/performance/outputs"

mkdir -p "$OUT"

run_file() {
    local sql_file="$1"
    local out_file="$2"
    echo ">>> ${sql_file} -> ${out_file}"
    docker exec -i "${CONTAINER}" psql -U "${DB_USER}" -d "${DB_NAME}" \
        -X -v ON_ERROR_STOP=1 < "${sql_file}" > "${out_file}" 2>&1
}

echo "=================================================================="
echo " Component C — performance & tuning study"
echo " container: ${CONTAINER}   database: ${DB_NAME}"
echo " started:   $(date -u '+%Y-%m-%d %H:%M:%S UTC')"
echo "=================================================================="

# Refuse to run against a container that is not healthy.
if ! docker exec "${CONTAINER}" pg_isready -U "${DB_USER}" -d "${DB_NAME}" >/dev/null; then
    echo "ERROR: ${CONTAINER} is not ready. Start it with: docker compose up -d" >&2
    exit 1
fi

# 0. Environment ------------------------------------------------------------
run_file postgres/performance/00_environment.sql "${OUT}/00_environment.txt"

# 1. Volume ----------------------------------------------------------------
run_file postgres/performance/01_generate_volume.sql "${OUT}/01_volume_load.txt"

# 2. Baseline (no Component C indexes) -------------------------------------
run_file postgres/performance/02_measure_before.sql "${OUT}/02_measure_before.txt"

# 3. Tuned indexes ---------------------------------------------------------
run_file postgres/performance/03_indexes.sql "${OUT}/03_indexes.txt"

# 4. Same queries after tuning --------------------------------------------
run_file postgres/performance/04_measure_after.sql "${OUT}/04_measure_after.txt"

# 5. Storage / usage trade-off -------------------------------------------
run_file postgres/performance/05_index_sizes.sql "${OUT}/05_index_sizes.txt"

# 6. Write-cost trade-off (leaves the database tuned) ----------------------
run_file postgres/performance/06_write_cost.sql "${OUT}/06_write_cost.txt"

# 7. Convenience summary ---------------------------------------------------
{
    echo "Component C — execution times extracted from the captured plans"
    echo "generated: $(date -u '+%Y-%m-%d %H:%M:%S UTC')"
    echo
    echo "----- BEFORE (no Component C indexes) -----"
    grep -E "^(=== C2|--- Q| Execution Time)" "${OUT}/02_measure_before.txt" || true
    echo
    echo "----- AFTER (tuned) -----"
    grep -E "^(=== C4|--- Q| Execution Time)" "${OUT}/04_measure_after.txt" || true
    echo
    echo "----- WRITE COST (20,000-row rolled-back inserts) -----"
    grep -E "^(=== C6| Execution Time)" "${OUT}/06_write_cost.txt" || true
} > "${OUT}/07_timing_summary.txt"

echo "=================================================================="
echo " Done. Captured output is in ${OUT}/"
echo " Report: report/performance_results.md"
echo "=================================================================="
