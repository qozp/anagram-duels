// Talks to Apple's push service. No Supabase code here, so it can be tested alone.

export interface ApnsConfig {
  keyId: string;
  teamId: string;
  /** Contents of the .p8 file, including the BEGIN/END lines. */
  privateKey: string;
  bundleId: string;
}

export interface PushMessage {
  title: string;
  body: string;
  matchId: string | null;
}

const HOSTS: Record<string, string> = {
  sandbox: "https://api.sandbox.push.apple.com",
  production: "https://api.push.apple.com",
};

const encoder = new TextEncoder();

function base64Url(data: Uint8Array): string {
  return btoa(String.fromCharCode(...data)).replaceAll("+", "-").replaceAll("/", "_").replaceAll("=", "");
}

export async function createToken(config: ApnsConfig, now = Date.now()): Promise<string> {
  const pem = config.privateKey.replaceAll("\\n", "\n").replace(/-----[^-]+-----/g, "").replace(/\s/g, "");
  const key = await crypto.subtle.importKey(
    "pkcs8",
    Uint8Array.from(atob(pem), (char) => char.charCodeAt(0)),
    { name: "ECDSA", namedCurve: "P-256" },
    false,
    ["sign"],
  );
  const part = (value: unknown) => base64Url(encoder.encode(JSON.stringify(value)));
  const unsigned = `${part({ alg: "ES256", kid: config.keyId })}.${
    part({ iss: config.teamId, iat: Math.floor(now / 1000) })
  }`;
  const signature = await crypto.subtle.sign({ name: "ECDSA", hash: "SHA-256" }, key, encoder.encode(unsigned));
  return `${unsigned}.${base64Url(new Uint8Array(signature))}`;
}

export function messageFor(kind: string, payload: { actor_name?: string; match_id?: string }): PushMessage | null {
  const name = payload.actor_name ?? "A friend";
  const matchId = payload.match_id ?? null;
  switch (kind) {
    case "match_invite":
      return { title: "New duel", body: `${name} challenged you to a duel.`, matchId };
    case "match_turn":
      return { title: "Your turn", body: `${name} has played. Can you beat them?`, matchId };
    case "match_result":
      return { title: "Duel finished", body: `${name} has played. See who won.`, matchId };
    case "friend_request":
      return { title: "Friend request", body: `${name} wants to be friends.`, matchId: null };
    default:
      return null;
  }
}

/** Returns false when Apple says the device token is no longer valid. */
export async function send(
  config: ApnsConfig,
  token: string,
  device: { token: string; environment: string },
  message: PushMessage,
): Promise<boolean> {
  const response = await fetch(`${HOSTS[device.environment]}/3/device/${device.token}`, {
    method: "POST",
    headers: {
      authorization: `bearer ${token}`,
      "apns-topic": config.bundleId,
      "apns-push-type": "alert",
      ...(message.matchId ? { "apns-collapse-id": message.matchId } : {}),
    },
    body: JSON.stringify({
      aps: { alert: { title: message.title, body: message.body }, sound: "default" },
      match_id: message.matchId,
    }),
  });
  if (response.ok) {
    await response.body?.cancel();
    return true;
  }
  const { reason } = await response.json().catch(() => ({ reason: "unknown" }));
  if (response.status === 410 || reason === "BadDeviceToken" || reason === "DeviceTokenNotForTopic") {
    return false;
  }
  console.error(`APNs refused a push: ${response.status} ${reason}`);
  return true;
}
