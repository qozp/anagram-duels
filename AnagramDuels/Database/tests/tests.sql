-- Run through run.sh. Every check raises an error if it fails.
\set ON_ERROR_STOP on
\set QUIET on
set client_min_messages = warning;

-- Test helpers ---------------------------------------------------------------
create schema t;
grant usage on schema t to public;
create function t.login(p uuid) returns void language sql as
$$ select set_config('request.jwt.claim.sub', p::text, false) $$;
create function t.eq(actual anyelement, expected anyelement, label text) returns void language plpgsql as $$
begin
    if actual is distinct from expected then
        raise exception 'FAILED: % (got %, wanted %)', label, actual, expected;
    end if;
end $$;
-- Passes only if the statement fails with this message (or SQLSTATE).
create function t.fails(statement text, expected text, label text) returns void language plpgsql as $$
begin
    begin
        execute statement;
    exception when others then
        if sqlerrm = expected or sqlstate = expected then return; end if;
        raise exception 'FAILED: % (wrong error: %)', label, sqlerrm;
    end;
    raise exception 'FAILED: % (no error)', label;
end $$;
-- Reads hidden data that players cannot see.
create function t.words(p_match uuid) returns text[] language sql security definer as $$
    select array_agg(d.word) from private.matches m
      join private.dictionary d on length(d.word) >= 3 and private.can_form(d.word, m.seed_word) where m.id = p_match $$;

insert into auth.users (id) values
    ('00000000-0000-0000-0000-00000000000a'), ('00000000-0000-0000-0000-00000000000b'),
    ('00000000-0000-0000-0000-00000000000c');
\set ann '''00000000-0000-0000-0000-00000000000a'''
\set bob '''00000000-0000-0000-0000-00000000000b'''
\set cat '''00000000-0000-0000-0000-00000000000c'''
\set gus '''00000000-0000-0000-0000-00000000000d'''

\echo 'content'
select t.eq((select count(*) from public.profiles), 3::bigint, 'signup creates profiles');
select t.eq((select score from private.score_words('listen', array['silent', 'LISTEN', 'silent', 'tin', 'zebra', 'tinnn', 'xq', 'i'])),
            3300, 'only real, makeable, distinct words score');
select t.eq((select words ->> 0 from private.score_words('listen', array['tin', 'silent'])),
            '{"word": "tin", "points": 300}', 'words keep the order they were found');
select t.eq(private.can_form('tee', 'listen'), false, 'letters cannot be reused');
select t.eq((select count(*) from generate_series(1, 200) where private.scramble('listen') in ('listen', 'silent', 'tinsel', 'enlist', 'inlets')),
            0::bigint, 'scramble never shows an answer');
select t.eq((select count(*) from private.seed_words where private.target_score(word) <= 0), 0::bigint, 'every seed has a target');

\echo 'access'
select t.eq((select string_agg(c.oid::regclass::text, ', ') from pg_class c
              where c.relkind = 'r' and not c.relrowsecurity
                and c.relnamespace in ('public'::regnamespace, 'private'::regnamespace)),
            null, 'every table has row level security');
set role authenticated;
select t.login(:ann);
select t.fails('select * from private.matches', '42501', 'game tables are hidden');
select t.fails('select private.scramble(''listen'')', '42501', 'private functions are hidden');
select t.fails('select * from public.claim_notifications(5)', '42501', 'push queue is service only');
select t.eq((select count(*) from public.profiles), 1::bigint, 'only own profile is readable');
update public.profiles set display_name = 'Ann', username = 'ann_1';
select t.fails('update public.profiles set id = gen_random_uuid()', '42501', 'id is not editable');
select t.fails('insert into public.profiles (id, username) values (gen_random_uuid(), ''zzz'')', '42501', 'no profile inserts');
select t.fails('update public.profiles set username = ''Bad Name''', '23514', 'username format is enforced');
with u as (update public.profiles set display_name = 'x' where id <> :ann returning 1) select t.eq(count(*), 0::bigint, 'cannot edit others') from u;
select t.login(:bob); update public.profiles set username = 'bob_1';
select t.fails('update public.profiles set username = ''ann_1''', '23505', 'usernames are unique');
reset role; set role anon;
select set_config('request.jwt.claim.sub', '', false);
select t.eq((select count(*) from public.game_config), 1::bigint, 'guests can read the rules');
select t.fails('select public.daily_status()', '42501', 'guests cannot call the API');
select t.fails('select * from public.profiles', '42501', 'guests cannot read profiles');
select t.fails('update public.game_config set rules = ''{}''', '42501', 'guests cannot change the rules');
reset role; set role authenticated;

