-- ============================================================================
-- Anagram Duels: database schema
--
-- Rules this file enforces:
--   * The app never writes a score. It sends words; the server checks and scores.
--   * Clients cannot read or write game tables. They call the functions in
--     section 6, which are the whole API.
--   * Letters are handed out only when a player's clock starts.
--   * Guests (Supabase anonymous users) can play the daily challenge. Duels and
--     friends need a real account.
--   * An opponent's result stays hidden until both players have finished.
--
-- Run order: reset.sql (only if an earlier version is there), schema.sql,
--            then content.sql.
-- ============================================================================

begin;

-- Helpers and hidden data live here. PostgREST does not expose this schema.
create schema private;
revoke all on schema private from public;


-- ============================================================================
-- 1. Configuration and word content (filled by content.sql)
-- ============================================================================

-- One row. Mirrors AnagramDuels/Resources/game_rules.json, which is the source.
create table public.game_config (
    id         boolean primary key default true check (id),
    rules      jsonb not null check (rules ?& array[
                   'round_seconds', 'countdown_seconds', 'submit_grace_seconds',
                   'seed_word_length', 'min_word_length', 'word_scores', 'star_thresholds',
                   'max_words_per_round', 'match_expiry_days', 'max_open_matches_per_friend',
                   'match_history_limit', 'match_seed_repeat_days', 'daily_seed_repeat_days',
                   'leaderboard_limit', 'user_search_min_chars', 'user_search_limit',
                   'max_pending_friend_requests', 'guest_retention_days',
                   'daily_time_zone', 'daily_history_limit']),
    updated_at timestamptz not null default now()
);

create table private.dictionary (
    word text primary key check (word ~ '^[a-z]+$')
);

create table private.seed_words (
    word          text primary key check (word ~ '^[a-z]+$'),
    -- How many everyday words of each length can be made, e.g. {"3": 12}.
    -- Star targets come from this, so rare words are a bonus, not a requirement.
    common_counts jsonb not null,
    active        boolean not null default true
);


-- ============================================================================
-- 2. Players
-- ============================================================================

create table public.profiles (
    id                    uuid primary key references auth.users (id) on delete cascade,
    username              text not null unique check (username ~ '^[a-z0-9_]{3,20}$'),
    display_name          text check (char_length(display_name) between 1 and 40),
    theme_mode            text not null default 'system' check (theme_mode in ('system', 'light', 'dark')),
    notifications_enabled boolean not null default true,
    created_at            timestamptz not null default now()
);
create index profiles_username_prefix on public.profiles (username text_pattern_ops);

-- One row per pair, smaller id first, so a pair can never have two states.
create table private.friendships (
    user_low     uuid not null references public.profiles (id) on delete cascade,
    user_high    uuid not null references public.profiles (id) on delete cascade,
    status       text not null check (status in ('pending', 'accepted', 'blocked')),
    -- Who sent the request or, when blocked, who blocked.
    initiated_by uuid not null references public.profiles (id) on delete cascade,
    updated_at   timestamptz not null default now(),
    primary key (user_low, user_high),
    check (user_low < user_high),
    check (initiated_by in (user_low, user_high))
);
create index friendships_high on private.friendships (user_high);

create table private.device_tokens (
    token       text primary key,
    user_id     uuid not null references public.profiles (id) on delete cascade,
    environment text not null check (environment in ('sandbox', 'production')),
    updated_at  timestamptz not null default now()
);
create index device_tokens_user on private.device_tokens (user_id);


-- ============================================================================
-- 3. Games
-- ============================================================================

create table private.matches (
    id            uuid primary key default gen_random_uuid(),
    challenger_id uuid not null references public.profiles (id) on delete cascade,
    opponent_id   uuid not null references public.profiles (id) on delete cascade,
    seed_word     text not null references private.seed_words (word),
    letters       text not null,
    status        text not null default 'active'
                      check (status in ('active', 'completed', 'declined', 'canceled', 'expired')),
    -- Null on a completed match means a tie.
    winner_id     uuid references public.profiles (id) on delete set null,
    created_at    timestamptz not null default now(),
    expires_at    timestamptz not null,
    closed_at     timestamptz,
    check (challenger_id <> opponent_id),
    check ((status = 'active') = (closed_at is null))
);
create index matches_challenger on private.matches (challenger_id, created_at desc);
create index matches_opponent on private.matches (opponent_id, created_at desc);
create index matches_open_expiry on private.matches (expires_at) where status = 'active';

create table private.daily_puzzles (
    puzzle_date date primary key,
    seed_word   text not null references private.seed_words (word),
    letters     text not null
);

