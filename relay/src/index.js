// Clawd relay: a private mailbox between Claude Code cloud sessions and Clawd Island.
//
//   POST /t/<topic>          a cloud session drops off one encrypted event
//   POST /t/<topic>?keep=1   same, and it is kept briefly so a Mac that was asleep catches up
//   GET  /t/<topic>/ws       the Mac listens here over a WebSocket (?since=<last id seen>)
//   POST /p/<inbox>          the iPhone app drops off a sealed note for the Mac (its new pairing code)
//
// The topic is a long random secret (the RELAY_TOPIC secret of this Worker). Anything else
// gets a 404. Bodies are opaque here: only the Mac holds the key that opens them.
//
// The inbox is SHA-256("clawd-phone:" + topic), in hex. The Mac hands it to the phone in a push,
// which Apple carries, so it is made to be worth little: it takes notes in and nothing can be
// listened to there, and it doesn't give the topic away. A note reaches the Mac marked "phone:",
// and the Mac takes only one sealed with the secret it shares with the phone.
import { DurableObject } from "cloudflare:workers";

const MAX_BODY = 8192;
const MAX_NOTE = 2048;
const KEEP_MS = 2 * 60 * 60 * 1000;
const KEEP_ROWS = 300;

export class Relay extends DurableObject {
  constructor(ctx, env) {
    super(ctx, env);
    ctx.storage.sql.exec(
      "CREATE TABLE IF NOT EXISTS msgs (id INTEGER PRIMARY KEY AUTOINCREMENT, ts INTEGER NOT NULL, body TEXT NOT NULL)",
    );
    // Keep-alive pings are answered without waking this object, so an idle relay costs nothing.
    ctx.setWebSocketAutoResponse(new WebSocketRequestResponsePair("ping", "pong"));
  }

  publish(body, keep) {
    const ts = Date.now();
    let id = 0;
    if (keep) {
      const sql = this.ctx.storage.sql;
      id = sql.exec("INSERT INTO msgs (ts, body) VALUES (?, ?) RETURNING id", ts, body).one().id;
      sql.exec("DELETE FROM msgs WHERE id <= ? OR ts < ?", id - KEEP_ROWS, ts - KEEP_MS);
    }
    const frame = JSON.stringify({ id, ts, body });
    let listeners = 0;
    for (const ws of this.ctx.getWebSockets()) {
      try {
        ws.send(frame);
        listeners++;
      } catch {}
    }
    return { ok: true, listeners };
  }

  async fetch(request) {
    const since = Number(new URL(request.url).searchParams.get("since")) || 0;
    const sql = this.ctx.storage.sql;
    const pair = new WebSocketPair();
    this.ctx.acceptWebSocket(pair[1]);
    const last = sql.exec("SELECT COALESCE(MAX(id), 0) AS last FROM msgs").one().last;
    pair[1].send(JSON.stringify({ hello: true, last }));
    const rows = sql.exec("SELECT id, ts, body FROM msgs WHERE id > ? AND ts >= ? ORDER BY id", since, Date.now() - KEEP_MS);
    for (const row of rows) pair[1].send(JSON.stringify(row));
    return new Response(null, { status: 101, webSocket: pair[0] });
  }

  webSocketMessage() {}

  webSocketClose(ws) {
    try {
      ws.close(1000);
    } catch {}
  }

  webSocketError(ws) {
    try {
      ws.close(1011);
    } catch {}
  }
}

async function sameSecret(given, secret) {
  if (!given || !secret) return false;
  const encoder = new TextEncoder();
  const [a, b] = await Promise.all([
    crypto.subtle.digest("SHA-256", encoder.encode(given)),
    crypto.subtle.digest("SHA-256", encoder.encode(secret)),
  ]);
  return crypto.subtle.timingSafeEqual(a, b);
}

async function inboxOf(topic) {
  const digest = await crypto.subtle.digest("SHA-256", new TextEncoder().encode("clawd-phone:" + topic));
  return [...new Uint8Array(digest)].map((byte) => byte.toString(16).padStart(2, "0")).join("");
}

const notFound = () => new Response("not found\n", { status: 404 });

export default {
  async fetch(request, env) {
    const url = new URL(request.url);
    const parts = url.pathname.split("/").filter(Boolean);
    if (parts[0] === "p") {
      if (parts.length !== 2 || request.method !== "POST" || !env.RELAY_TOPIC) return notFound();
      if (!(await sameSecret(parts[1], await inboxOf(env.RELAY_TOPIC)))) return notFound();
      const note = await request.text();
      if (!note || note.length > MAX_NOTE || !/^[A-Za-z0-9+/=]+$/.test(note)) return new Response("bad note\n", { status: 413 });
      // Kept, so a Mac that was asleep gets the phone's new code when it wakes.
      return Response.json(await env.RELAY.get(env.RELAY.idFromName("main")).publish("phone:" + note, true));
    }
    if (parts[0] !== "t" || !(await sameSecret(parts[1], env.RELAY_TOPIC))) return notFound();
    const relay = env.RELAY.get(env.RELAY.idFromName("main"));

    if (parts.length === 2 && request.method === "POST") {
      const body = await request.text();
      if (!body || body.length > MAX_BODY) return new Response("bad size\n", { status: 413 });
      return Response.json(await relay.publish(body, url.searchParams.get("keep") === "1"));
    }
    if (parts.length === 3 && parts[2] === "ws" && request.method === "GET") {
      if (request.headers.get("Upgrade") !== "websocket") return new Response("expected a websocket\n", { status: 426 });
      return relay.fetch(request);
    }
    return notFound();
  },
};
