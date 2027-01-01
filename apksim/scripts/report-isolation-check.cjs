// Regression check for session report isolation (B051-01, 051-EX1, B051-02):
// runs the real serve.html + report.html scripts in Node with in-memory DOM, canvas, sockets and fetch.
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const vm = require("node:vm");

const serveHtml = fs.readFileSync(path.join(__dirname,
  "../runtime/src/main/resources/dev/apksim/serve/serve.html"), "utf8");
const reportHtml = fs.readFileSync(path.join(__dirname,
  "../runtime/src/main/resources/dev/apksim/serve/report.html"), "utf8");
const pageJs = serveHtml.split("<script>")[1].split("</script>")[0];
const reportJs = reportHtml.split("<!--script-->")[1];

// Syntax-check both full scripts before slicing serve.html.
new vm.Script(pageJs);
new vm.Script(reportJs);

const part = (a, b) => {
  const i = pageJs.indexOf(a);
  assert(i >= 0, "missing start marker: " + a);
  const j = pageJs.indexOf(b, i);
  assert(j >= 0, "missing end marker: " + b);
  return pageJs.slice(i, j);
};

// Extract serve.html's session lifecycle, text handler, and frame drawing code.
const serveSlice =
  part("function log(line)", "function addApp(")
  + part("function refresh()", "// Issue 397: `shell ID")
  + part("function onText(t)", "function stats(s)")
  + part("let chain = Promise.resolve()", "// The size the stream is shown");

// Minimal stored-ZIP reader matching report.html's zip() output.
function unzip(buf) {
  const out = {};
  const dv = new DataView(buf.buffer, buf.byteOffset, buf.byteLength);
  let off = 0;
  while (off + 30 <= buf.length && dv.getUint32(off, true) === 0x04034b50) {
    const compLen = dv.getUint32(off + 18, true);
    const nameLen = dv.getUint16(off + 26, true);
    const extraLen = dv.getUint16(off + 28, true);
    const name = new TextDecoder().decode(buf.subarray(off + 30, off + 30 + nameLen));
    const dataStart = off + 30 + nameLen + extraLen;
    out[name] = buf.subarray(dataStart, dataStart + compLen);
    off = dataStart + compLen;
  }
  return out;
}

function makeEl(tag = "div") {
  const classes = new Set();
  const attrs = new Map();
  const el = {
    tagName: tag.toUpperCase(),
    value: "",
    textContent: "",
    hidden: false,
    disabled: false,
    checked: false,
    children: [],
    dataset: {},
    style: {},
    offsetParent: null,
    scrollTop: 0,
    clientHeight: 100,
    scrollHeight: 100,
    classList: {
      add(...xs) { xs.forEach(x => classes.add(x)); },
      remove(...xs) { xs.forEach(x => classes.delete(x)); },
      toggle(x, on) { if (on === undefined) on = !classes.has(x); on ? classes.add(x) : classes.delete(x); return on; },
      contains(x) { return classes.has(x); },
    },
    setAttribute(k, v) { attrs.set(k, String(v)); },
    getAttribute(k) { return attrs.has(k) ? attrs.get(k) : null; },
    removeAttribute(k) { attrs.delete(k); if (k === "href") delete el.href; },
    append(...xs) { for (const x of xs) el.children.push(x); },
    appendChild(x) { el.children.push(x); return x; },
    replaceChildren(...xs) { el.children = [...xs]; },
    remove() {},
    click() { if (el.onclick) return el.onclick(); },
  };
  return el;
}

