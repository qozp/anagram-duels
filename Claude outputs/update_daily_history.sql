-- Adds past puzzles, names puzzles by date, and changes the day at midnight New York time.
-- Run once on a database that already has setup.sql. Keeps all data.
begin;

update public.game_config set rules = '{"round_seconds": 60, "countdown_seconds": 3, "submit_grace_seconds": 30, "seed_word_length": 6, "min_word_length": 2, "word_scores": {"2": 100, "3": 300, "4": 600, "5": 1000, "6": 1500}, "star_thresholds": [0.2, 0.4, 0.6], "max_words_per_round": 200, "match_expiry_days": 7, "max_open_matches_per_friend": 3, "match_history_limit": 50, "match_seed_repeat_days": 60, "daily_seed_repeat_days": 730, "leaderboard_limit": 50, "user_search_min_chars": 3, "user_search_limit": 10, "max_pending_friend_requests": 50, "guest_retention_days": 90, "daily_time_zone": "America/New_York", "daily_history_limit": 365}', updated_at = now();

create or replace function private.today() returns date
language sql stable set search_path = '' as $$
    select (now() at time zone (private.rule('daily_time_zone') #>> '{}'))::date;
$$;

create or replace function public.daily_status() returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
    v_me     uuid := private.require_user();
    v_puzzle private.daily_puzzles := private.ensure_daily_puzzle();
    v_round  private.rounds;
begin
    select * into v_round from private.rounds
     where user_id = v_me and puzzle_date = v_puzzle.puzzle_date;
    return jsonb_build_object(
        'puzzle_date', v_puzzle.puzzle_date,
        'round', case when v_round.id is not null then private.round_payload(v_round, v_puzzle.letters) end,
        'target_score', private.target_score(v_puzzle.seed_word),
        'streak', (private.daily_streaks(v_me)).current_streak,
        'seconds_until_next', extract(epoch from
            ((private.today() + 1)::timestamp at time zone (private.rule('daily_time_zone') #>> '{}')) - now()));
end;
$$;

create or replace function public.daily_history() returns setof jsonb
language sql stable security definer set search_path = '' as $$
    select jsonb_build_object(
               'puzzle_date', r.puzzle_date,
               'seed_word', p.seed_word,
               'words', r.words,
               'score', r.score,
               'target_score', private.target_score(p.seed_word))
      from private.rounds r
      join private.daily_puzzles p on p.puzzle_date = r.puzzle_date
     where r.user_id = private.require_user()
       and (r.finished_at is not null or r.deadline_at <= now())
     order by r.puzzle_date desc
     limit private.rule_int('daily_history_limit');
$$;

revoke all on function public.daily_history() from public, anon, authenticated;
grant execute on function public.daily_history() to authenticated;

commit;
