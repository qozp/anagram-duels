#!/usr/bin/env bash
# Tests the schema on a throwaway local database. Needs Postgres 15 or newer and a
# superuser login (brew install postgresql@16). Never touches your Supabase project.
set -euo pipefail
cd "$(dirname "$0")/.."
db="anagram_duels_test_$$"
createdb "$db"
trap 'dropdb --force "$db"' EXIT
run() { psql -X -q -v ON_ERROR_STOP=1 -d "$db" "$@"; }

run -f tests/supabase_stub.sql
run -f schema.sql
run -f content.sql
run -f content.sql   # must be safe to run twice
run -f reset.sql     # must clear everything, so the schema can be installed again
run -f schema.sql
run -f content.sql
run -At -v rules_file="$PWD/../AnagramDuels/Resources/game_rules.json" -f tests/tests.sql

# The all-in-one file must work on a database that is already set up.
run -f setup.sql

# Two players finish at the same moment, many times. Every match must complete.
run -At <<'SQL'
insert into auth.users (id) values ('10000000-0000-0000-0000-000000000001'), ('10000000-0000-0000-0000-000000000002');
insert into private.matches (challenger_id, opponent_id, seed_word, letters, expires_at)
select '10000000-0000-0000-0000-000000000001', '10000000-0000-0000-0000-000000000002', 'amount', 'mtaoun', now() + interval '1 day'
  from generate_series(1, 40);
insert into private.rounds (match_id, user_id, deadline_at)
select m.id, u.id, now() + interval '1 hour' from private.matches m, public.profiles u
 where m.challenger_id = '10000000-0000-0000-0000-000000000001' and u.id in (m.challenger_id, m.opponent_id);
SQL
finish_all() {
    run -At -c "select format('select set_config(''request.jwt.claim.sub'', %L, false); select public.save_round(%L, ''{mount}'', true); select count(*) from public.list_matches();', user_id, id)
                  from private.rounds where user_id = '$1' order by match_id" | run -At >/dev/null
}
finish_all 10000000-0000-0000-0000-000000000001 & first=$!
finish_all 10000000-0000-0000-0000-000000000002 & second=$!
wait "$first"; wait "$second"
stuck=$(run -At -c "select count(*) from private.matches where challenger_id = '10000000-0000-0000-0000-000000000001' and status <> 'completed'")
[ "$stuck" = 0 ] || { echo "FAILED: $stuck matches stuck after a simultaneous finish"; exit 1; }
echo "simultaneous finish passed"
