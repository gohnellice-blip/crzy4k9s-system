#!/bin/sh
# Builds a throwaway local database, applies every migration in order, then runs the tests.
# Usage (on a machine with Postgres 15+): sh tests/run_tests.sh
# Prints every PASS/FAIL, any SQL error inside a test file (those used to be hidden and silently
# skipped the rest of that file), and a summary. Exits 1 if anything failed or errored.
set -e
DIR=$(cd "$(dirname "$0")/.." && pwd)
DB=${TEST_DB:-crzy4k9s_test}
OUT=$(mktemp)
psql -q -c "drop database if exists $DB" -c "create database $DB" postgres
psql -q -v ON_ERROR_STOP=1 -d "$DB" -f "$DIR/tests/supabase_shim.sql"
for f in "$DIR"/supabase/migrations/*.sql; do
  psql -q -v ON_ERROR_STOP=1 -d "$DB" -f "$f"
done
for t in "$DIR"/tests/*_test.sql; do
  psql -q -d "$DB" -f "$t" 2>&1 | sed -n -e 's/.*NOTICE:  \(PASS .*\)/\1/p' -e 's/.*NOTICE:  \(FAIL .*\)/\1/p' \
    -e "s|.*ERROR: *\(.*\)|ERROR in $(basename "$t"): \1|p" | tee -a "$OUT"
done
pass=$(grep -c '^PASS ' "$OUT" || true); fail=$(grep -c '^FAIL ' "$OUT" || true); err=$(grep -c '^ERROR in ' "$OUT" || true)
rm -f "$OUT"
echo "SUMMARY: $pass passed, $fail failed, $err errors"
[ "$fail" = 0 ] && [ "$err" = 0 ]