function makeTab({ token = "", embed = false, beamUrl = "http://127.0.0.1:41321" } = {}) {
  const nodes = {};
  const $ = id => nodes[id] ||= makeEl();
  $("app").value = "appA";
  $("device").value = "phone";
  $("skin").value = "off";
  $("runOn").value = "server";
  $("reportRec").checked = true;
  $("inspSide").textContent = "–";

  let canvasPixels = null;
  let clearRectCount = 0;
  let toBlobCalls = 0;
  let pendingToBlob = null;
  let nextImageLabel = "FRAME";
  const canvas = {
    width: 822,
    height: 1782,
    toBlob(cb) {
      toBlobCalls++;
      if (pendingToBlob) {
        const hold = pendingToBlob;
        pendingToBlob = null;
        hold.resolve = () => cb(new Blob([new TextEncoder().encode(canvasPixels || "EMPTY")], { type: "image/png" }));
        return;
      }
      cb(new Blob([new TextEncoder().encode(canvasPixels || "EMPTY")], { type: "image/png" }));
    },
  };
  const ctx = {
    clearRect() { clearRectCount++; canvasPixels = null; },
    drawImage(img) { canvasPixels = img.label; },
  };

  const sockets = [];
  const downloads = [];
  const blobs = new Map();
  const openedTabs = [];
  const fetchCalls = [];
  let fetchHandler = async () => ({ ok: false, status: 404, arrayBuffer: async () => new ArrayBuffer(0) });
  let rafQueue = [];
  let time = 1000;

  class Socket {
    constructor(url) {
      this.url = url;
      this.readyState = 1;
      this.sent = [];
      sockets.push(this);
    }
    send(msg) { this.sent.push(msg); }
    message(data) { this.onmessage?.({ data }); }
    close() { this.readyState = 3; }
  }

  let blobSeq = 0;
  const mockURL = {
    createObjectURL(b) { const u = "blob:mock/" + ++blobSeq; blobs.set(u, b); return u; },
    revokeObjectURL() {},
  };

  const document = {
    hidden: false,
    visibilityState: "visible",
    body: {
      classList: makeEl("body").classList,
      appendChild(a) {
        if (a.download) downloads.push({ name: a.download, blob: blobs.get(a.href) });
        return a;
      },
    },
    getElementById: $,
    createElement: tag => makeEl(tag),
  };

  const windowObj = {
    open() {
      const tab = {
        closed: false,
        opener: null,
        locations: [],
        close() { this.closed = true; },
      };
      Object.defineProperty(tab, "location", {
        set(v) { tab.locations.push(v); },
        get() { return tab.locations.at(-1) || ""; },
      });
      openedTabs.push(tab);
      return tab;
    },
  };

  const base = "/sim/";
  const withToken = p => token ? p + (p.includes("?") ? "&" : "?") + "token=" + encodeURIComponent(token) : p;
  const env = {
    $,
    document,
    window: windowObj,
    canvas,
    ctx,
    URL: mockURL,
    URLSearchParams,
    Blob,
    TextEncoder,
    TextDecoder,
    Uint8Array,
    Uint32Array,
    DataView,
    ArrayBuffer,
    BigInt,
    WebSocket: Socket,
    atob: s => Buffer.from(s, "base64").toString("binary"),
    btoa: s => Buffer.from(s, "binary").toString("base64"),
    location: { protocol: "https:", host: "sim.example", origin: "https://sim.example", pathname: "/sim/", search: "" },
    base,
    withToken,
    embed,
    viewer: null,
    params: new URLSearchParams(),
    state: { app: "appA", appearance: "light", locale: "", fontscale: "", open: "", orientation: "", skin: "" },
    startedApp: "appA",
    ws: null,
    ended: false,
    onHome: false,
    frameW: 0,
    frameH: 0,
    streamW: 0,
    streamH: 0,
    shareKey: "",
    sessionId: "",
    sessionKey: "",
    mode: "jpeg",
    attaching: null,
    appDefault: { app: "appA", skin: "", device: "" },
    fill: { on: false },
    skin: { active: "", turns: 0 },
    beam: { ok: true, url: beamUrl, port: 41321, protocol: 2, switching: true },
    retryTimer: 0,
    fallbackTries: 0,
    opusOk: false,
    opusSock: null,
    now: () => time,
    performance: { now: () => time },
    // Short waits are cut to 5 ms. Limits of many seconds stay: cut too, one ran out before a busy computer got to answer.
    // They do not keep this process alive.
    setTimeout: (fn, ms) => ms < 10000 ? globalThis.setTimeout(fn, Math.min(ms, 5)) : globalThis.setTimeout(fn, ms).unref(),
    clearTimeout: globalThis.clearTimeout,
    setInterval: () => 0,
    requestAnimationFrame(fn) { rafQueue.push(fn); },
    addEventListener() {},
    createImageBitmap: async () => ({ label: nextImageLabel, close() {} }),
    fetch(url, init) {
      fetchCalls.push({ url, init });
      return fetchHandler(url, init);
    },
    videoCodecList: () => "",
    skinFor: () => undefined,
    opusClose() {},
    audioTracks: new Map(),
    versionButton() {},
    inWindow() {},
    dropHold() {},
    down: false, move: null, wheelAt: null, wheel: 0,
    keys: { blur() {} }, resetKeys() {},
    offerAppDevice: () => Promise.resolve(),
    fit() {},
    fillFrame() {},
    getMacArm() {},
    sendViewport() {},
    viewportTimer: 0,
    pref() {},
    prefFit: () => null,
    setFill() {},
    getMacWait() {},
    macFallback: () => false,
    listDetached() {},
    leftInWindow() {},
    held() {},
    appLink() {},
    audioChunk() {},
    audioPacket() {},
    startOnMac() {},
    loadMacSkins() {},
    offerVersion() {},
    macGrant: async () => null,
    chip() {},
    stats() {},
  };

  const api = vm.runInNewContext(
    '"use strict";\n' + serveSlice + "\n" + reportJs +
    "\n({ start, stop, openSocket, promote, onFrame, getWs: () => ws, getCanvasOwner: () => canvasOwner, getSessionKey: () => sessionKey })",
    env
  );

  async function drawFrame(sock, label, w = 822, h = 1782) {
    nextImageLabel = label;
    const buf = new ArrayBuffer(24);
    const dv = new DataView(buf);
    dv.setInt32(0, w);
    dv.setInt32(4, h);
    dv.setBigInt64(8, BigInt(time * 1000));
    dv.setInt32(16, 1000);
    time += 16;
    sock.message(buf);
    // Let createImageBitmap promise resolve, then flush animation frame.
    await new Promise(r => globalThis.setTimeout(r, 0));
    const due = rafQueue;
    rafQueue = [];
    for (const fn of due) fn();
  }

  async function lastZip() {
    assert(downloads.length > 0, "expected a downloaded zip");
    const blob = downloads.at(-1).blob;
    return unzip(new Uint8Array(await blob.arrayBuffer()));
  }

  return {
    $, env, api, sockets, downloads, openedTabs, fetchCalls,
    setFetch(fn) { fetchHandler = fn; },
    holdNextToBlob() { const h = {}; pendingToBlob = h; return h; },
    getClearRectCount: () => clearRectCount,
    getToBlobCalls: () => toBlobCalls,
    getCanvasPixels: () => canvasPixels,
    drawFrame,
    lastZip,
  };
}