\echo 'friends'
select t.login(:ann);
select t.eq((select count(*) from public.search_players('bo')), 0::bigint, 'short searches return nothing');
select t.eq((select username || '/' || relationship from public.search_players('BOB')), 'bob_1/none', 'search is case-insensitive');
select t.eq((select count(*) from public.search_players('bob%')), 1::bigint, 'percent is stripped');
select t.eq((select count(*) from public.search_players('___')), 0::bigint, 'underscore is not a wildcard');
select t.fails(format('select public.create_match(%L)', :bob), 'not_friends', 'must be friends to duel');
select t.eq(public.send_friend_request(:bob), 'outgoing', 'request sent');
select t.fails(format('select public.accept_friend_request(%L)', :bob), 'request_not_found', 'cannot accept your own request');
select t.fails(format('select public.send_friend_request(%L)', :ann), 'player_unavailable', 'cannot befriend yourself');
select t.login(:bob);
select t.eq((select relationship from public.list_friends()), 'incoming', 'request received');
select public.accept_friend_request(:ann) \g /dev/null
select t.eq((select relationship from public.list_friends()), 'friend', 'now friends');

\echo 'match'
select t.login(:ann);
select public.create_match(:bob) as m \gset
select t.words(:'m') as w \gset
select t.login(:cat);
select t.fails(format('select public.match_detail(%L)', :'m'), 'match_not_found', 'outsiders cannot see a match');
select t.fails(format('select public.start_match_round(%L)', :'m'), 'match_not_found', 'outsiders cannot play');
select t.login(:ann);
select t.eq(public.match_detail(:'m') ? 'letters', false, 'letters are not sent before playing');
select public.start_match_round(:'m') as r \gset
select (:'r'::jsonb) ->> 'id' as ra \gset
select t.eq(length((:'r'::jsonb) ->> 'letters'), 6, 'letters arrive with the round');
select t.eq((public.start_match_round(:'m')) ->> 'id', :'ra', 'starting again resumes the same round');
select t.eq((public.save_round(:'ra', (:'w'::text[])[1:2], false)) ->> 'is_finished', 'false', 'checkpoint');
select t.eq(jsonb_array_length((public.start_match_round(:'m')) -> 'words'), 2, 'resume returns saved words');
select t.fails(format('select public.save_round(%L, array_fill(''tea''::text, array[500]), true)', :'ra'), 'too_many_words', 'word flood is refused');
select (public.save_round(:'ra', (:'w'::text[])[1:4], true)) ->> 'score' as ann_score \gset
select t.eq((public.save_round(:'ra', :'w'::text[], true)) ->> 'score', :'ann_score', 'a finished round cannot change');
select t.fails(format('select public.start_match_round(%L)', :'m'), 'already_played', 'no second try');
select t.fails(format('select public.close_match(%L)', :'m'), 'already_played', 'cannot cancel after playing');
select t.login(:bob);
select t.eq(public.match_detail(:'m') ->> 'opponent_finished', 'true', 'bob sees ann has played');
select t.eq(public.match_detail(:'m') ->> 'opponent_score', null, 'but not her score');
select t.eq(public.match_detail(:'m') ->> 'opponent_words', null, 'nor her words');
select t.eq(public.match_detail(:'m') ->> 'seed_word', null, 'nor the hidden word');
select t.fails(format('select public.save_round(%L, ''{}'', true)', :'ra'), 'round_not_found', 'cannot touch her round');
select (public.start_match_round(:'m')) ->> 'id' as rb \gset
select public.save_round(:'rb', :'w'::text[], true) \g /dev/null
select t.eq(public.match_detail(:'m') ->> 'outcome', 'won', 'bob found more, bob wins');
select t.eq((public.match_detail(:'m') ->> 'opponent_score'), :'ann_score', 'scores revealed at the end');
select t.eq(public.my_stats() ->> 'win_streak', '1', 'win streak');
select t.login(:ann);
select t.eq((select x ->> 'outcome' from public.list_matches() x), 'lost', 'ann lost');
select t.eq(public.my_stats() ->> 'duels_played', '1', 'stats count the duel');

