# Setup

You need Xcode 26 or newer, a Supabase project, and a paid Apple Developer membership. Sign in with Apple
and push notifications don't work with a free "Personal Team".

## 1. Database

In the Supabase dashboard, open **SQL Editor**, paste in all of `Database/setup.sql`, and run it.

**It deletes any existing Anagram Duels tables and their data first**, so only use it before launch.
It either completes fully or changes nothing. If it fails on `pg_cron`, turn on that extension under
**Database > Extensions** and run it again.

The same steps are also in separate files: `reset.sql`, `schema.sql`, then `content.sql`.

## 2. Sign-in

**Guests:** in Supabase, open **Authentication > Sign In / Providers** and turn on **Allow anonymous
sign-ins** (so guests can play the Daily Challenge) and **Allow manual linking** (so they keep their streak
when they sign in).

**Apple:** on the same page, open **Apple**, enable it, and add the app's bundle ID to
the client IDs: `com.stewgames.anagramduels`. The app uses the native sign-in, so no Services ID or key is needed.

## 3. Run the app

Open `AnagramDuels.xcodeproj` and press Run. Xcode adds the Sign in with Apple and Push Notifications
capabilities to your App ID by itself. If it complains about a personal team, choose the paid team under
**Signing & Capabilities** for both targets.

To use a different Supabase project, change `AnagramDuels/Config/Supabase.xcconfig`. Use the
publishable key there, never a secret key.

Run the unit tests with Cmd-U.

## 4. Push notifications (optional)

The game works without this. Players just don't get told when it's their turn.

1. In the Apple Developer portal, under **Keys**, create a key with Apple Push Notifications enabled and download
   the `.p8` file.
2. Install the [Supabase CLI](https://supabase.com/docs/guides/cli), then from this folder:

   ```bash
   supabase login
   supabase link --project-ref YOUR-REF
   supabase secrets set \
     APNS_KEY_ID=YOUR-KEY-ID \
     APNS_TEAM_ID=YOUR-TEAM-ID \
     APNS_BUNDLE_ID=com.stewgames.anagramduels \
     APNS_PRIVATE_KEY="$(cat AuthKey_YOUR-KEY-ID.p8)" \
     PUSH_WEBHOOK_SECRET=A-LONG-RANDOM-STRING
   supabase functions deploy send-push
   ```

3. In the SQL Editor, with the same random string:

   ```sql
   select vault.create_secret('https://YOUR-REF.supabase.co/functions/v1/send-push', 'push_function_url');
   select vault.create_secret('A-LONG-RANDOM-STRING', 'push_webhook_secret');
   ```

4. Run `Database/push.sql`.

## Changing rules or words

Edit `AnagramDuels/Resources/game_rules.json` or the lists in `Scripts/content/`, then:

```bash
pip install wordfreq
python3 Scripts/generate_content.py
```

Run the new `Database/content.sql` in the SQL Editor and commit the changed files.

## Tests

| What | How |
|---|---|
| App logic | Cmd-U in Xcode |
| Database | `Database/tests/run.sh` (needs a local Postgres: `brew install postgresql@16`) |
| Push function | `deno test supabase/functions/send-push` |
