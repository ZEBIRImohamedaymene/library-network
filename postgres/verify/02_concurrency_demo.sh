#!/usr/bin/env bash
# ============================================================================
# Component A — concurrency demonstration for library.borrow_copy().
#
# Two real psql sessions race for the same available copy.  Session A locks
# the copy first and holds the lock for four seconds; Session B must wait and
# then fail instead of creating a second loan.  This demonstrates that the
# double-checkout (lost update) anomaly is prevented by SELECT ... FOR UPDATE
# plus the conditional UPDATE / partial unique index.
#
# Run from the library-network folder:
#   bash postgres/verify/02_concurrency_demo.sh
# ============================================================================
set -uo pipefail

PSQL=(docker exec -i library-network-postgres psql -U student -d advdb -v ON_ERROR_STOP=1 -qAt)
OUT=postgres/verify/outputs
mkdir -p "$OUT"

# Restore a clean starting state for copy 6 / members 2 and 3.
printf '%s\n' \
  "DELETE FROM library.loan WHERE copy_id = 6 AND status = 'active';" \
  "UPDATE library.copy SET status = 'available' WHERE copy_id = 6;" \
  | "${PSQL[@]}" >/dev/null

{
  echo "BEGIN;"
  echo "SELECT 'A: locking copy 6 at ' || clock_timestamp();"
  echo "SELECT copy_id FROM library.copy WHERE copy_id = 6 FOR UPDATE;"
  echo "SELECT pg_sleep(4);"
  echo "SELECT 'A: borrowed, loan id = ' || library.borrow_copy(2, 6, 14);"
  echo "COMMIT;"
  echo "SELECT 'A: committed copy status = ' || status FROM library.copy WHERE copy_id = 6;"
} | "${PSQL[@]}" >"$OUT/concurrency_A.txt" 2>&1 &
A_PID=$!

sleep 1

{
  echo "BEGIN;"
  echo "SELECT 'B: attempting the same copy at ' || clock_timestamp();"
  echo "SELECT 'B: loan id = ' || library.borrow_copy(3, 6, 14);"
  echo "COMMIT;"
} | "${PSQL[@]}" >"$OUT/concurrency_B.txt" 2>&1 || true

wait "$A_PID"

echo "--- Session A ---"
cat "$OUT/concurrency_A.txt"
echo "--- Session B ---"
cat "$OUT/concurrency_B.txt"
echo "--- Final state ---"
printf '%s\n' \
  "SELECT 'open loans for copy 6 = ' || count(*) FROM library.loan WHERE copy_id = 6 AND status IN ('active','overdue');" \
  "SELECT 'copy 6 status = ' || status FROM library.copy WHERE copy_id = 6;" \
  | "${PSQL[@]}"

# Restore the seeded state so the demo can be repeated and other checks are stable.
printf '%s\n' \
  "DELETE FROM library.loan WHERE copy_id = 6 AND loan_id > 56000;" \
  "DELETE FROM library.loan_event WHERE loan_id > 56000;" \
  "UPDATE library.copy SET status = 'available' WHERE copy_id = 6;" \
  | "${PSQL[@]}" >/dev/null
echo "Cleanup: copy 6 restored to available."