\echo 'limits, declines, time running out'
select public.create_match(:bob) as m1 \gset
select public.create_match(:bob) as m2 \gset
select public.create_match(:bob) as m3 \gset
select t.fails(format('select public.create_match(%L)', :bob), 'too_many_open_matches', 'open match limit');
select t.login(:bob); select public.close_match(:'m1') \g /dev/null
select t.eq(public.match_detail(:'m1') ->> 'status', 'declined', 'declined');
select t.fails(format('select public.start_match_round(%L)', :'m1'), 'match_closed', 'declined match cannot be played');
-- Ann checkpoints, then her app dies. Her saved words must still count.
select t.login(:ann);
select (public.start_match_round(:'m2')) ->> 'id' as r2 \gset
select t.words(:'m2') as w2 \gset
select (public.save_round(:'r2', (:'w2'::text[])[1:2], false)) ->> 'score' as s2 \gset
reset role; update private.rounds set deadline_at = now() - interval '1 second' where id = :'r2'; set role authenticated;
select t.eq((public.save_round(:'r2', :'w2'::text[], true)) ->> 'score', :'s2', 'late words are ignored, saved ones kept');
select t.eq(public.match_detail(:'m2') ->> 'my_score', :'s2', 'the saved score stands');
-- Bob never plays it, and nobody plays m3.
reset role; update private.matches set expires_at = now() - interval '1 second' where id in (:'m2', :'m3');
select private.run_housekeeping() \g /dev/null
select t.eq((select count(*) from private.matches where status = 'expired'), 2::bigint, 'unplayed matches expire');
set role authenticated; select t.login(:ann);
select t.eq(public.my_stats() ->> 'duels_played', '1', 'expired matches do not count');
-- Nobody finds anything: a tie.
select public.create_match(:bob) as mt \gset
select public.save_round(((public.start_match_round(:'mt')) ->> 'id')::uuid, '{}', true) \g /dev/null
select t.login(:bob);
select public.save_round(((public.start_match_round(:'mt')) ->> 'id')::uuid, '{}', true) \g /dev/null
select t.eq(public.match_detail(:'mt') ->> 'outcome', 'tied', 'tie');
select t.eq(public.my_stats() ->> 'win_streak', '0', 'a tie ends the win streak');
select t.eq(public.my_stats() ->> 'best_win_streak', '1', 'best streak remembered');

\echo 'daily'
select t.eq(public.daily_status() ->> 'round', null, 'not played yet');
select t.eq((public.daily_status() ->> 'puzzle_date')::date, (now() at time zone 'America/New_York')::date, 'named after the day in the chosen time zone');
select t.eq((public.daily_status() ->> 'seconds_until_next')::numeric between 0 and 90000, true, 'next puzzle is within a day');
select t.eq(public.daily_status() ? 'letters', false, 'letters are not revealed early');
select (public.start_daily_round()) ->> 'id' as d \gset
select t.eq((select count(*) from public.daily_leaderboard(false)), 0::bigint, 'unfinished rounds are not ranked');
select t.eq((select count(*) from public.daily_history()), 0::bigint, 'nor in the history, which shows the hidden word');
select public.save_round(:'d', '{}', true) \g /dev/null
select t.fails('select public.start_daily_round()', 'already_played', 'one daily try');
select t.eq((select rank || '/' || is_me from public.daily_leaderboard(false)), '1/true', 'ranked');
select t.eq(public.daily_status() ->> 'streak', '1', 'streak starts');
select t.login(:cat);
select public.save_round(((public.start_daily_round()) ->> 'id')::uuid, '{}', true) \g /dev/null
select t.eq((select count(*) from public.daily_leaderboard(false)), 2::bigint, 'global board');
select t.eq((select count(*) from public.daily_leaderboard(true)), 1::bigint, 'friends board hides strangers');
reset role;
insert into private.daily_puzzles select private.today() - n, 'amount', 'mtaoun' from generate_series(1, 5) n;
insert into private.rounds (user_id, puzzle_date, deadline_at, finished_at)
    select :bob, private.today() - n, now(), now() from unnest(array[1, 2, 4, 5]) n;