async function testSessionSwitchIsolation() {
  const t = makeTab();
  t.api.start();
  const sockA = t.sockets.at(-1);
  sockA.message('i ' + JSON.stringify({
    id: "aaaaaaaaaaaa", app: "App A", rec: true, inspect: true,
    issueUrl: "https://tracker.example/new?title={title}&body={body}",
  }));
  await t.drawFrame(sockA, "APP_A_PIXELS", 822, 1782);
  assert.equal(t.getCanvasPixels(), "APP_A_PIXELS");

  // Populate App A draft note, inspector row + detail pane, and a hosted report trace link.
  t.$("reportNote").value = "Confidential draft from App A";
  sockA.message('n e ' + JSON.stringify({
    id: 7, t: 1700000000000, method: "POST", url: "https://app-a.example/secret",
    status: 200, ms: 42, reqBytes: 12, respBytes: 34, type: "application/json",
  }));
  sockA.message('n r detail ' + JSON.stringify({
    method: "POST", url: "https://app-a.example/secret", status: 200,
    reqHeaders: [["X-App", "A"]], reqBody: Buffer.from('{"a":1}').toString("base64"), reqCut: false,
    respHeaders: [["Content-Type", "application/json"]], respBody: Buffer.from('{"secret":"app-a"}').toString("base64"), respCut: false,
  }));
  assert(t.$("inspSide").textContent.includes("https://app-a.example/secret"), "detail pane populated for App A");
  assert(t.$("inspSide").textContent.includes('{"secret":"app-a"}'));
  t.$("inspHint").textContent = "previous rule error";

  // Capture a hosted report for App A (with recording unchecked to test pure screenshot + note + network).
  t.$("reportRec").checked = false;
  await t.$("reportBtn").click();
  assert.equal(t.downloads.length, 1);
  let z = await t.lastZip();
  assert.equal(new TextDecoder().decode(z["screenshot.png"]), "APP_A_PIXELS");
  assert.equal(new TextDecoder().decode(z["note.txt"]), "Confidential draft from App A\n");
  assert("network.json" in z);
  assert(t.openedTabs.at(-1).location.includes("Confidential%20draft%20from%20App%20A"));

  // Switch to App B: start() clears the canvas immediately before App B draws any frame.
  const clearsBefore = t.getClearRectCount();
  const toBlobBefore = t.getToBlobCalls();
  t.env.state.app = "appB";
  t.env.appDefault = { app: "appB", skin: "", device: "" };
  t.$("app").value = "appB";
  t.api.start();
  const sockB = t.sockets.at(-1);
  assert(sockB !== sockA);
  assert.equal(t.getClearRectCount(), clearsBefore + 1, "start() clears backing canvas");
  assert.equal(t.getCanvasPixels(), null, "App A backing pixels wiped on switch");
  assert.equal(t.api.getCanvasOwner(), null, "canvas owner cleared on switch");

  // Clicking report BEFORE App B sends its `i` message must be refused (no download, no new issue tab, no rec save).
  const tabsBefore = t.openedTabs.length;
  await t.$("reportBtn").click();
  assert.equal(t.downloads.length, 1, "no report downloaded before new session identity");
  assert.equal(t.openedTabs.length, tabsBefore, "no issue tab opened before new session identity");
  assert(!sockB.sent.includes("rec save 300"));

  // App B sends identity BEFORE drawing any frame (Serve.java sends `i` before session.run()).
  sockB.message('i ' + JSON.stringify({
    id: "bbbbbbbbbbbb", app: "App B", rec: true, inspect: true,
    issueUrl: "https://tracker.example/new?title={title}&body={body}",
  }));

  // 051-EX1 + B051-01: draft note, report status/trace, and inspector detail pane are all cleared.
  assert.equal(t.$("reportNote").value, "", "draft note cleared on session ID switch");
  assert.equal(t.$("reportTrace").hidden, true, "trace link hidden on switch");
  assert.equal(t.$("reportTrace").getAttribute("href"), null, "trace href cleared on switch");
  assert.equal(t.$("reportHint").textContent, "", "report status hint cleared on switch");
  assert.equal(t.$("inspSide").textContent, "–", "inspector detail pane cleared on switch");
  assert.equal(t.$("inspHint").textContent, "", "inspector error hint cleared on switch");
  assert.equal(t.$("inspRows").children.length, 0, "inspector rows cleared synchronously");
  assert.equal(t.$("inspCount").textContent, "none yet");

  // Download report for App B BEFORE its first frame arrives (with recording unchecked).
  await t.$("reportBtn").click();
  assert.equal(t.downloads.length, 2);
  assert.equal(t.getToBlobCalls(), toBlobBefore, "canvas.toBlob must not be called before App B draws a frame");
  z = await t.lastZip();
  assert(!("screenshot.png" in z), "stale screenshot omitted before App B draws a frame");
  assert(!("network.json" in z), "App A network exchanges not included in App B report");
  assert.equal(new TextDecoder().decode(z["note.txt"]), "\n", "App A note not leaked into App B report");
  const stB0 = JSON.parse(new TextDecoder().decode(z["settings.json"]));
  assert.equal(stB0.app, "App B");
  assert.equal(stB0.session, "bbbbbbbbbbbb");
  assert.deepEqual(stB0.screen, { width: 0, height: 0 });
  const issueB0 = t.openedTabs.at(-1).location;
  assert(issueB0.includes("Problem%20in%20App%20B"), "default title used for App B: " + issueB0);
  assert(!issueB0.includes("Confidential") && !issueB0.includes("App%20A"), "App A note did not leak to tracker URL");

  // Once App B draws a frame, report captures App B's own screenshot and dimensions.
  await t.drawFrame(sockB, "APP_B_PIXELS", 1080, 2400);
  t.$("reportNote").value = "App B real issue";
  await t.$("reportBtn").click();
  assert.equal(t.downloads.length, 3);
  assert.equal(t.getToBlobCalls(), toBlobBefore + 1);
  z = await t.lastZip();
  assert.equal(new TextDecoder().decode(z["screenshot.png"]), "APP_B_PIXELS");
  assert.equal(new TextDecoder().decode(z["note.txt"]), "App B real issue\n");
  const stB1 = JSON.parse(new TextDecoder().decode(z["settings.json"]));
  assert.deepEqual(stB1.screen, { width: 1080, height: 2400 });

  // Re-attaching the SAME session ID keeps the current draft note while still resetting inspector detail.
  sockB.message('n r detail ' + JSON.stringify({
    method: "GET", url: "https://app-b.example/item", status: 200,
    reqHeaders: [], reqBody: "", reqCut: false, respHeaders: [], respBody: "", respCut: false,
  }));
  assert(t.$("inspSide").textContent.includes("https://app-b.example/item"));
  sockB.message('i ' + JSON.stringify({
    id: "bbbbbbbbbbbb", app: "App B", rec: true, inspect: true, rejoined: true, attached: true,
  }));
  assert.equal(t.$("reportNote").value, "App B real issue", "same session ID preserves draft note");
  assert.equal(t.$("inspSide").textContent, "–", "inspector detail resets with exchanges");
}

