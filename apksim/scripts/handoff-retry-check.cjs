// The tab's actual move fallback and session handlers, with in-memory sockets and a controllable clock.
const assert = require("node:assert/strict");
const vm = require("node:vm");
const path = require("node:path");
const html = require("node:fs").readFileSync(path.join(__dirname,
  "../runtime/src/main/resources/dev/apksim/serve/serve.html"), "utf8");
const page = html.split("<script>")[1].split("</script>")[0];
new vm.Script(page);
const part = (a, b) => page.slice(page.indexOf(a), page.indexOf(b, page.indexOf(a)));
const script = part("function log(line)", "function addApp(")
  + part("function refresh()", "// Issue 397: `shell ID")
  + part("function onText(t)", "function stats(s)")
  + part("let clockOffset =", "function push(")
  + part("function macFallback(", "// ---- Getting apksim")
  + part('$("runOn").onchange = async', 'addEventListener("beforeunload"');
const ticket = "v1.d" + "1".repeat(24) + "." + "a".repeat(64) + ".10005.synthetic";
const noop = () => {};

const samples = ["awake", "fastest before sleep", "fastest after sleep", "sleep during sync",
  "sleep during first sync", "sleep during last sync"];
function tab(serverSkew = 0, sample = "awake") {
  const nodes = {}, sockets = [], timers = new Set(), listeners = {};
  const $ = id => nodes[id] ||= {};
  $("app").value = "a";
  $("runOn").value = "server";
  const sleep = sample === "awake" ? 0 : 360000;
  let time = 10000000 - sleep, performanceLag = 0, wallShift = 0;
  class Socket {
    constructor(url) { this.url = url; this.readyState = 1; sockets.push(this); }
    send(text) { this.sent = text; }
    message(data) { this.onmessage?.({data}); }
    close() { this.readyState = 3; }
    refuse(reason = "busy") {
      this.message('e ' + JSON.stringify({reason, text: "refusal"}));
      this.message("x refusal");
      this.close();
      this.onclose?.();
    }
  }
  const env = { $, URLSearchParams, WebSocket: Socket, location: {protocol: "https:", host: "example.invalid"},
    base: "/sim/", withToken: s => s, state: {app: "a"}, startedApp: "a", ws: null, ended: false,
    now: () => time - performanceLag, Date: {now: () => time + wallShift},
    setTimeout(fn, ms) { const job = {fn, at: time + ms}; timers.add(job); return job; },
    clearTimeout(job) { timers.delete(job); }, addEventListener(name, fn) { listeners[name] = fn; },
    viewer: null, params: new URLSearchParams(), beam: {ok: true}, appDefault: {app: "a"},
    fill: {}, skin: {}, frameW: 200, frameH: 400, retryTimer: 0, fallbackTries: 0, sessionId: "",
    videoCodecList: () => "", skinFor: noop, opusOk: false, opusClose: noop, versionButton: noop,
    resetPlayout: noop, socketClosed: noop, inWindow: noop, dropHold: noop, closeDecoder: noop,
    offerAppDevice: noop, fit: noop, pref: noop, getMacWait: noop };
  const api = vm.runInNewContext('"use strict"; let mode, onHome, shareKey, attaching;\n' + script +
    '\n({openSocket, syncClock, restartOnServer, start, stop, frameRtt: () => bestRtt})', env);
  const last = () => sockets.at(-1);
  const query = () => new URL(last().url).searchParams;
  // Echo the page's real sync request with the server time at the midpoint, before any delayed delivery.
  function sync(rtt, pause = 0) {
    api.syncClock();
    assert.equal(last().sent, "t " + env.now());
    const server = time + serverSkew + rtt / 2;
    time += rtt + pause;
    if (sample !== "both clocks advance") performanceLag += pause;
    last().message(last().sent + " " + server);
  }
  api.openSocket("wss://example.invalid/sim/ws?app=a", false);
  if (sample === "both clocks advance") {
    sync(10, sleep);
    assert.equal(api.frameRtt(), sleep + 10, "a long reply still counts for playout");
  } else if (sample.startsWith("sleep during")) {
    if (sample !== "sleep during first sync") sync(20);
    sync(10, sleep);
    if (sample !== "sleep during last sync") sync(40);
    assert.equal(api.frameRtt(), 10, "playout still uses the shortest performance-clock round trip");
  } else {
    sync(sample === "fastest after sleep" ? 40 : 20);
    time += sleep;
    performanceLag += sleep;
    sync(sample === "fastest after sleep" ? 20 : 40);
  }
  sockets.pop();  // count only fallback attempts below
  function fallback(t = ticket) {
    api.restartOnServer(new URLSearchParams({app: "a", open: "fixture://saved"}), "move failed " + t, t);
  }
  function advance(ms, run = true) {
    time += ms;
    if (run) for (const job of timers) if (job.at <= time) { timers.delete(job); job.fn(); }
  }
  function offer() {
    fallback();
    assert.equal(query().get("restore"), ticket);
    last().refuse();
    assert.equal($("overlayBtn").textContent, "Retry with saved data");
    assert.equal(sockets.length, 1, "no automatic retry");
    return $("overlayBtn").onclick;
  }
  return { $, sockets, last, query, fallback, advance, shiftWall: ms => wallShift += ms, offer, listeners, ...api };
}

