-- Optional: sends push notifications as soon as they are queued.
-- Run after schema.sql, and after deploying supabase/functions/send-push.
-- Store the two secrets first (see SETUP.md):
--   select vault.create_secret('https://YOUR-REF.supabase.co/functions/v1/send-push', 'push_function_url');
--   select vault.create_secret('A-LONG-RANDOM-STRING', 'push_webhook_secret');
begin;

create extension if not exists pg_net;

create or replace function private.deliver_notifications() returns trigger
language plpgsql security definer set search_path = '' as $$
declare
    v_url    text := (select decrypted_secret from vault.decrypted_secrets where name = 'push_function_url');
    v_secret text := (select decrypted_secret from vault.decrypted_secrets where name = 'push_webhook_secret');
begin
    if v_url is not null and v_secret is not null then
        perform net.http_post(url := v_url, body := '{}'::jsonb,
                              headers := jsonb_build_object('Content-Type', 'application/json',
                                                            'x-webhook-secret', v_secret));
    end if;
    return null;
exception when others then
    -- A push problem must never stop someone from playing.
    raise warning 'push delivery failed: %', sqlerrm;
    return null;
end;
$$;
revoke all on function private.deliver_notifications() from public;

drop trigger if exists deliver_notifications on private.notification_outbox;
create trigger deliver_notifications after insert on private.notification_outbox
    for each statement execute function private.deliver_notifications();

commit;