async function testPromoteDoesNotCapturePreviousSessionPixels() {
  // During a server <-> Mac move (promote), the old frame stays visually on canvas until the new frame decodes.
  // Report capture must still reject/omit those stale pixels until the new socket draws its own frame.
  const t = makeTab();
  t.api.start();
  const sockOld = t.sockets.at(-1);
  sockOld.message('i ' + JSON.stringify({ id: "111111111111", app: "App A", rec: true, inspect: false }));
  await t.drawFrame(sockOld, "OLD_SIDE_PIXELS", 822, 1782);

  // Promote to a new socket on Mac, keeping OLD_SIDE_PIXELS on the canvas while the first frame is still pending.
  const sockNew = new t.env.WebSocket("ws://127.0.0.1:41321/ws?app=appA");
  const firstFrame = new ArrayBuffer(24);
  const dv = new DataView(firstFrame);
  dv.setInt32(0, 822); dv.setInt32(4, 1782); dv.setBigInt64(8, 2000000n); dv.setInt32(16, 1000);
  t.api.promote({
    sock: sockNew, to: "mac", gen: 1,
    texts: ['i ' + JSON.stringify({ id: "222222222222", app: "App A", rec: true, inspect: false, keep: false })],
  }, firstFrame);

  // Before the promoted frame finishes decoding and drawing on sockNew, canvas still physically has OLD_SIDE_PIXELS.
  assert.equal(t.getCanvasPixels(), "OLD_SIDE_PIXELS");
  t.$("reportRec").checked = false;
  const toBlobBefore = t.getToBlobCalls();
  await t.$("reportBtn").click();
  assert.equal(t.getToBlobCalls(), toBlobBefore, "must not capture pre-promote pixels belonging to old socket/session");
  const z = await t.lastZip();
  assert(!("screenshot.png" in z), "promoted session omits screenshot until its own frame draws");
}