select t.eq((private.daily_streaks(:bob)).current_streak, 3, 'streak stops at the missed day');
set role authenticated; select t.login(:bob);
select t.eq((select count(*) from public.daily_history()), 5::bigint, 'history has every finished puzzle');
select t.eq((select (x ->> 'puzzle_date')::date from public.daily_history() x limit 1), (now() at time zone 'America/New_York')::date, 'newest first');
select t.eq((select x ->> 'seed_word' from public.daily_history() x offset 1 limit 1), 'amount', 'with the hidden word');
select t.login(:cat);
select t.eq((select count(*) from public.daily_history()), 1::bigint, 'and only your own');
reset role;
delete from private.rounds where user_id = :bob and puzzle_date = private.today();
select t.eq((private.daily_streaks(:bob)).current_streak, 2, 'streak survives until today is over');
set role authenticated;

\echo 'guests'
reset role; insert into auth.users (id, is_anonymous) values (:gus, true); set role authenticated;
select t.login(:gus);
select t.fails('select * from public.list_matches()', 'account_required', 'guests cannot duel');
select t.fails('select * from public.list_friends()', 'account_required', 'or have friends');
select t.fails(format('select public.send_friend_request(%L)', :ann), 'account_required', 'or make them');
select t.fails(format('select public.create_match(%L)', :ann), 'account_required', 'or challenge anyone');
select public.save_round(((public.start_daily_round()) ->> 'id')::uuid, '{}', true) \g /dev/null
select t.eq(public.daily_status() ->> 'streak', '1', 'a guest has a streak');
select t.eq((select count(*) from public.daily_leaderboard(false) where is_me), 1::bigint, 'a guest sees their own place');
select t.login(:ann);
select t.eq((select count(*) from public.daily_leaderboard(false) where user_id = :gus), 0::bigint, 'others do not see guests');
select t.eq((select count(*) from public.search_players('player_')), 1::bigint, 'search finds cat but not the guest');
select t.fails(format('select public.send_friend_request(%L)', :gus), 'player_unavailable', 'guests cannot be added');
-- Signing in turns the same user into a member, so nothing is lost.
reset role; update auth.users set is_anonymous = false where id = :gus; set role authenticated;
select t.login(:gus);
select t.eq(public.daily_status() ->> 'streak', '1', 'the streak survives signing in');
select t.fails('select public.start_daily_round()', 'already_played', 'signing in gives no second try');
select t.eq((select count(*) from public.list_friends()), 0::bigint, 'and friends now work');
reset role;
insert into auth.users (is_anonymous, created_at) values (true, now() - interval '91 days'), (true, now()), (false, now() - interval '91 days');
select private.run_housekeeping() \g /dev/null
select t.eq((select count(*) from auth.users where is_anonymous), 1::bigint, 'only old guests are cleaned up');
set role authenticated;

\echo 'blocking, push, deletion'
select t.login(:ann);
select public.create_match(:bob) as mb \gset
select t.login(:bob); select public.block_player(:ann) \g /dev/null
select t.eq(public.match_detail(:'mb') ->> 'status', 'canceled', 'blocking cancels open matches');
select t.login(:ann);
select t.eq((select count(*) from public.search_players('bob')), 0::bigint, 'a blocker disappears from search');
select t.eq((select count(*) from public.list_friends()), 0::bigint, 'and from friends');
select t.fails(format('select public.send_friend_request(%L)', :bob), 'player_unavailable', 'and cannot be re-added');
select public.remove_friend(:bob) \g /dev/null
select public.block_player(:bob) \g /dev/null
select t.login(:bob);
select t.eq((select relationship from public.list_friends()), 'blocked', 'the blocked player cannot lift the block');
select public.remove_friend(:ann) \g /dev/null
select t.eq((select count(*) from public.list_friends()), 0::bigint, 'the blocker can');
select public.register_device('tok', 'sandbox') \g /dev/null
reset role; set role service_role;
create temp table sent as select * from public.claim_notifications(100);
select t.eq((select count(*) > 0 and bool_and(token = 'tok') from sent), true, 'only people with devices get pushes');
select t.eq((select count(*) from public.claim_notifications(100)), 0::bigint, 'a push is sent once');
reset role; set role authenticated; select t.login(:ann);
select public.delete_account() \g /dev/null
reset role;
select t.eq((select count(*) from public.profiles where id = :ann), 0::bigint, 'account deleted');
select t.eq((select count(*) from private.rounds where user_id = :ann), 0::bigint, 'with its rounds');
select t.eq((select rules from public.game_config), pg_read_file(:'rules_file')::jsonb, 'database rules match game_rules.json');
\echo 'all database tests passed'