-- One player's timed attempt at a match or at a daily puzzle.
create table private.rounds (
    id          uuid primary key default gen_random_uuid(),
    user_id     uuid not null references public.profiles (id) on delete cascade,
    match_id    uuid references private.matches (id) on delete cascade,
    puzzle_date date references private.daily_puzzles (puzzle_date),
    words       jsonb not null default '[]',   -- [{"word": "tea", "points": 300}]
    score       int not null default 0 check (score >= 0),
    started_at  timestamptz not null default now(),
    deadline_at timestamptz not null,          -- last moment the server accepts words
    finished_at timestamptz,
    check (num_nonnulls(match_id, puzzle_date) = 1),
    unique (match_id, user_id),
    unique (puzzle_date, user_id)
);
create index rounds_daily_ranking on private.rounds (puzzle_date, score desc);
create index rounds_user on private.rounds (user_id);
create index rounds_unfinished on private.rounds (deadline_at) where finished_at is null;

-- Push messages waiting to be sent. The send-push Edge Function reads this.
create table private.notification_outbox (
    id         bigint generated always as identity primary key,
    user_id    uuid not null references public.profiles (id) on delete cascade,
    kind       text not null check (kind in ('match_invite', 'match_turn', 'match_result', 'friend_request')),
    payload    jsonb not null,
    created_at timestamptz not null default now(),
    claimed_at timestamptz
);
create index notification_outbox_waiting on private.notification_outbox (id) where claimed_at is null;


-- ============================================================================
-- 4. Private helpers: rules, words, scoring
-- ============================================================================

create function private.rule(p_key text) returns jsonb
language sql stable set search_path = '' as $$
    select c.rules -> p_key from public.game_config c;
$$;

create function private.rule_int(p_key text) returns int
language sql stable set search_path = '' as $$
    select (c.rules ->> p_key)::int from public.game_config c;
$$;

create function private.require_user() returns uuid
language plpgsql stable set search_path = '' as $$
begin
    if auth.uid() is null then
        raise exception 'not_signed_in';
    end if;
    return auth.uid();
end;
$$;

create function private.is_guest(p_user uuid) returns boolean
language sql stable set search_path = '' as $$
    select coalesce((select u.is_anonymous from auth.users u where u.id = p_user), false);
$$;

-- For everything that involves other players.
create function private.require_member() returns uuid
language plpgsql stable set search_path = '' as $$
begin
    if private.is_guest(private.require_user()) then
        raise exception 'account_required';
    end if;
    return auth.uid();
end;
$$;

