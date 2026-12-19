// Clawd relay listener: takes the encrypted Claude Code cloud events waiting on your Cloudflare
// relay and hands them to Clawd Island over its local socket, the same way the island's own
// hook does for sessions on this Mac. Notes from the island's iPhone app come the same way.
// Runs from a LaunchAgent; needs Node 22 or later.
import { readFileSync, writeFileSync, renameSync } from "node:fs";
import { createConnection } from "node:net";
import { pbkdf2Sync, createDecipheriv } from "node:crypto";
import { homedir } from "node:os";
import { join } from "node:path";

const DIR = join(homedir(), ".claude", "clawd-relay");
const SOCKET = join(homedir(), ".claude", "clawd-island", "island.sock");
const STATE = join(DIR, "state.json");
const config = JSON.parse(readFileSync(join(DIR, "config.json"), "utf8"));

const log = (...parts) => console.log(new Date().toISOString(), ...parts);

let since = 0;
try {
  since = JSON.parse(readFileSync(STATE, "utf8")).since || 0;
} catch {}

function remember(id) {
  since = id;
  try {
    writeFileSync(STATE + ".tmp", JSON.stringify({ since }));
    renameSync(STATE + ".tmp", STATE);
  } catch {}
}

// The cloud hook seals each event with `openssl enc -aes-256-cbc -pbkdf2 -iter 10000 -md sha256`.
function unseal(text) {
  const raw = Buffer.from(text, "base64");
  if (raw.subarray(0, 8).toString("latin1") !== "Salted__") throw new Error("not a sealed event");
  const material = pbkdf2Sync(config.key, raw.subarray(8, 16), 10000, 48, "sha256");
  const decipher = createDecipheriv("aes-256-cbc", material.subarray(0, 32), material.subarray(32));
  return JSON.parse(Buffer.concat([decipher.update(raw.subarray(16)), decipher.final()]).toString("utf8"));
}

function hand(event) {
  const env = event._env && typeof event._env === "object" ? event._env : { entry: "cloud" };
  const message = "#env " + JSON.stringify(env) + "\n" + JSON.stringify(event);
  return new Promise((resolve) => {
    const socket = createConnection(SOCKET);
    socket.setTimeout(5000, () => socket.destroy());
    socket.on("error", (error) => {
      log("island not reachable:", error.code || error.message);
      resolve(false);
    });
    socket.on("close", () => resolve(true));
    // Done once the event is written; the island may keep its end open for a while.
    socket.on("connect", () => socket.end(message, () => resolve(true)));
  });
}

// Events are handed over one at a time, in the order the relay sent them.
let queue = Promise.resolve();
function receive(data) {
  let frame;
  try {
    frame = JSON.parse(data);
  } catch {
    return;
  }
  if (frame.hello) {
    if (frame.last < since) remember(0); // the relay's memory was reset
    return;
  }
  if (typeof frame.body !== "string") return;
  queue = queue.then(async () => {
    if (frame.id && frame.id <= since) return;
    try {
      // A note from the iPhone app (its new pairing code) is sealed for the island itself,
      // with the secret the two share from pairing, and goes on as it is.
      if (frame.body.startsWith("phone:")) await hand({ hook_event_name: "_PhoneReport", report: frame.body.slice(6) });
      else await hand(unseal(frame.body));
    } catch (error) {
      log("dropped an event that could not be opened:", error.message);
    }
    if (frame.id) remember(frame.id);
  });
}

// One WebSocket at a time. A ping every 30 s; if nothing comes back for 75 s (the Mac slept,
// the Wi-Fi changed) the connection is abandoned and a new one opened.
let generation = 0;
let lastHeard = Date.now();
let delay = 1000;

function connect() {
  const mine = ++generation;
  const url = config.url.replace(/^http/, "ws") + "/t/" + config.topic + "/ws?since=" + since;
  let socket;
  try {
    socket = new WebSocket(url);
  } catch (error) {
    log("could not start a connection:", error.message);
    return retry(mine);
  }
  lastHeard = Date.now();
  socket.onopen = () => {
    delay = 1000;
    lastHeard = Date.now();
    log("connected to the relay");
  };
  socket.onmessage = (message) => {
    if (mine !== generation) return;
    lastHeard = Date.now();
    if (message.data !== "pong") receive(String(message.data));
  };
  socket.onerror = () => {};
  socket.onclose = () => retry(mine);
  current = socket;
}

let current = null;
function retry(mine) {
  if (mine !== generation) return;
  generation++;
  const wait = delay;
  delay = Math.min(delay * 2, 60000);
  setTimeout(connect, wait);
}

setInterval(() => {
  if (!current) return;
  if (Date.now() - lastHeard > 75000) {
    log("relay went quiet; reconnecting");
    const old = current;
    current = null;
    generation++;
    try {
      old.close();
    } catch {}
    delay = 1000;
    connect();
    return;
  }
  try {
    if (current.readyState === WebSocket.OPEN) current.send("ping");
  } catch {}
}, 30000);

log("starting; listening for cloud sessions");
connect();
