# Anagram Duels

A SwiftUI word game: make as many words as you can from 6 letters in 60 seconds.

- **Daily**: one puzzle a day, the same for everyone, with a leaderboard and streaks. Guests can play it.
- **Duels**: async, between friends. Both get the same letters and play when they like. Needs sign-in.
- **Practice**: random letters, as often as you like. Works offline.

There are two tabs. **Play** lists the three modes, **Profile** has the account, friends and stats.

Stack: SwiftUI (iOS 18.6+, Xcode 26), Supabase (Postgres, Auth, Edge Functions). The only
package is `supabase-swift`. Setup steps are in `SETUP.md`.

## Working on this project

- Ask before coding when a request is unclear.
- No magic numbers. See "Where settings live" for the right place.
- Keep screens simple and native: system components, few steps, no custom styling without a reason.
- Never weaken the "Fair play" rules below to make a feature easier.
- After changing the database, run `Scripts/generate_content.py` (it rebuilds `setup.sql`) and `Database/tests/run.sh`. After changing Swift, build and run
  the tests in Xcode (Cmd-U).

## Layout

```
AnagramDuels/                 App source. Xcode picks up new files by itself.
  App/                        Entry point, AppModel (shared state), tabs, push events
  Config/                     AppConfig, SupabaseConfig, Supabase.xcconfig
  Models/                     Rules, game types, server types, AppError
  Game/                       WordDictionary, GameContent, GameSession. No UI, no network.
  Services/                   GameAPI, AuthService, NotificationService
  Design/                     Metrics (sizes) and shared views
  Features/                   One folder per area: Welcome, Play, Game, Duels, Daily, Profile
  Resources/                  game_rules.json (edit this); word files (generated, don't edit)
AnagramDuelsTests/            Swift Testing unit tests
Database/
  setup.sql                   Generated: reset, schema and content in one file, to paste into Supabase
  schema.sql                  Tables, rules and the whole API
  content.sql                 Generated: words, seeds, rules
  push.sql                    Optional: triggers push delivery
  reset.sql                   Deletes every game table, from any version (before launch only)
  tests/run.sh                Database tests on a throwaway local Postgres
Scripts/
  generate_content.py         Builds all word files and content.sql
  content/                    Source word list and the two block lists
supabase/functions/send-push/ Edge Function that sends notifications through Apple
```

## How it fits together

- `AppModel` is the one shared object (`@Observable`, passed through the environment). It holds the
  account, rules, word content, the Play tab's navigation path and the active game. `AppDelegate` owns it.
- Screens load their own data with `.task(id:)` and keep it in `@State`. `AppModel.gamesRevision` is part of
  the id, so they refresh after a game.
- To start any game, set `app.activeGame`. `GameScreen` then covers the app until it is closed.
- `GameModel` runs one round: get letters, play, save, build the result.
- `GameSession` is the board: tiles, word, clock, score. It works from real elapsed time, so the
  clock keeps running in the background. Its clock can be replaced in tests.
- `GameAPI` is the only place that calls the database. One method per SQL function.
- Everything is `@MainActor` by default (build setting). Plain data types are marked `nonisolated`.

## Fair play

The server decides every duel and daily score.

- The app sends words, never points. `save_round` checks and scores them.
- Clients have no access to the game tables. They call the SQL functions in section 6 of `schema.sql`.
  Tables, helpers and the dictionary are in the `private` schema.
- Letters are sent only when a player starts, and starting starts their clock.
- One attempt per player. Starting again resumes the same round with the same clock.
- An opponent's score and words, and the hidden word, stay secret until both have finished.
- The app saves the words so far every few seconds and when it goes to the background. After the deadline
  (countdown + round + grace) the last save is the result.
- Seeds are real words, shuffled so the letters never spell an answer.

A player who writes their own client could still use an anagram solver. Nothing here prevents that.

## Where settings live

| Setting | Place |
|---|---|
| Timing, scoring, stars, limits | `Resources/game_rules.json` |
| App-only behaviour (retries, delays) | `Config/AppConfig.swift` |
| Sizes and animation | `Design/Metrics.swift` |
| Which Supabase project | `Config/Supabase.xcconfig` |
| Which words can be puzzles | Top of `Scripts/generate_content.py` |

`game_rules.json` is copied into the `game_config` table by `content.sql`. The app fetches that copy at
launch and falls back to the last one it saw, then to the bundled file. After editing it, run the
generator and then run `content.sql` on Supabase. Players get the new rules without an app update.

The daily's stars compare a score with the puzzle's *target*: the points for finding every everyday word. Rare
words are a bonus. The thresholds (20/40/60%) are a first guess and need tuning with real players.

## Word files

`python3 Scripts/generate_content.py` (needs `pip install wordfreq`) writes the files in `Resources/`
and `Database/content.sql` together, so the app and the server always agree. Commit both.

- `blocked_answers.txt`: slurs, never accepted.
- `blocked_seeds.txt`: allowed as answers, never used as a puzzle.

## Database notes

- Every table change goes through `schema.sql` while there are no real players. Once there are, stop
  editing it and add numbered migration files instead.
- New SQL functions the app calls: `security definer`, `set search_path = ''`, start with
  `private.require_member()`, or `private.require_user()` if guests may use it, and add them to the grants in section 7. Nothing is callable without a grant.
- Every table has row level security, enforced by a test. Tables in `private` get no policies, because only
  the functions may touch them.
- The words are in the database as well as in the app because the server must check answers itself.
- Lock the match row before a round row (`settle_match` and `save_round` both do). This prevents
  deadlocks and makes sure a simultaneous finish is noticed.
- Raise errors as short codes (`match_closed`) and add the player-facing text in `AppError.swift`.
- Times in JSON are Unix seconds. Names are snake_case. `JSONDecoder.server` converts both.
- The daily puzzle is created the first time someone asks for it. The day changes for
  everyone at midnight in `daily_time_zone`. Puzzles are named by that date (`PuzzleDay`).
- Matches settle when a player opens them, and every 10 minutes through `pg_cron`.
- Stats and streaks are computed from the rounds and matches, never stored.

## Accounts

- Sign in with Apple through Supabase. A database trigger creates the profile.
- Guests start without any account. Their first daily round creates a Supabase anonymous user
  (`ensureServerPlayer`), so the server can time and score them like everyone else.
- When a guest signs in, Apple is linked to that same user, so the streak and today's result stay. If the
  Apple account already has a player, the app switches to that player and the guest's results are left behind.
- Guests can't duel or have friends (`private.require_member`), and only they see their own leaderboard entry.
- Guests who haven't played for `guest_retention_days` are deleted by the housekeeping job.

## Not done yet

- Public matchmaking and live duels.
- Revoking the Apple token on account deletion. Apple expects this from apps with Sign in with Apple,
  so do it before App Store review.
- Invite links. Friends are found by username.
- Showing found words during a round. They appear only afterwards, by design.
