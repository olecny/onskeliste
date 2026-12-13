#!/usr/bin/env bash
# Throwaway Postgres + local server + tests. Leave running with KEEP=1 to click around at http://localhost:8765
set -euo pipefail
export LC_ALL=en_US.UTF-8 LANG=en_US.UTF-8 PGOPTIONS="-c client_min_messages=warning"
cd "$(dirname "$0")/.."
PGBIN=/opt/homebrew/opt/postgresql@17/bin
TMP="$(mktemp -d /tmp/onske.XXXXXX)"; PORT=$((54000 + RANDOM % 900))
cleanup() { [ -n "${SRV:-}" ] && kill $SRV 2>/dev/null; "$PGBIN/pg_ctl" -D "$TMP/db" -m immediate stop >/dev/null 2>&1 || true; rm -rf "$TMP"; }
trap cleanup EXIT

"$PGBIN/initdb" -D "$TMP/db" -U postgres -A trust --locale=C -E UTF8 >/dev/null
"$PGBIN/pg_ctl" -D "$TMP/db" -o "-p $PORT -k $TMP -c listen_addresses=''" -l "$TMP/log" -w start >/dev/null || { cat "$TMP/log"; exit 1; }
PSQL=("$PGBIN/psql" -h "$TMP" -p "$PORT" -U postgres -d postgres -q)
"${PSQL[@]}" -v ON_ERROR_STOP=1 -f test/stub.sql >/dev/null
"${PSQL[@]}" -v ON_ERROR_STOP=1 -f supabase/onskeliste.sql >/dev/null
"${PSQL[@]}" -v ON_ERROR_STOP=1 -f supabase/onskeliste.sql >/dev/null && echo "PASS SQL runs cleanly twice"
"${PSQL[@]}" -c "update wish_settings set family_code = 'testkode'"
# The page's role must not reach the tables directly.
for t in wish_members wish_sessions wish_items wish_purchases wish_settings; do
  if "${PSQL[@]}" -c "set role anon; select * from $t" >/dev/null 2>&1; then echo "FAIL anon can read $t"; exit 1; fi
done
echo "PASS anon cannot read any table directly"
if "${PSQL[@]}" -c "set role anon; select wish__me(gen_random_uuid())" >/dev/null 2>&1; then echo "FAIL helper callable"; exit 1; fi
echo "PASS helpers not callable by anon"
python3 test/server.py "${PSQL[@]}" & SRV=$!
sleep 1
python3 test/api_test.py http://localhost:8765
if [ "${KEEP:-}" = 1 ]; then echo "Serving http://localhost:8765 (Ctrl+C to stop)"; wait $SRV; fi
