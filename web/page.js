"use strict";
// Draws the board that Clawd Island sends (Sources/Board.swift) and keeps it current. Everything
// from a session is put in as text, never as HTML.

const $ = (id) => document.getElementById(id);
const still = matchMedia("(prefers-reduced-motion: reduce)");

// The app hands over the key after the "#" when it opens this page. It is kept for next time, and
// taken out of the address so it doesn't end up in a screenshot.
function takeKey() {
  if (!/^#[0-9a-f]{64}$/.test(location.hash)) return;
  localStorage.setItem("key", location.hash.slice(1));
  history.replaceState(null, "", "/");
}
takeKey();
addEventListener("hashchange", takeKey); // the same tab, sent here again
const ask = (path, options = {}) =>
  fetch(path, { ...options, headers: { Authorization: "Bearer " + localStorage.getItem("key") } });
const tell = (path, id, ids) => ask(path, { method: "POST", body: JSON.stringify({ id, ids }) }).catch(() => {});

function make(tag, className, ...children) {
  const node = document.createElement(tag);
  if (className) node.className = className;
  node.append(...children);
  return node;
}
function text(node, value) {
  if (node.textContent !== value) node.textContent = value;
}

// ---- Figures

const SVG = "http://www.w3.org/2000/svg";
function draw(tag, attributes, ...children) {
  const node = document.createElementNS(SVG, tag);
  for (const [name, value] of Object.entries(attributes)) node.setAttribute(name, value);
  node.append(...children);
  return node;
}

function clawd() {
  const box = (name, x, y, width, height, fill = "#d97757") => draw("rect", { class: name, x, y, width, height, fill });
  return draw("svg", { class: "figure", viewBox: "0 0 16 12", "shape-rendering": "crispEdges", "aria-hidden": "true" },
    draw("g", { class: "body" },
      draw("g", {}, ...[3, 5, 10, 12].map((x) => box("leg", x, 10, 1, 2))),
      box("torso", 2, 2, 12, 8), box("left", 0, 6, 2, 2), box("right", 14, 6, 2, 2),
      box("eye", 4, 4, 1, 2, "#000"), box("eye", 11, 4, 1, 2, "#000")));
}

function sparkle() {
  const shape = "M16 1Q18.2 9.8 27 12Q18.2 14.2 16 23Q13.8 14.2 5 12Q13.8 9.8 16 1Z";
  return draw("svg", { class: "figure", viewBox: "0 0 32 24", "aria-hidden": "true" },
    draw("g", { class: "body" }, draw("path", { class: "spark", d: shape, fill: "url(#sparkle)" })));
}

function terminal() {
  return draw("svg", { class: "figure", viewBox: "0 0 32 24", "aria-hidden": "true" },
    draw("g", { class: "body" },
      draw("rect", { x: 5, y: 3, width: 22, height: 18, rx: 4, fill: "var(--codex)" }),
      draw("path", { d: "M10 9l3.5 3L10 15M16 15.5h6", fill: "none", stroke: "var(--surface)", "stroke-width": 2, "stroke-linecap": "round", "stroke-linejoin": "round" })));
}

let pet = null; // your Codex pet, once the app has found it: its shape, and how long it holds each frame
function petFigure(mood) {
  const node = make("span", "figure art");
  const holds = pet.holds[mood] || [1];
  node.style.setProperty("--wide", `calc(var(--size) * .75 * ${pet.aspect})`);
  node.style.backgroundImage = `url("/pet/${mood}?${pet.version}")`;
  if (holds.length > 1 && !still.matches) {
    const slow = mood === "sleeping" ? 2 : 1;
    const total = holds.reduce((a, b) => a + b, 0);
    let at = 0;
    const frames = holds.map((hold, i) => {
      const frame = { offset: at / total, backgroundPositionX: `${(100 * i) / (holds.length - 1)}%`, easing: "step-end" };
      at += hold;
      return frame;
    });
    frames.push({ offset: 1, backgroundPositionX: "100%" });
    node.animate(frames, { duration: total * 1000 * slow, iterations: Infinity });
  }
  return node;
}

/** Puts the right figure in `slot`, leaving it alone if it is there already, so its dance isn't cut short. */
function figure(slot, agent, mood) {
  const wanted = agent === "codex" && pet ? `pet ${pet.version} ${mood}` : agent;
  if (slot.dataset.figure !== wanted) {
    slot.dataset.figure = wanted;
    const node = agent === "claude" ? clawd() : agent === "antigravity" ? sparkle() : pet ? petFigure(mood) : terminal();
    slot.querySelector(".figure")?.remove();
    slot.prepend(node);
  }
  for (const other of ["sleeping", "resting", "thinking", "working", "waiting", "happy"]) slot.classList.toggle(other, other === mood);
}

function where(entry) {
  const icon = entry.cloud
    ? draw("path", { d: "M4.5 12a3 3 0 0 1-.3-6 4 4 0 0 1 7.7.9A2.6 2.6 0 0 1 11.500 12z" })
    : draw("path", { d: "M3.500 3.500h9v6.500h-9zM1.500 12.500h13" });
  const svg = draw("svg", { viewBox: "0 0 16 16", fill: "none", stroke: "currentColor", "stroke-width": 1.3, "stroke-linejoin": "round", "stroke-linecap": "round", role: "img", "aria-label": entry.cloud ? "In the cloud:" : "On this Mac:" }, icon);
  return make("span", "place", svg, make("span", "", entry.place));
}

// ---- Time

function span(seconds) {
  const s = Math.max(0, Math.round(seconds));
  if (s < 60) return `${s}s`;
  if (s < 3600) return `${Math.floor(s / 60)}m ${s % 60}s`;
  return `${Math.floor(s / 3600)}h ${Math.floor((s % 3600) / 60)}m`;
}
function brief(seconds) {
  const s = Math.max(0, Math.floor(seconds));
  return s < 60 ? `${s}s` : s < 3600 ? `${Math.floor(s / 60)}m` : s < 86400 ? `${Math.floor(s / 3600)}h` : `${Math.floor(s / 86400)}d`;
}
function clock(entry) {
  const now = Date.now() / 1000;
  if (entry.group === "needsYou") return "Waiting " + brief(now - entry.since);
  if (entry.group === "working") return entry.start ? span(now - entry.start) : "";
  const ago = now - (entry.end ?? entry.since);
  return ago < 60 ? "Just now" : brief(ago) + " ago";
}

// ---- Lanes

const lanes = new Map(); // by session, so a row keeps its element (and its place in the dance) as it moves
// Plans are open to begin with, except those of agents that have finished. These are the ones
// you've turned the other way, and those you've asked to see in full.
const turned = new Set();
const unabridged = new Set();
const flip = (set, id) => { if (!set.delete(id)) set.add(id); };

/** The most steps shown before you ask for all of them: as many as there is height for (`fit`). */
let limit = 7;

function makeLane(id) {
  const lane = { root: make("article"), walk: make("div", "walk"), ground: make("div", "ground"),
    name: make("div", "name"), line: make("div", "line"), detail: make("div", "detail"), count: make("button", "count key"),
    plan: make("div", "plan"), steps: make("ul", "steps"), more: make("button", "key"), lately: make("ul", "lately"),
    meta: make("div", "meta"), clock: make("span", "clock"), tools: make("span", "tools"), open: make("button", "open key") };
  lane.root.dataset.id = id;
  lane.meta.append(lane.clock, lane.tools, lane.open);
  lane.plan.append(lane.steps, lane.more);
  lane.root.append(make("div", "walkway", lane.walk, lane.ground),
    make("div", "top", make("div", "words", lane.name, lane.line, lane.detail), lane.count), lane.plan, lane.lately, lane.meta);
  lane.root.addEventListener("click", (event) => {
    if (lane.count.contains(event.target)) flip(turned, id), showPlan(lane);
    else if (lane.more.contains(event.target)) flip(unabridged, id), showPlan(lane);
    else tell("/open", id);
  });
  return lane;
}

function showPlan(lane) {
  const { id, group, steps, standing, caption } = lane.entry;
  const open = turned.has(id) === (group === "finished");
  const whole = unabridged.has(id);
  let rows = [];
  if (steps.length && open) {
    rows = steps.map((step, i) => [step.status === "completed" ? "completed" : i === standing && group !== "finished" ? "current" : "pending", step.title]);
    if (rows.length > limit + 1 && !whole) {
      const from = Math.min(Math.max(0, standing - 2), rows.length - limit);
      rows = rows.slice(from, from + limit);
    }
  } else if (steps.length) {
    rows = [["folded", caption]];
  }
  const drawn = JSON.stringify(rows);
  if (lane.drawn !== drawn) {
    lane.drawn = drawn;
    lane.steps.replaceChildren(...rows.map(([mark, title]) => make("li", mark, make("span", "", title))));
  }
  lane.plan.hidden = !rows.length;
  lane.more.hidden = !open || steps.length <= limit + 1;
  text(lane.more, whole ? "Show fewer" : `Show all ${steps.length} steps`);
  lane.count.setAttribute("aria-expanded", open);
}

/** What it did before what it's doing now, as much of it as there is height left for. */
function showLately(lane) {
  const { group, steps, recent } = lane.entry;
  const least = steps.length || group !== "working" ? 0 : Math.min(3, recent.length);
  const drawn = JSON.stringify([least, recent]);
  if (lane.told === drawn) return;
  lane.told = drawn;
  lane.lately.hidden = !recent.length;
  lane.lately.style.setProperty("--least", least && least + 1);
  lane.lately.replaceChildren(...recent.map((action, i) => {
    const row = make("div", "", make("span", "", action));
    // The heading and the first line go together, or not at all.
    return i === 0 ? make("li", "", make("b", "", "Lately"), row) : make("li", "", row);
  }));
}

function updateLane(lane, entry) {
  lane.entry = entry;
  lane.root.className = `lane ${entry.group} ${entry.agent}`;
  text(lane.name, entry.name);
  const total = entry.steps.length;
  text(lane.line, entry.line);
  text(lane.detail, entry.detail);
  lane.detail.hidden = !entry.detail;
  const place = entry.place + entry.cloud;
  if (lane.place !== place) {
    lane.place = place;
    lane.meta.querySelector(".place")?.remove();
    lane.meta.prepend(where(entry));
  }
  text(lane.clock, clock(entry));
  text(lane.tools, total ? "" : entry.caption);
  text(lane.open, "Open in " + entry.destination);
  figure(lane.walk, entry.agent, entry.mood);

  lane.walk.style.setProperty("--at", total ? (entry.standing + 0.5) / total : 0);
  lane.ground.hidden = !total;
  lane.ground.classList.toggle("many", total > 24);
  while (lane.ground.childElementCount > total) lane.ground.lastChild.remove();
  while (lane.ground.childElementCount < total) lane.ground.append(make("i"));
  entry.steps.forEach((step, i) => { lane.ground.children[i].className = step.status; });
  text(lane.count, entry.count);
  lane.count.hidden = !total;
  showPlan(lane);
  showLately(lane);
}

/** In as few rows as will hold them, as even as they can be: seven, at most four across, are four and three. */
function rowsOf(count, most) {
  const rows = Math.ceil(count / most);
  return Array.from({ length: rows }, (_, i) => Math.floor(count / rows) + (i < count % rows ? 1 : 0));
}

/** Divides up the room so that everyone is in sight and none of it goes to waste, with the same
    sums as the window (`Room` in Sources/AgentsWindow.swift). */
function fit() {
  const all = [...lanes.values()];
  const active = all.filter((lane) => lane.entry.group !== "finished"), finished = all.filter((lane) => lane.entry.group === "finished");
  const asleep = $("quiet").hidden ? [] : [...shelf.children];
  const narrow = innerWidth < 660;

  const share = (innerWidth * innerHeight) / (1 + active.length + finished.length * 0.5 + asleep.length * 0.2);
  const u = narrow ? 1 : Math.round(Math.min(1.2, Math.max(0.95, Math.sqrt(share / 430000))) * 20) / 20;
  document.documentElement.style.setProperty("--u", u + "px");
  const gap = 12 * u, width = document.documentElement.clientWidth - (narrow ? 8 : 32 * u);
  const most = (least) => Math.min(6, Math.max(1, Math.floor((width + gap) / (least * u + gap))));
  const doneRows = rowsOf(finished.length, most(280)), quietRows = rowsOf(asleep.length, most(220));

  // What the others leave goes to those at work. Of all the ways to line them up, the best is the
  // one that needs no scrolling and comes closest to square. (The page has a line more at the
  // bottom than the window, for what shows up here.)
  const left = innerHeight - 48 - (76 + (finished.length ? 44 + doneRows.length * 225 : 0) + (asleep.length ? 44 + quietRows.length * 76 : 0)) * u;
  const least = 330 * u;
  let best = { score: Infinity, rows: [], wide: width, tall: least };
  for (let across = 1; active.length && across <= Math.min(active.length, most(300)); across++) {
    const rows = rowsOf(active.length, across);
    const wide = (width - gap * (rows[0] - 1)) / rows[0];
    const tall = Math.max(least, (left + gap) / rows.length - gap);
    const over = Math.max(0, (tall + gap) * rows.length - gap - left) / innerHeight;
    const score = Math.abs(Math.log(wide / tall)) + over * 4;
    if (score < best.score) best = { score, rows, wide, tall };
  }

  const place = (nodes, rows) => {
    let i = 0;
    for (const count of rows) for (const end = i + count; i < end; i++) {
      nodes[i].style.setProperty("--span", 60 / count);
      nodes[i].classList.toggle("wide", count === 1 && width >= 760 * u);
    }
  };
  // In the order they stand in, which isn't always the order they came in.
  const inOrder = (some) => some.map((lane) => lane.root).sort((a, b) => (a.compareDocumentPosition(b) & Node.DOCUMENT_POSITION_FOLLOWING ? -1 : 1));
  place(inOrder(active), best.rows);
  place(inOrder(finished), doneRows);
  place(asleep, quietRows);
  // Only the rows of those at work stretch.
  $("lanes").classList.toggle("busy", active.length > 0);
  $("lanes").style.gridTemplateRows = [...best.rows.map(() => "auto"), ...(finished.length ? ["max-content"] : []), ...doneRows.map(() => "max-content")].join(" ");

  const steps = Math.max(4, Math.floor((best.tall / u - 240) / (best.wide < 420 * u ? 36 : 26)));
  if (steps !== limit) {
    limit = steps;
    lanes.forEach(showPlan);
  }
}
addEventListener("resize", fit);

function sleeper(entry) {
  const slot = make("button", "sleeper");
  slot.dataset.id = entry.id;
  figure(slot, entry.agent, "sleeping");
  slot.append(make("div", "", make("b", "", entry.name), where(entry)));
  slot.title = "Open in " + entry.destination;
  slot.addEventListener("click", () => tell("/open", entry.id));
  return slot;
}

const shelf = make("div", "shelf");
const headings = {};
function heading(group) {
  if (headings[group.id]) return headings[group.id];
  const node = make("div", "heading", make("h2", "", group.title));
  if (group.id === "finished") {
    const clear = make("button", "key", "Clear");
    clear.title = "Take everything finished off this list";
    clear.addEventListener("click", () => tell("/clear"));
    node.append(clear);
  }
  return (headings[group.id] = node);
}

// ---- Your own order

const cards = () => [...$("lanes").children, ...shelf.children].filter((node) => node.dataset.id);
const cardOf = (id) => cards().find((node) => node.dataset.id === id);
const groupOf = (card) => lanes.get(card?.dataset.id)?.entry.group ?? (card ? "quiet" : "");
const peersOf = (group) => cards().filter((node) => groupOf(node) === group);

/** Puts `nodes` in `parent`, in this order. Only what is out of place is moved: where a browser
    can't move an element as it is (`moveBefore`), moving it restarts its figure. */
function lineUp(parent, nodes) {
  nodes.forEach((node, i) => {
    const there = parent.children[i] || null;
    if (there === node) return;
    if (parent.moveBefore && node.parentNode === parent) parent.moveBefore(node, there);
    else parent.insertBefore(node, there);
  });
  while (parent.childElementCount > nodes.length) parent.lastChild.remove();
}

/** Makes a change to the board, and has every card that it moves glide to its new place, so you can see where it went. */
function glide(change) {
  const before = new Map(cards().map((node) => [node, node.getBoundingClientRect()]));
  change();
  if (still.matches) return;
  for (const [node, was] of before) {
    node.glide?.cancel();
    if (!node.isConnected || node.dataset.id === held?.id) continue;
    const now = node.getBoundingClientRect();
    const x = was.left - now.left, y = was.top - now.top;
    if (Math.abs(x) + Math.abs(y) > 1) node.glide = node.animate([{ transform: `translate(${x}px, ${y}px)` }, { transform: "none" }], { duration: 420, easing: "cubic-bezier(.3, 1, .4, 1)" });
  }
}

let press = null; // a press on a card, which may turn into a drag
let held = null; // the card you're dragging: where on it you hold it, its place for now, and all the places around it

/** The places in a group's part of the page, whatever is drawn there just now. Those at work and
    those that need you stand in one grid. */
const placesOf = (group) => {
  const grid = group === "needsYou" || group === "working" ? [...peersOf("needsYou"), ...peersOf("working")] : peersOf(group);
  return grid.map((node) => ({ left: node.offsetLeft, top: node.offsetTop, right: node.offsetLeft + node.offsetWidth, bottom: node.offsetTop + node.offsetHeight }));
};

function pickUp() {
  clearTimeout(press.timer);
  const card = cardOf(press.id), group = groupOf(card);
  if (!card || document.body.classList.contains("away")) return;
  card.glide?.cancel();
  const box = card.getBoundingClientRect(), index = peersOf(group).indexOf(card);
  // The places are kept as they were, so that the others making way can't shift the ground under the pointer.
  held = { id: press.id, group, index, start: index, places: placesOf(group), x: press.x, y: press.y,
    gripX: (press.x - box.left) / box.width, gripY: (press.y - box.top) / box.height };
  // It lies on top of the others, also while it glides into its place.
  cards().forEach((node) => { node.style.zIndex = node === card ? 1 : ""; });
  card.dataset.held = "";
  document.documentElement.classList.add("dragging");
  document.documentElement.setPointerCapture(press.pointer);
  carry();
  requestAnimationFrame(scrollAlong);
}

/** Keeps the card where you hold it, while its place in the row stands empty. */
function carry() {
  const card = cardOf(held.id);
  card.style.translate = `${held.x + scrollX - held.gripX * card.offsetWidth - card.offsetLeft}px ${held.y + scrollY - held.gripY * card.offsetHeight - card.offsetTop}px`;
}

function drag(x, y) {
  Object.assign(held, { x, y });
  // The place under the pointer, or else the nearest. Taken past the end of its group, it is the
  // last there; taken to those that come before, the first.
  const [left, top] = [x + scrollX, y + scrollY];
  const far = held.places.map((place) => Math.hypot(Math.max(place.left - left, 0, left - place.right), Math.max(place.top - top, 0, top - place.bottom)));
  const first = held.group === "working" ? peersOf("needsYou").length : 0;
  const index = Math.max(0, Math.min(far.indexOf(Math.min(...far)) - first, peersOf(held.group).length - 1));
  if (index !== held.index) {
    held.index = index;
    glide(() => put(cardOf(held.id), index));
  }
  carry();
}

/** Moves a card to another place in its group. */
function put(card, index) {
  const all = [...card.parentNode.children], peers = peersOf(groupOf(card)), first = all.indexOf(peers[0]);
  peers.splice(index, 0, ...peers.splice(peers.indexOf(card), 1));
  all.splice(first, peers.length, ...peers);
  lineUp(card.parentNode, all);
  fit();
}

function letGo() {
  clearTimeout(press?.timer);
  press = null;
  if (!held) return;
  const { id, group, index, start } = held, card = cardOf(id);
  glide(() => {
    held = null;
    document.documentElement.classList.remove("dragging");
    if (card) delete card.dataset.held, (card.style.translate = "");
  });
  // Put back where it was, it leaves everything as it was.
  if (index !== start && groupOf(card) === group) keepOrder(group);
}
const keepOrder = (group) => tell("/arrange", undefined, peersOf(group).map((node) => node.dataset.id));

/** Held near the top or the bottom edge, a card takes the page along with it. */
function scrollAlong() {
  if (!held) return;
  const edge = 48, was = scrollY;
  scrollBy(0, (Math.min(0, held.y - edge) + Math.max(0, held.y - innerHeight + edge)) / 4);
  if (scrollY !== was) drag(held.x, held.y);
  requestAnimationFrame(scrollAlong);
}

addEventListener("pointerdown", (event) => {
  const card = event.target.closest?.(".lane, .sleeper");
  if (!card || !event.isPrimary || event.button || event.ctrlKey || held) return;
  press = { id: card.dataset.id, x: event.clientX, y: event.clientY, pointer: event.pointerId };
  // A finger that moves at once is scrolling. One that rests on a card for a moment picks it up.
  if (event.pointerType === "touch") press.timer = setTimeout(pickUp, 300);
});
addEventListener("pointermove", (event) => {
  if (event.pointerId !== press?.pointer) return;
  if (!held) {
    if (Math.hypot(event.clientX - press.x, event.clientY - press.y) < 6) return;
    if (press.timer) return letGo();
    pickUp();
  }
  if (held) drag(event.clientX, event.clientY);
});
addEventListener("pointerup", (event) => {
  if (event.pointerId !== press?.pointer) return;
  if (held) {
    // The click that comes of letting go isn't meant for the card.
    const swallow = (click) => { click.stopPropagation(); click.preventDefault(); };
    addEventListener("click", swallow, { capture: true, once: true });
    setTimeout(() => removeEventListener("click", swallow, true), 50);
  }
  letGo();
});
addEventListener("pointercancel", letGo);
addEventListener("touchmove", (event) => { if (held) event.preventDefault(); }, { passive: false });
addEventListener("contextmenu", (event) => { if (held) event.preventDefault(); });

// The same from the keyboard: ⌥← and ⌥→ move the card that has the focus.
addEventListener("keydown", (event) => {
  const card = event.target.closest?.(".lane, .sleeper"), step = { ArrowLeft: -1, ArrowRight: 1 }[event.key];
  if (!card || !step || !event.altKey || held) return;
  event.preventDefault();
  const group = groupOf(card), index = peersOf(group).indexOf(card) + step;
  if (index < 0 || index >= peersOf(group).length) return;
  glide(() => put(card, index));
  event.target.focus();
  keepOrder(group);
});

const sleepers = new Map(); // by session, each with what it was made from
function render(board) {
  pet = board.pet || null;
  text($("headline"), board.headline);
  text($("subline"), board.subline);
  $("subline").hidden = !board.subline;

  glide(() => arrange(board));

  const none = board.entries.length === 0;
  $("empty").hidden = !none;
  if (none) figure($("empty"), "claude", "sleeping");
  $("coverage").hidden = !board.coverage.length;
  $("coverage").querySelector("ul").replaceChildren(...board.coverage.map((item) =>
    make("li", item.state, make("b", "", `${item.name}, ${{ "This Mac": "on this Mac", Cloud: "in the cloud" }[item.place] || "remote"}`), item.note)));

  const waiting = board.entries.filter((entry) => entry.group === "needsYou").length;
  document.title = waiting ? board.headline : "Agents";
  tabIcon(waiting > 0);
}

function arrange(board) {
  const rows = [], beds = [];
  const present = new Set();
  for (const group of board.groups) {
    const entries = board.entries.filter((entry) => entry.group === group.id);
    if (!entries.length) continue;
    // The card you're dragging stays where you've taken it.
    const at = held?.group === group.id ? entries.findIndex((entry) => entry.id === held.id) : -1;
    if (at >= 0) entries.splice(held.index, 0, ...entries.splice(at, 1));
    // Those at work stand with whoever needs you, who comes first and in colour. The headline
    // says as much, so they need no heading.
    if (group.id === "finished") rows.push(heading(group));
    if (group.id === "quiet" && !shelf.isConnected) $("quiet").append(heading(group), shelf);
    for (const entry of entries) {
      if (group.id === "quiet") {
        const made = JSON.stringify([pet?.version, entry.agent, entry.name, entry.place, entry.cloud, entry.destination]);
        if (sleepers.get(entry.id)?.made !== made) sleepers.set(entry.id, { made, root: sleeper(entry) });
        beds.push(sleepers.get(entry.id).root);
        continue;
      }
      if (!lanes.has(entry.id)) lanes.set(entry.id, makeLane(entry.id));
      const lane = lanes.get(entry.id);
      updateLane(lane, entry);
      present.add(entry.id);
      rows.push(lane.root);
    }
  }
  for (const id of [...lanes.keys()]) if (!present.has(id)) { lanes.get(id).root.remove(); lanes.delete(id); }

  for (const [id, { root }] of sleepers) if (!beds.includes(root)) sleepers.delete(id);

  $("quiet").hidden = !beds.length;
  lineUp($("lanes"), rows);
  lineUp(shelf, beds);
  fit();

  if (!held) return;
  // An agent that has left the group it was picked up in goes where it belongs.
  if (groupOf(cardOf(held.id)) !== held.group) return letGo();
  const places = placesOf(held.group);
  if (places.length !== held.places.length) held.places = places;
  carry();
}

let icon = null;
function tabIcon(calling) {
  if (icon === calling) return;
  icon = calling;
  const parts = [[2, 2, 12, 8], [0, 6, 2, 2], [14, 6, 2, 2], [3, 10, 1, 2], [5, 10, 1, 2], [10, 10, 1, 2], [12, 10, 1, 2]]
    .map(([x, y, w, h]) => `<rect x="${x}" y="${y}" width="${w}" height="${h}" fill="#d97757"/>`).join("");
  const dot = calling ? '<circle cx="13" cy="2" r="4" fill="#f5a300" stroke="#fff"/>' : "";
  document.querySelector("link[rel=icon]").href = "data:image/svg+xml," +
    encodeURIComponent(`<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 -2 16 16">${parts}<path d="M4 4h1v2H4zM11 4h1v2h-1z"/>${dot}</svg>`);
}

setInterval(() => {
  if (document.body.classList.contains("away")) return;
  for (const lane of lanes.values()) text(lane.clock, clock(lane.entry));
}, 1000);
document.querySelectorAll("[data-home]").forEach((button) => button.addEventListener("click", () => tell("/home", button.dataset.home)));

// ---- The feed: one line of JSON for each change, and an empty line now and then

let heard = 0;
function away(message) {
  document.body.classList.toggle("away", Boolean(message));
  $("notice").hidden = !message;
  text($("notice"), message || "");
}

async function listen() {
  const control = new AbortController();
  const watch = setInterval(() => { if (Date.now() - heard > 15000) control.abort(); }, 2000);
  heard = Date.now();
  try {
    const answer = await ask("/feed", { signal: control.signal });
    if (answer.status === 401) {
      text($("headline"), "Open this page from Clawd Island");
      away("Right-click the figure in your island and choose Open All Agents in Browser. After that, this address works by itself.");
      return;
    }
    if (!answer.ok) throw new Error(answer.status);
    const reader = answer.body.pipeThrough(new TextDecoderStream()).getReader();
    let rest = "";
    for (;;) {
      const { value, done } = await reader.read();
      if (done) break;
      heard = Date.now();
      const lines = (rest + value).split("\n");
      rest = lines.pop();
      const latest = lines.filter(Boolean).pop();
      if (latest) { away(); render(JSON.parse(latest)); }
    }
  } finally {
    clearInterval(watch);
  }
}

(async () => {
  for (;;) {
    try { await listen(); } catch (error) { if (!(error instanceof TypeError) && error.name !== "AbortError") console.error(error); }
    if (!$("notice").textContent) {
      const time = new Date().toLocaleTimeString([], { hour: "numeric", minute: "2-digit" });
      if (!$("headline").textContent) text($("headline"), "Clawd Island isn’t running");
      away(lanes.size || shelf.childElementCount ? `Clawd Island has stopped. This is how things stood at ${time}. Open it, and this page picks up by itself.` : "Open Clawd Island, and this page picks up by itself.");
    }
    await new Promise((done) => setTimeout(done, 2000));
  }
})();