-- The daily puzzle changes at midnight in one fixed time zone, for everyone.
create function private.today() returns date
language sql stable set search_path = '' as $$
    select (now() at time zone (private.rule('daily_time_zone') #>> '{}'))::date;
$$;

create function private.can_form(p_word text, p_letters text) returns boolean
language plpgsql immutable set search_path = '' as $$
declare
    v_left  text := p_letters;
    v_char  text;
    v_index int;
begin
    foreach v_char in array string_to_array(p_word, null) loop
        v_index := strpos(v_left, v_char);
        if v_index = 0 then
            return false;
        end if;
        v_left := overlay(v_left placing '' from v_index for 1);
    end loop;
    return true;
end;
$$;

-- Keeps the real, distinct, makeable words in the order they were found.
create function private.score_words(p_seed text, p_words text[], out words jsonb, out score int)
language plpgsql stable set search_path = '' as $$
begin
    if coalesce(array_length(p_words, 1), 0) > private.rule_int('max_words_per_round') then
        raise exception 'too_many_words';
    end if;

    select coalesce(jsonb_agg(jsonb_build_object('word', v.word, 'points', v.points) order by v.position), '[]'),
           coalesce(sum(v.points), 0)
      into words, score
      from (
          select d.word,
                 min(found.position) as position,
                 coalesce((private.rule('word_scores') ->> length(d.word)::text)::int, 0) as points
            from unnest(p_words) with ordinality as found (word, position)
            join private.dictionary d on d.word = lower(found.word)
           where length(d.word) between private.rule_int('min_word_length') and length(p_seed)
             and private.can_form(d.word, p_seed)
           group by d.word
      ) v;
end;
$$;

-- What a player would score by finding every everyday word in a seed.
create function private.target_score(p_seed text) returns int
language sql stable set search_path = '' as $$
    select coalesce(sum(c.value::int * coalesce((private.rule('word_scores') ->> c.key)::int, 0)), 0)::int
      from private.seed_words s, jsonb_each_text(s.common_counts) c
     where s.word = p_seed;
$$;

-- Shuffles a seed so the letters do not spell an answer straight away.
create function private.scramble(p_word text) returns text
language plpgsql volatile set search_path = '' as $$
declare
    v_result       text;
    c_max_attempts constant int := 50;
begin
    for i in 1..c_max_attempts loop
        select string_agg(l, '' order by random()) into v_result
          from unnest(string_to_array(p_word, null)) l;
        exit when not exists (select 1 from private.dictionary d where d.word = v_result);
    end loop;
    return v_result;
end;
$$;


-- ============================================================================
-- 5. Private helpers: friends, matches, rounds
-- ============================================================================

create function private.friendship_status(p_a uuid, p_b uuid) returns text
language sql stable set search_path = '' as $$
    select f.status from private.friendships f
     where f.user_low = least(p_a, p_b) and f.user_high = greatest(p_a, p_b);
$$;

create function private.notify(p_user uuid, p_kind text, p_actor uuid, p_match uuid default null) returns void
language sql set search_path = '' as $$
    insert into private.notification_outbox (user_id, kind, payload)
    select p.id, p_kind, jsonb_build_object(
               'match_id', p_match,
               'actor_name', (select coalesce(a.display_name, a.username) from public.profiles a where a.id = p_actor))
      from public.profiles p
     where p.id = p_user and p.notifications_enabled;
$$;

-- Moves a match forward if anything is due: closes overrun rounds, decides the
-- winner, or expires it. Locks the match first, so two players finishing at the
-- same moment cannot both miss each other's result.
create function private.settle_match(p_match_id uuid) returns void
language plpgsql set search_path = '' as $$
declare
    v_match    private.matches;
    v_first    private.rounds;
    v_second   private.rounds;
    v_finished int;
    v_playing  int;
begin
    select * into v_match from private.matches where id = p_match_id for update;
    if v_match.status is distinct from 'active' then
        return;
    end if;

    update private.rounds set finished_at = deadline_at
     where match_id = p_match_id and finished_at is null and deadline_at <= now();

    select count(finished_at), count(*) - count(finished_at) into v_finished, v_playing
      from private.rounds where match_id = p_match_id;

    if v_finished = 2 then
        select * into v_first from private.rounds
         where match_id = p_match_id order by finished_at, id limit 1;
        select * into v_second from private.rounds
         where match_id = p_match_id and id <> v_first.id;

        update private.matches
           set status = 'completed', closed_at = now(),
               winner_id = case when v_first.score > v_second.score then v_first.user_id
                                when v_second.score > v_first.score then v_second.user_id end
         where id = p_match_id;
        -- The second player is looking at the result already.
        perform private.notify(v_first.user_id, 'match_result', v_second.user_id, p_match_id);
    elsif v_match.expires_at <= now() and v_playing = 0 then
        update private.matches set status = 'expired', closed_at = now() where id = p_match_id;
    end if;
end;
$$;

-- What the app needs to show or resume a round. Uses elapsed time instead of
-- clock times so a wrong clock on the phone does not matter.
create function private.round_payload(p_round private.rounds, p_letters text) returns jsonb
language sql stable set search_path = '' as $$
    select jsonb_build_object(
        'id', p_round.id,
        'letters', p_letters,
        'words', p_round.words,
        'score', p_round.score,
        'elapsed_seconds', extract(epoch from now() - p_round.started_at),
        'is_finished', p_round.finished_at is not null or p_round.deadline_at <= now());
$$;

create function private.round_deadline() returns timestamptz
language sql stable set search_path = '' as $$
    select now() + make_interval(secs => private.rule_int('countdown_seconds')
                                       + private.rule_int('round_seconds')
                                       + private.rule_int('submit_grace_seconds'));
$$;

-- Creates today's puzzle the first time anyone asks for it, so the daily
-- challenge can never run out.
create function private.ensure_daily_puzzle() returns private.daily_puzzles
language plpgsql set search_path = '' as $$
declare
    v_puzzle private.daily_puzzles;
    v_seed   text;
begin
    select * into v_puzzle from private.daily_puzzles where puzzle_date = private.today();
    if found then
        return v_puzzle;
    end if;

    select s.word into v_seed from private.seed_words s
     where s.active
       and not exists (select 1 from private.daily_puzzles p
                        where p.seed_word = s.word
                          and p.puzzle_date > private.today() - private.rule_int('daily_seed_repeat_days'))
     order by random() limit 1;
    if v_seed is null then
        raise exception 'no_puzzle_available';
    end if;

    insert into private.daily_puzzles (puzzle_date, seed_word, letters)
    values (private.today(), v_seed, private.scramble(v_seed))
    on conflict (puzzle_date) do nothing;

    select * into v_puzzle from private.daily_puzzles where puzzle_date = private.today();
    return v_puzzle;
end;
$$;

-- Longest and current run of consecutive days with a finished daily round.
create function private.daily_streaks(p_user uuid, out current_streak int, out best_streak int)
language sql stable set search_path = '' as $$
    with days as (
        select r.puzzle_date, r.puzzle_date - (row_number() over (order by r.puzzle_date))::int as run
          from private.rounds r
         where r.user_id = p_user and r.puzzle_date is not null
    ), runs as (
        select count(*)::int as length, max(puzzle_date) as last_day from days group by run
    )
    select coalesce(max(length) filter (where last_day >= private.today() - 1), 0),
           coalesce(max(length), 0)
      from runs;
$$;

create function private.round_seed(p_round private.rounds) returns text
language sql stable set search_path = '' as $$
    select coalesce((select m.seed_word from private.matches m where m.id = p_round.match_id),
                    (select d.seed_word from private.daily_puzzles d where d.puzzle_date = p_round.puzzle_date));
$$;

-- Every new account gets a profile, so the app never has to create one.
create function private.create_profile() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
    loop
        begin
            insert into public.profiles (id, username)
            values (new.id, 'player_' || substr(md5(gen_random_uuid()::text), 1, 8));
            return new;
        exception when unique_violation then
            -- The random name was taken. Try another.
        end;
    end loop;
end;
$$;

create trigger create_profile_on_signup after insert on auth.users
    for each row execute function private.create_profile();

-- Accounts that existed before this schema.
insert into public.profiles (id, username)
select u.id, 'player_' || substr(md5(u.id::text), 1, 8) from auth.users u
on conflict do nothing;


-- ============================================================================
-- 6. Public API: everything the app can call
-- ============================================================================

-- Rounds ---------------------------------------------------------------------

create function public.start_match_round(p_match_id uuid) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
    v_me    uuid := private.require_member();
    v_match private.matches;
    v_round private.rounds;
begin
    perform private.settle_match(p_match_id);
    select * into v_match from private.matches
     where id = p_match_id and v_me in (challenger_id, opponent_id) for update;
    if not found then
        raise exception 'match_not_found';
    end if;

    select * into v_round from private.rounds where match_id = p_match_id and user_id = v_me;
    if found then
        if v_round.finished_at is not null then
            raise exception 'already_played';
        end if;
        return private.round_payload(v_round, v_match.letters);   -- resume
    end if;
    if v_match.status <> 'active' then
        raise exception 'match_closed';
    end if;

    insert into private.rounds (user_id, match_id, deadline_at)
    values (v_me, p_match_id, private.round_deadline()) returning * into v_round;
    return private.round_payload(v_round, v_match.letters);
end;
$$;

create function public.start_daily_round() returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
    v_me     uuid := private.require_user();
    v_puzzle private.daily_puzzles := private.ensure_daily_puzzle();
    v_round  private.rounds;
begin
    insert into private.rounds (user_id, puzzle_date, deadline_at)
    values (v_me, v_puzzle.puzzle_date, private.round_deadline())
    on conflict (puzzle_date, user_id) do nothing;

    select * into v_round from private.rounds
     where user_id = v_me and puzzle_date = v_puzzle.puzzle_date;
    if v_round.finished_at is not null or v_round.deadline_at <= now() then
        raise exception 'already_played';
    end if;
    return private.round_payload(v_round, v_puzzle.letters);
end;
$$;

-- Saves the words found so far. The app calls this when it goes to the
-- background and again, with p_finished, when time is up. Calling it twice is
-- harmless. After the deadline, whatever was saved last is the result.
create function public.save_round(p_round_id uuid, p_words text[], p_finished boolean) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
    v_me     uuid := private.require_user();
    v_round  private.rounds;
    v_match  private.matches;
    v_scored record;
begin
    select * into v_round from private.rounds where id = p_round_id and user_id = v_me;
    if not found then
        raise exception 'round_not_found';
    end if;
    -- Lock the match before the round, in the same order as settle_match.
    if v_round.match_id is not null then
        select * into v_match from private.matches where id = v_round.match_id for update;
    end if;
    select * into v_round from private.rounds where id = p_round_id for update;

    if v_round.finished_at is null and v_round.deadline_at > now() then
        select * into v_scored
          from private.score_words(private.round_seed(v_round), p_words);
        update private.rounds
           set words = v_scored.words, score = v_scored.score,
               finished_at = case when p_finished then now() end
         where id = p_round_id returning * into v_round;
    end if;

    if v_round.match_id is not null then
        perform private.settle_match(v_round.match_id);
        -- Nudge the challenger if the opponent went first. (The opponent was
        -- already told when the match was created.)
        if p_finished and v_round.finished_at = now() and v_me = v_match.opponent_id
           and not exists (select 1 from private.rounds r
                            where r.match_id = v_match.id and r.user_id = v_match.challenger_id) then
            perform private.notify(v_match.challenger_id, 'match_turn', v_me, v_match.id);
        end if;
    end if;
    return private.round_payload(v_round, null);
end;
$$;

-- Matches --------------------------------------------------------------------

create function public.create_match(p_opponent_id uuid) returns uuid
language plpgsql security definer set search_path = '' as $$
declare
    v_me   uuid := private.require_member();
    v_seed text;
    v_id   uuid;
begin
    -- Lock the friendship so two quick taps cannot get past the open-match limit.
    perform 1 from private.friendships f
     where f.user_low = least(v_me, p_opponent_id) and f.user_high = greatest(v_me, p_opponent_id)
       and f.status = 'accepted' for update;
    if not found then
        raise exception 'not_friends';
    end if;

    if (select count(*) from private.matches m
         where m.status = 'active' and m.expires_at > now()
           and least(m.challenger_id, m.opponent_id) = least(v_me, p_opponent_id)
           and greatest(m.challenger_id, m.opponent_id) = greatest(v_me, p_opponent_id))
       >= private.rule_int('max_open_matches_per_friend') then
        raise exception 'too_many_open_matches';
    end if;

    -- Skip words either player has seen recently.
    select s.word into v_seed from private.seed_words s
     where s.active
       and not exists (select 1 from private.matches m
                        where m.seed_word = s.word
                          and m.created_at > now() - make_interval(days => private.rule_int('match_seed_repeat_days'))
                          and (m.challenger_id in (v_me, p_opponent_id) or m.opponent_id in (v_me, p_opponent_id)))
     order by random() limit 1;
    if v_seed is null then
        raise exception 'no_puzzle_available';
    end if;

    insert into private.matches (challenger_id, opponent_id, seed_word, letters, expires_at)
    values (v_me, p_opponent_id, v_seed, private.scramble(v_seed),
            now() + make_interval(days => private.rule_int('match_expiry_days')))
    returning id into v_id;
    perform private.notify(p_opponent_id, 'match_invite', v_me, v_id);
    return v_id;
end;
$$;

-- Declines an invitation, or cancels one you sent. Not allowed once you have
-- played, so nobody can back out of a bad score.
create function public.close_match(p_match_id uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare
    v_me    uuid := private.require_member();
    v_match private.matches;
begin
    select * into v_match from private.matches
     where id = p_match_id and v_me in (challenger_id, opponent_id) for update;
    if not found then
        raise exception 'match_not_found';
    end if;
    if v_match.status <> 'active' then
        raise exception 'match_closed';
    end if;
    if exists (select 1 from private.rounds r where r.match_id = p_match_id and r.user_id = v_me) then
        raise exception 'already_played';
    end if;
    update private.matches
       set status = case when v_me = challenger_id then 'canceled' else 'declined' end, closed_at = now()
     where id = p_match_id;
end;
$$;

-- The match as the calling player is allowed to see it. Times are Unix seconds.
create function private.match_view(p_match private.matches, p_me uuid, p_with_words boolean) returns jsonb
language sql stable set search_path = '' as $$
    select jsonb_build_object(
        'id', p_match.id,
        'status', p_match.status,
        'is_challenger', p_match.challenger_id = p_me,
        'opponent', jsonb_build_object('id', o.id, 'username', o.username, 'display_name', o.display_name),
        'my_state', case when mine.id is null then 'not_started'
                         when mine.finished_at is null then 'playing' else 'finished' end,
        'opponent_finished', theirs.finished_at is not null,
        'my_score', case when mine.finished_at is not null then mine.score end,
        'opponent_score', case when p_match.status = 'completed' then theirs.score end,
        'outcome', case when p_match.status <> 'completed' then null
                        when p_match.winner_id = p_me then 'won'
                        when mine.score = theirs.score then 'tied' else 'lost' end,
        'created_at', extract(epoch from p_match.created_at),
        'expires_at', extract(epoch from p_match.expires_at),
        'closed_at', extract(epoch from p_match.closed_at))
        || case when p_with_words then jsonb_build_object(
               'my_words', case when mine.finished_at is not null then mine.words end,
               'opponent_words', case when p_match.status = 'completed' then theirs.words end,
               'seed_word', case when p_match.status = 'completed' then p_match.seed_word end)
           else '{}' end
      from public.profiles o
      left join private.rounds mine on mine.match_id = p_match.id and mine.user_id = p_me
      left join private.rounds theirs on theirs.match_id = p_match.id and theirs.user_id = o.id
     where o.id = case when p_match.challenger_id = p_me then p_match.opponent_id else p_match.challenger_id end;
$$;

create function public.list_matches() returns setof jsonb
language plpgsql security definer set search_path = '' as $$
declare
    v_me uuid := private.require_member();
begin
    -- Always lock matches in id order so two players refreshing cannot deadlock.
    perform private.settle_match(due.id) from (
        select m.id from private.matches m
         where v_me in (m.challenger_id, m.opponent_id) and m.status = 'active'
           and (m.expires_at <= now() or exists (
                select 1 from private.rounds r
                 where r.match_id = m.id and r.finished_at is null and r.deadline_at <= now()))
         order by m.id) due;

    return query
        select private.match_view(m, v_me, false) from private.matches m
         where v_me in (m.challenger_id, m.opponent_id)
         order by (m.status = 'active') desc, coalesce(m.closed_at, m.created_at) desc
         limit private.rule_int('match_history_limit');
end;
$$;

create function public.match_detail(p_match_id uuid) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
    v_me    uuid := private.require_member();
    v_match private.matches;
begin
    if not exists (select 1 from private.matches where id = p_match_id and v_me in (challenger_id, opponent_id)) then
        raise exception 'match_not_found';
    end if;
    perform private.settle_match(p_match_id);
    select * into v_match from private.matches where id = p_match_id;
    return private.match_view(v_match, v_me, true);
end;
$$;

-- Daily challenge ------------------------------------------------------------

create function public.daily_status() returns jsonb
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

-- Daily puzzles the player has finished, newest first.
create function public.daily_history() returns setof jsonb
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

create function public.daily_leaderboard(p_friends_only boolean)
returns table (rank bigint, user_id uuid, username text, display_name text, score int, word_count int, is_me boolean)
language plpgsql security definer set search_path = '' as $$
declare
    v_me uuid := private.require_user();
begin
    return query
    with ranked as (
        select row_number() over (order by r.score desc, coalesce(r.finished_at, r.deadline_at), r.id) as place,
               p.id, p.username, p.display_name, r.score, jsonb_array_length(r.words) as words
          from private.rounds r
          join public.profiles p on p.id = r.user_id
         where r.puzzle_date = private.today()
           and (r.finished_at is not null or r.deadline_at <= now())
           -- Guests see their own place, but nobody else sees them.
           and (p.id = v_me
                or not private.is_guest(p.id) and case when p_friends_only then private.friendship_status(p.id, v_me) = 'accepted'
                        else private.friendship_status(p.id, v_me) is distinct from 'blocked' end)
    )
    select k.place, k.id, k.username, k.display_name, k.score, k.words, k.id = v_me
      from ranked k
     where k.place <= private.rule_int('leaderboard_limit') or k.id = v_me
     order by k.place;
end;
$$;

-- Friends --------------------------------------------------------------------

create function private.relationship(p_me uuid, p_other uuid) returns text
language sql stable set search_path = '' as $$
    select coalesce((
        select case f.status when 'accepted' then 'friend' when 'blocked' then 'blocked'
                    else case when f.initiated_by = p_me then 'outgoing' else 'incoming' end end
          from private.friendships f
         where f.user_low = least(p_me, p_other) and f.user_high = greatest(p_me, p_other)), 'none');
$$;

create function public.search_players(p_query text)
returns table (id uuid, username text, display_name text, relationship text)
language plpgsql stable security definer set search_path = '' as $$
declare
    v_me    uuid := private.require_member();
    -- "_" is allowed in usernames but is a wildcard in LIKE, so escape it.
    v_query text := replace(regexp_replace(lower(p_query), '[^a-z0-9_]', '', 'g'), '_', '\_');
begin
    if length(replace(v_query, '\', '')) < private.rule_int('user_search_min_chars') then
        return;
    end if;
    return query
        select p.id, p.username, p.display_name, private.relationship(v_me, p.id)
          from public.profiles p
         where p.username like v_query || '%' and p.id <> v_me and not private.is_guest(p.id)
           and private.friendship_status(p.id, v_me) is distinct from 'blocked'
         order by p.username
         limit private.rule_int('user_search_limit');
end;
$$;

-- Friends, requests both ways, and people you blocked.
create function public.list_friends()
returns table (id uuid, username text, display_name text, relationship text)
language sql stable security definer set search_path = '' as $$
    select p.id, p.username, p.display_name, private.relationship(me.id, p.id)
      from (select private.require_member() as id) me
      join private.friendships f on me.id in (f.user_low, f.user_high)
      join public.profiles p on p.id = case when f.user_low = me.id then f.user_high else f.user_low end
     where f.status <> 'blocked' or f.initiated_by = me.id
     order by p.username;
$$;

-- Sends a request. If they already asked you, this accepts it.
create function public.send_friend_request(p_user_id uuid) returns text
language plpgsql security definer set search_path = '' as $$
declare
    v_me     uuid := private.require_member();
    v_status text;
begin
    if p_user_id = v_me or private.is_guest(p_user_id)
       or not exists (select 1 from public.profiles p where p.id = p_user_id) then
        raise exception 'player_unavailable';
    end if;
    if (select count(*) from private.friendships f where f.initiated_by = v_me and f.status = 'pending')
       >= private.rule_int('max_pending_friend_requests') then
        raise exception 'too_many_requests';
    end if;

    insert into private.friendships as f (user_low, user_high, status, initiated_by)
    values (least(v_me, p_user_id), greatest(v_me, p_user_id), 'pending', v_me)
    on conflict (user_low, user_high) do nothing;
    if found then
        perform private.notify(p_user_id, 'friend_request', v_me);
    else
        update private.friendships f set status = 'accepted', updated_at = now()
         where f.user_low = least(v_me, p_user_id) and f.user_high = greatest(v_me, p_user_id)
           and f.status = 'pending' and f.initiated_by = p_user_id;
    end if;

    v_status := private.relationship(v_me, p_user_id);
    if v_status = 'blocked' then
        raise exception 'player_unavailable';
    end if;
    return v_status;
end;
$$;

create function public.accept_friend_request(p_user_id uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare
    v_me uuid := private.require_member();
begin
    update private.friendships set status = 'accepted', updated_at = now()
     where user_low = least(v_me, p_user_id) and user_high = greatest(v_me, p_user_id)
       and status = 'pending' and initiated_by = p_user_id;
    if not found then
        raise exception 'request_not_found';
    end if;
end;
$$;

-- Unfriends, declines or withdraws a request, or unblocks someone you blocked.
create function public.remove_friend(p_user_id uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare
    v_me uuid := private.require_member();
begin
    delete from private.friendships
     where user_low = least(v_me, p_user_id) and user_high = greatest(v_me, p_user_id)
       and (status <> 'blocked' or initiated_by = v_me);
end;
$$;

create function public.block_player(p_user_id uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare
    v_me uuid := private.require_member();
begin
    if p_user_id = v_me or private.is_guest(p_user_id)
       or not exists (select 1 from public.profiles p where p.id = p_user_id) then
        raise exception 'player_unavailable';
    end if;
    -- If they blocked you first, their block stays in place.
    insert into private.friendships as f (user_low, user_high, status, initiated_by)
    values (least(v_me, p_user_id), greatest(v_me, p_user_id), 'blocked', v_me)
    on conflict (user_low, user_high) do update
       set status = 'blocked', initiated_by = v_me, updated_at = now()
     where f.status <> 'blocked';
    update private.matches set status = 'canceled', closed_at = now()
     where status = 'active' and v_me in (challenger_id, opponent_id) and p_user_id in (challenger_id, opponent_id);
end;
$$;

-- Account --------------------------------------------------------------------

create function public.my_stats() returns jsonb
language sql stable security definer set search_path = '' as $$
    with me as (
        select private.require_user() as id
    ), duels as (
        select m.closed_at, m.id,
               case when m.winner_id = me.id then 'won' when m.winner_id is null then 'tied' else 'lost' end as outcome
          from private.matches m, me
         where me.id in (m.challenger_id, m.opponent_id) and m.status = 'completed'
    ), grouped as (
        -- Each non-win starts a new group, so wins in one group are a streak.
        select d.*, count(*) filter (where outcome <> 'won') over (order by closed_at, id) as streak_group from duels d
    ), streaks as (
        select streak_group, count(*) filter (where outcome = 'won')::int as wins from grouped group by streak_group
    )
    select jsonb_build_object(
        'duels_played', (select count(*) from duels),
        'duels_won', (select count(*) from duels where outcome = 'won'),
        'duels_tied', (select count(*) from duels where outcome = 'tied'),
        'win_streak', coalesce((select wins from streaks order by streak_group desc limit 1), 0),
        'best_win_streak', coalesce((select max(wins) from streaks), 0),
        'daily_played', (select count(*) from private.rounds r, me where r.user_id = me.id and r.puzzle_date is not null),
        'daily_streak', (select (private.daily_streaks(me.id)).current_streak from me),
        'best_daily_streak', (select (private.daily_streaks(me.id)).best_streak from me));
$$;

create function public.register_device(p_token text, p_environment text) returns void
language sql security definer set search_path = '' as $$
    insert into private.device_tokens (token, user_id, environment)
    values (p_token, private.require_user(), p_environment)
    on conflict (token) do update
       set user_id = excluded.user_id, environment = excluded.environment, updated_at = now();
$$;

create function public.unregister_device(p_token text) returns void
language sql security definer set search_path = '' as $$
    delete from private.device_tokens where token = p_token and user_id = private.require_user();
$$;

-- Deletes the account and everything that belongs to it.
create function public.delete_account() returns void
language sql security definer set search_path = '' as $$
    delete from auth.users where id = private.require_user();
$$;

-- Push delivery (service role only) ------------------------------------------

-- Hands waiting messages to the Edge Function, each to one caller only.
create function public.claim_notifications(p_limit int)
returns table (kind text, payload jsonb, token text, environment text)
language sql security definer set search_path = '' as $$
    with claimed as (
        update private.notification_outbox set claimed_at = now()
         where id in (select o.id from private.notification_outbox o
                       where o.claimed_at is null order by o.id limit p_limit for update skip locked)
        returning user_id, kind, payload
    )
    select c.kind, c.payload, t.token, t.environment
      from claimed c join private.device_tokens t on t.user_id = c.user_id;
$$;

create function public.forget_device_tokens(p_tokens text[]) returns void
language sql security definer set search_path = '' as $$
    delete from private.device_tokens where token = any (p_tokens);
$$;


-- ============================================================================
-- 7. Access rules
-- ============================================================================

-- Supabase grants everything to app roles by default. Start from nothing.
revoke all on public.game_config, public.profiles from anon, authenticated;
revoke all on all functions in schema public from public, anon, authenticated;
revoke all on all functions in schema private from public;

alter table public.game_config enable row level security;
alter table public.profiles enable row level security;

-- A second lock on the hidden tables. They have no policies on purpose: nobody
-- gets in directly. The functions above still work, because they run as the owner.
alter table private.dictionary enable row level security;
alter table private.seed_words enable row level security;
alter table private.friendships enable row level security;
alter table private.device_tokens enable row level security;
alter table private.matches enable row level security;
alter table private.daily_puzzles enable row level security;
alter table private.rounds enable row level security;
alter table private.notification_outbox enable row level security;

-- Guests need the rules too.
grant select on public.game_config to anon, authenticated;
create policy "anyone can read the rules" on public.game_config for select using (true);

grant select on public.profiles to authenticated;
grant update (username, display_name, theme_mode, notifications_enabled) on public.profiles to authenticated;
create policy "read own profile" on public.profiles for select to authenticated
    using (id = (select auth.uid()));
create policy "update own profile" on public.profiles for update to authenticated
    using (id = (select auth.uid())) with check (id = (select auth.uid()));

grant execute on function
    public.start_match_round(uuid), public.start_daily_round(), public.save_round(uuid, text[], boolean),
    public.create_match(uuid), public.close_match(uuid), public.list_matches(), public.match_detail(uuid),
    public.daily_status(), public.daily_history(), public.daily_leaderboard(boolean),
    public.search_players(text), public.list_friends(), public.send_friend_request(uuid),
    public.accept_friend_request(uuid), public.remove_friend(uuid), public.block_player(uuid),
    public.my_stats(), public.register_device(text, text), public.unregister_device(text),
    public.delete_account()
to authenticated;

grant execute on function public.claim_notifications(int), public.forget_device_tokens(text[]) to service_role;


-- ============================================================================
-- 8. Housekeeping
-- ============================================================================

-- Matches also settle when a player opens them. This covers players who don't.
create function private.run_housekeeping() returns void
language sql set search_path = '' as $$
    select private.settle_match(due.id) from (
        select m.id from private.matches m
         where m.status = 'active'
           and (m.expires_at <= now() or exists (
                select 1 from private.rounds r
                 where r.match_id = m.id and r.finished_at is null and r.deadline_at <= now()))
         order by m.id) due;
    delete from private.notification_outbox where created_at < now() - interval '7 days';
    -- Guests who stopped playing.
    delete from auth.users u
     where u.is_anonymous
       and greatest(u.created_at, (select max(r.started_at) from private.rounds r where r.user_id = u.id))
           < now() - make_interval(days => private.rule_int('guest_retention_days'));
$$;
revoke all on function private.run_housekeeping() from public;

do $$
begin
    if exists (select 1 from pg_available_extensions where name = 'pg_cron') then
        create extension if not exists pg_cron;
        perform cron.schedule('anagram-duels-housekeeping', '*/10 * * * *', 'select private.run_housekeeping()');
    else
        raise notice 'pg_cron is not available, so housekeeping is not scheduled';
    end if;
end;
$$;

commit;