for (const outcome of ["its data is back", "could not restore its data"]) {
  const t = tab(), retry = t.offer();
  retry();
  assert.equal(t.sockets.length, 2);
  assert.equal(t.query().get("restore"), ticket);
  assert.equal(t.query().get("open"), "fixture://saved");
  t.last().message("r " + outcome);
  t.last().message('i {"id":"new","app":"a"}');
  t.last().refuse(); // an admitted session ending must not bring back the offer
  retry();
  assert.equal(t.sockets.length, 2);
  assert.equal(t.$("overlayBtn").textContent, "Start again");
  t.$("overlayBtn").onclick();
  assert(!t.query().has("restore"));
  assert(!JSON.stringify(t.$("log")).includes(ticket));
}
for (const cancel of [
  t => t.stop(), t => t.start(), t => t.listeners.pagehide(),
  t => { for (const app of ["b", "a"]) { t.$("app").value = app; t.$("app").onchange(); } },
  t => { t.$("runOn").value = "mac"; t.$("runOn").onchange(); },
  t => t.advance(6000),
]) {
  const t = tab(0, "fastest before sleep"), retry = t.offer();
  cancel(t);
  const n = t.sockets.length;
  if (n > 1) assert(!t.query().has("restore"), "ordinary Start inherited the ticket");
  retry();
  assert.equal(t.sockets.length, n, "stale retry");
  assert.notEqual(t.$("overlayBtn").textContent, "Retry with saved data");
}
for (const [elapsed, shift] of [[6000, -3000], [3000, 3000]]) {
  const t = tab(), retry = t.offer();
  t.shiftWall(shift);
  t.advance(elapsed, false);
  retry();
  assert.equal(t.sockets.length, 1, "stale retry after wall clock change " + shift);
  const pending = tab();
  pending.fallback();
  pending.shiftWall(shift);
  pending.advance(elapsed, false);
  pending.last().refuse();
  assert.equal(pending.$("overlayBtn").textContent, "Start again", "expired while awaiting refusal");
}
{
  const t = tab(), retry = t.offer();
  t.advance(4000);
  t.shiftWall(-3000);
  retry();
  assert.equal(t.sockets.length, 2, "still valid on both clocks");
  t.last().refuse();
  assert.equal(t.$("overlayBtn").textContent, "Retry with saved data");
  t.advance(2000, false);
  t.$("overlayBtn").onclick();
  assert.equal(t.sockets.length, 2, "another refusal must not reset the elapsed time limit");
}
for (const sample of ["awake", "sleep during sync", "both clocks advance"]) {
  const t = tab(0, sample), retry = t.offer();
  t.advance(6000, false);
  retry();
  assert.equal(t.sockets.length, 1, "stale retry after " + sample);
}
for (const sample of [...samples, "both clocks advance"]) {
  const t = tab(0, sample), retry = t.offer();
  t.advance(4000);
  retry();
  assert.equal(t.sockets.length, 2, "a fresh ticket must still work after sleep");
  assert.equal(t.query().get("restore"), ticket);
  t.last().refuse();
  assert.equal(t.$("overlayBtn").textContent, "Retry with saved data");
  t.advance(2000, false); // a background tab's timer can be late
  t.$("overlayBtn").onclick();
  assert.equal(t.sockets.length, 2, "another refusal must not renew the ticket");
}
{
  const t = tab(6000);
  t.start(); // a new socket has no sync reply yet
  t.fallback();
  t.last().refuse();
  assert.equal(t.$("overlayBtn").textContent, "Retry with saved data", "inherited an old socket's offset");
}
for (const reason of ["no-app", "error"]) {
  const t = tab();
  t.fallback();
  t.last().refuse(reason);
  assert.equal(t.$("overlayBtn").textContent, "Start again");
}
{
  const t = tab();
  t.fallback(null);
  t.last().refuse();
  assert.equal(t.$("overlayBtn").textContent, "Start again", "ordinary busy start");
}
{
  const t = tab();
  t.fallback();
  t.last().close();
  t.last().onclose();
  assert.equal(t.$("overlayBtn").textContent, "Start again", "disconnect is not a confirmed refusal");
}
for (const sample of samples) {
  const t = tab(3000, sample);
  t.fallback();
  t.advance(2500);
  t.last().refuse();
  assert.equal(t.$("overlayBtn").textContent, "Start again", "expired before admission");
}
{
  const t = tab();
  t.$("app").value = "b";
  t.$("app").onchange();
  t.fallback();
  assert.equal(t.sockets.length, 0, "selection changed while the move was pending");
}
{
  const t = tab();
  t.fallback();
  const old = t.last();
  t.start();
  old.refuse();
  assert(!t.query().has("restore"));
  assert.equal(t.$("overlayText").textContent, "Starting…", "late refusal replaced a newer start");
}
console.log("handoff retry: ok");
