// deno test supabase/functions/send-push
import { createToken, messageFor } from "./apns.ts";

function assert(condition: unknown, label: string) {
  if (!condition) throw new Error(label);
}

Deno.test("the token is signed with the APNs key", async () => {
  const pair = await crypto.subtle.generateKey({ name: "ECDSA", namedCurve: "P-256" }, true, ["sign", "verify"]);
  const pkcs8 = new Uint8Array(await crypto.subtle.exportKey("pkcs8", pair.privateKey));
  const privateKey = `-----BEGIN PRIVATE KEY-----\n${btoa(String.fromCharCode(...pkcs8))}\n-----END PRIVATE KEY-----`;
  const token = await createToken({ keyId: "KEY", teamId: "TEAM", privateKey, bundleId: "app" });

  const [header, claims, signature] = token.split(".");
  const decode = (text: string) =>
    Uint8Array.from(atob(text.replaceAll("-", "+").replaceAll("_", "/")), (char) => char.charCodeAt(0));
  const valid = await crypto.subtle.verify(
    { name: "ECDSA", hash: "SHA-256" },
    pair.publicKey,
    decode(signature),
    new TextEncoder().encode(`${header}.${claims}`),
  );
  assert(valid, "signature does not verify");
  assert(JSON.parse(new TextDecoder().decode(decode(claims))).iss === "TEAM", "wrong issuer");
});

Deno.test("every kind the database queues has a message", () => {
  for (const kind of ["match_invite", "match_turn", "match_result", "friend_request"]) {
    assert(messageFor(kind, { actor_name: "Ann" })?.body.startsWith("Ann"), kind);
  }
  assert(messageFor("other", {}) === null, "unknown kinds are skipped");
});
