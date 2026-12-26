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
  + part("function macFallback(", "// ---- Getting apksim")
  + part('$("runOn").onchange = async', 'addEventListener("beforeunload"');
const ticket = "v1.d" + "1".repeat(24) + "." + "a".repeat(64) + ".10005.synthetic";
const noop = () => {};

// After sleep the performance clock can lag wall time. The old socket syncs the server against that clock.
function tab(serverSkew = 0, performanceLag = 0) {
  const nodes = {}, sockets = [], timers = new Set(), listeners = {};
  const $ = id => nodes[id] ||= {};
  $("app").value = "a";
  $("runOn").value = "server";
  let time = 10000000;
  class Socket {
    constructor(url) { this.url = url; this.readyState = 1; sockets.push(this); }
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
    clockOffset: serverSkew + performanceLag, bestRtt: Infinity,
    now: () => time - performanceLag, Date: {now: () => time},
    setTimeout(fn, ms) { const job = {fn, at: time + ms}; timers.add(job); return job; },
    clearTimeout(job) { timers.delete(job); }, addEventListener(name, fn) { listeners[name] = fn; },
    viewer: null, params: new URLSearchParams(), beam: {ok: true}, appDefault: {app: "a"},
    fill: {}, skin: {}, frameW: 200, frameH: 400, retryTimer: 0, fallbackTries: 0, sessionId: "",
    videoCodecList: () => "", skinFor: noop, opusOk: false, opusClose: noop, versionButton: noop,
    resetPlayout: noop, socketClosed: noop, inWindow: noop, dropHold: noop, closeDecoder: noop,
    offerAppDevice: noop, fit: noop, pref: noop, getMacWait: noop };
  const api = vm.runInNewContext('"use strict"; let mode, onHome, shareKey, attaching;\n' + script +
    '\n({restartOnServer, start, stop})', env);
  const last = () => sockets.at(-1);
  const query = () => new URL(last().url).searchParams;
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
  return { $, sockets, last, query, fallback, advance, offer, listeners, ...api };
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
  const t = tab(0, 360000), retry = t.offer();
  cancel(t);
  const n = t.sockets.length;
  if (n > 1) assert(!t.query().has("restore"), "ordinary Start inherited the ticket");
  retry();
  assert.equal(t.sockets.length, n, "stale retry");
  assert.notEqual(t.$("overlayBtn").textContent, "Retry with saved data");
}
for (const lag of [0, 360000]) {
  const t = tab(0, lag), retry = t.offer();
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
for (const lag of [0, 360000]) {
  const t = tab(3000, lag);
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
