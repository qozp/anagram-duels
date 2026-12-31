-- DANGER: deletes every Anagram Duels table and all data in them, from any version.
-- Run it before schema.sql when a project already has an earlier version.
-- Only for use before launch: once there are real players, use migrations instead.
-- Sign-in accounts (auth.users) are kept and get a new profile from schema.sql.
begin;

-- Every function schema.sql puts in public belongs to the game.
do $$
declare
    f regprocedure;
begin
    for f in
        select p.oid::regprocedure from pg_proc p
         where p.pronamespace = 'public'::regnamespace
           and p.proname in (
               'start_match_round', 'start_daily_round', 'save_round', 'create_match', 'close_match',
               'list_matches', 'match_detail', 'daily_status', 'daily_history', 'daily_leaderboard', 'save_level_result',
               'list_level_progress', 'search_players', 'list_friends', 'send_friend_request',
               'accept_friend_request', 'remove_friend', 'block_player', 'my_stats', 'register_device',
               'unregister_device', 'delete_account', 'claim_notifications', 'forget_device_tokens',
               'cancel_stale_matches')
    loop
        execute 'drop function ' || f;
    end loop;
end;
$$;

drop schema if exists private cascade;
drop table if exists public.profiles, public.game_config cascade;

-- The very first version.
drop table if exists
    public.stats, public.daily_challenge_submissions, public.daily_challenges, public.levels,
    public.match_submissions, public.matches, public.friends, public.users cascade;
drop function if exists public.set_updated_at() cascade;

commit;