async function testSessionSwitchDuringPendingCaptureAborts() {
  const t = makeTab();
  t.api.start();
  const sockA = t.sockets.at(-1);
  sockA.message('i ' + JSON.stringify({
    id: "aaaaaaaaaaaa", app: "App A", rec: true, inspect: false,
    issueUrl: "https://tracker.example/new?title={title}&body={body}",
  }));
  await t.drawFrame(sockA, "APP_A_PIXELS");

  t.$("reportRec").checked = false;
  const hold = t.holdNextToBlob();
  const clickPromise = t.$("reportBtn").click();
  assert.equal(t.$("reportBtn").disabled, true);
  const issueTabA = t.openedTabs.at(-1);

  // Replace session while canvas.toBlob is still pending (even though recording is unchecked).
  t.api.start();
  const sockB = t.sockets.at(-1);
  sockB.message('i ' + JSON.stringify({ id: "bbbbbbbbbbbb", app: "App B", rec: true, inspect: false }));
  assert.equal(t.$("reportBtn").disabled, false, "new session re-enables report button");

  hold.resolve();
  await clickPromise;
  assert.equal(t.downloads.length, 0, "replaced session must not finish downloading stale report");
  assert.equal(issueTabA.closed, true, "aborted report closes its placeholder issue tab");
  assert.equal(t.$("reportHint").textContent, "", "aborted report must not clobber new session hint");
}

