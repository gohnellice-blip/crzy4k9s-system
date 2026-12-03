#!/bin/sh
# Builds a throwaway local database, applies every migration in order, then runs the tests.
# Usage (on a machine with Postgres 15+): sh tests/run_tests.sh
set -e
DIR=$(cd "$(dirname "$0")/.." && pwd)
DB=${TEST_DB:-crzy4k9s_test}
psql -q -c "drop database if exists $DB" -c "create database $DB" postgres
psql -q -v ON_ERROR_STOP=1 -d "$DB" -f "$DIR/tests/supabase_shim.sql"
for f in "$DIR"/supabase/migrations/*.sql; do
  psql -q -v ON_ERROR_STOP=1 -d "$DB" -f "$f"
done
for t in "$DIR"/tests/*_test.sql; do
  psql -q -d "$DB" -f "$t" 2>&1 | sed -n 's/.*NOTICE:  //p'
done
