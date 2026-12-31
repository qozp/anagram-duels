// Sends every queued notification. The database calls this after queueing one
// (see Database/push.sql).
import { createClient } from "npm:@supabase/supabase-js@2";
import { type ApnsConfig, createToken, messageFor, send } from "./apns.ts";

const BATCH_SIZE = 100;

function env(name: string): string {
  const value = Deno.env.get(name);
  if (!value) throw new Error(`Missing secret: ${name}`);
  return value;
}

interface QueuedPush {
  kind: string;
  payload: { actor_name?: string; match_id?: string };
  token: string;
  environment: string;
}

Deno.serve(async (request) => {
  if (request.headers.get("x-webhook-secret") !== env("PUSH_WEBHOOK_SECRET")) {
    return new Response("Forbidden", { status: 403 });
  }

  const apns: ApnsConfig = {
    keyId: env("APNS_KEY_ID"),
    teamId: env("APNS_TEAM_ID"),
    privateKey: env("APNS_PRIVATE_KEY"),
    bundleId: env("APNS_BUNDLE_ID"),
  };
  const database = createClient(env("SUPABASE_URL"), env("SUPABASE_SERVICE_ROLE_KEY"));

  const { data, error } = await database.rpc("claim_notifications", { p_limit: BATCH_SIZE });
  if (error) throw error;
  const queue = (data ?? []) as QueuedPush[];
  if (queue.length === 0) return Response.json({ sent: 0 });

  const token = await createToken(apns);
  const deadTokens: string[] = [];
  const results = await Promise.allSettled(queue.map(async (push) => {
    const message = messageFor(push.kind, push.payload);
    if (message && !(await send(apns, token, push, message))) deadTokens.push(push.token);
  }));
  for (const result of results) {
    if (result.status === "rejected") console.error("Push failed:", result.reason);
  }

  if (deadTokens.length > 0) await database.rpc("forget_device_tokens", { p_tokens: deadTokens });
  return Response.json({ sent: queue.length - deadTokens.length });
});