/** Waits until the page has asked for its recording once more: an answer that comes before is nobody's. */
async function asked(sock) {
  const asks = () => sock.sent.filter(m => m === "rec save 300").length;
  const end = Date.now() + 10000;
  while (asks() <= (sock.answered || 0)) {
    assert(Date.now() < end, "the page did not ask for its recording");
    await new Promise(r => setTimeout(r, 1));
  }
  sock.answered = asks();
}

async function testRecordingDownloadRouting() {
  // 1. Hosted serve session: polls hosting page's api/sessions/... with token, shows trace link.
  {
    const t = makeTab({ token: "host-secret-token", embed: false });
    t.api.start();
    const sock = t.sockets.at(-1);
    sock.message('i ' + JSON.stringify({ id: "aabbccddeeff", app: "Hosted App", rec: true, inspect: false }));
    await t.drawFrame(sock, "HOSTED_PIXELS");

    let tries = 0;
    const recBytes = new Uint8Array([0x50, 0x4b, 3, 4, 1, 2, 3, 4]);
    t.setFetch(async (url, init) => {
      tries++;
      if (tries === 1) return { ok: false, status: 404, arrayBuffer: async () => new ArrayBuffer(0) };
      return { ok: true, status: 200, arrayBuffer: async () => recBytes.buffer.slice(0) };
    });

    t.$("reportRec").checked = true;
    const clickPromise = t.$("reportBtn").click();
    await asked(sock);
    sock.message("r rec: saved 112233445566");
    await clickPromise;

    assert.equal(t.fetchCalls.length, 2, "hosted recording retried once after 404");
    for (const c of t.fetchCalls) {
      assert.equal(c.url, "/sim/api/sessions/aabbccddeeff/recordings/112233445566?token=host-secret-token");
      assert.equal(c.init, undefined, "hosted fetch keeps default same-origin credentials");
    }
    const z = await t.lastZip();
    assert.deepEqual(Array.from(z["recording.apkrec"]), Array.from(recBytes));
    assert.equal(t.$("reportTrace").hidden, false, "hosted session shows trace link");
    assert(t.$("reportTrace").href.includes("/sim/trace?"));
    assert(t.$("reportTrace").href.includes("session=aabbccddeeff") && t.$("reportTrace").href.includes("rec=112233445566"));
  }

  // 2. Beam agent session: fetches from beam.url/beam/sessions/<sid>/recordings/<rid>?key=<sessionKey> with CORS,
  //    never polls hosting api/sessions or leaks the hosting token, and keeps hosted trace link hidden.
  {
    const t = makeTab({ token: "host-secret-token", beamUrl: "http://127.0.0.1:41321" });
    t.api.openSocket("ws://127.0.0.1:41321/ws?app=local", true);
    const sock = t.sockets.at(-1);
    sock.message('i ' + JSON.stringify({ id: "112233aabbcc", app: "Beam App", rec: true, recChannels: "input logcat", keep: false, inspect: false }));
    sock.message("f beam+key/with=special");
    await t.drawFrame(sock, "BEAM_PIXELS");

    let tries = 0;
    const recBytes = new Uint8Array([0x50, 0x4b, 3, 4, 9, 8, 7, 6]);
    t.setFetch(async () => {
      tries++;
      if (tries === 1) return { ok: false, status: 404, arrayBuffer: async () => new ArrayBuffer(0) };
      return { ok: true, status: 200, arrayBuffer: async () => recBytes.buffer.slice(0) };
    });

    t.$("reportRec").checked = true;
    const clickPromise = t.$("reportBtn").click();
    await asked(sock);
    sock.message("r rec: saved fedcba987654");
    await clickPromise;

    assert.equal(t.fetchCalls.length, 2, "beam recording retried once after 404");
    for (const c of t.fetchCalls) {
      assert.equal(c.url, "http://127.0.0.1:41321/beam/sessions/112233aabbcc/recordings/fedcba987654?key=beam%2Bkey%2Fwith%3Dspecial");
      assert(!c.url.includes("api/sessions"), "must not hit hosting api/sessions route");
      assert(!c.url.includes("host-secret-token"), "must not leak hosting token to local agent");
      assert.deepEqual({ ...c.init }, { mode: "cors", credentials: "omit" }, "beam fetch uses CORS without hosting cookies");
    }
    const z = await t.lastZip();
    assert.deepEqual(Array.from(z["recording.apkrec"]), Array.from(recBytes));
    assert.equal(t.$("reportTrace").hidden, true, "beam session keeps hosted trace link hidden");

    // 3. Switching to a new Beam session clears the previous sessionKey so a missing `f` never reuses it
    //    and never falls back to the hosting page's api/sessions route.
    t.fetchCalls.length = 0;
    t.api.openSocket("ws://127.0.0.1:41321/ws?app=local2", true);
    const sock2 = t.sockets.at(-1);
    assert.equal(t.api.getSessionKey(), "", "sessionKey cleared on new socket");
    sock2.message('i ' + JSON.stringify({ id: "998877665544", app: "Beam App 2", rec: true, keep: false, inspect: false }));
    await t.drawFrame(sock2, "BEAM_PIXELS_2");

    const click2 = t.$("reportBtn").click();
    await asked(sock2);
    sock2.message("r rec: saved aaaaaaaaaaaa");
    await click2;
    assert.equal(t.fetchCalls.length, 0, "missing beam key must not reuse prior key or poll hosting api/sessions");
    const z2 = await t.lastZip();
    assert(!("recording.apkrec" in z2));
  }

  // 4. Permanent refusals (401/403/405) stop polling immediately, while transient proxy errors (e.g. 503) retry.
  {
    const t = makeTab();
    t.api.start();
    const sock = t.sockets.at(-1);
    sock.message('i ' + JSON.stringify({ id: "deadbeefcafe", app: "App", rec: true, inspect: false }));
    await t.drawFrame(sock, "PIXELS");
    t.setFetch(async () => ({ ok: false, status: 403, arrayBuffer: async () => new ArrayBuffer(0) }));
    t.$("reportRec").checked = true;
    const clickPromise = t.$("reportBtn").click();
    await asked(sock);
    sock.message("r rec: saved 000011112222");
    await clickPromise;
    assert.equal(t.fetchCalls.length, 1, "permanent 403 stops retry loop");

    t.fetchCalls.length = 0;
    let tries = 0;
    const recBytes = new Uint8Array([0x50, 0x4b, 3, 4, 7, 7]);
    t.setFetch(async () => {
      tries++;
      if (tries === 1) return { ok: false, status: 503, arrayBuffer: async () => new ArrayBuffer(0) };
      return { ok: true, status: 200, arrayBuffer: async () => recBytes.buffer.slice(0) };
    });
    const clickRetry = t.$("reportBtn").click();
    await asked(sock);
    sock.message("r rec: saved 000033334444");
    await clickRetry;
    assert.equal(t.fetchCalls.length, 2, "transient 503 retries and succeeds");
    const z = await t.lastZip();
    assert.deepEqual(Array.from(z["recording.apkrec"]), Array.from(recBytes));
  }
}

process.exitCode = 1;  // until all have passed: Node ends with 0 when a test waits for nothing
process.on("beforeExit", () => { if (process.exitCode) console.error("report isolation: a test waited for something that never came"); });
(async () => {
  await testSessionSwitchIsolation();
  await testPromoteDoesNotCapturePreviousSessionPixels();
  await testSessionSwitchDuringPendingCaptureAborts();
  await testRecordingDownloadRouting();
  process.exitCode = 0;
  console.log("report isolation: ok");
})().catch(e => {
  console.error(e);
  process.exit(1);
});
