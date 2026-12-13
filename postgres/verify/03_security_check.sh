#!/usr/bin/env bash
# ============================================================================
# Component A — Security & privilege enforcement check.
#
# Verifies that:
#   - lib_reader is blocked from modifying tables and reading staff views
#   - Row-Level Security isolates lib_reader to app.member_id
#   - lib_librarian is blocked from modifying reference/member tables,
#     while allowed to update operational tables (rolled back)
#
# Run from the library-network folder:
#   bash postgres/verify/03_security_check.sh
# ============================================================================
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

docker exec -i library-network-postgres \
  psql -U student -d advdb -v ON_ERROR_STOP=1 -q \
  < "$SCRIPT_DIR/03_security_check.sql"
