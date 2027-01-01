// Run serve.html's actual frame handlers on a simulated display. No browser, server or real timers.
const assert = require("node:assert/strict");
const vm = require("node:vm");
const path = require("node:path");
const html = require("node:fs").readFileSync(path.join(__dirname,
  "../runtime/src/main/resources/dev/apksim/serve/serve.html"), "utf8");
const page = html.split("<script>")[1].split("</script>")[0];
new vm.Script(page); // check syntax of the whole page too
const frames = page.slice(page.indexOf("let chain = Promise.resolve()"), page.indexOf("// The size the stream is shown"));
const visibility = page.slice(page.indexOf('document.addEventListener("visibilitychange"'), page.indexOf('$("share").onclick'));

function tab(codec, rtt, enabled = true) {
  let time = 0, ticks = [], id = 0, acks = 0, closed = 0, change;
  const draws = [];
  function image(n, timestamp) {
    let live = true;
    return {n, timestamp, close() { assert(live, "closed twice"); live = false; closed++; }};
  }
  const env = {
    now: () => time, performance: {now: () => time}, window: {},
    document: {hidden: false, addEventListener(name, fn) { change = fn; }},
    params: new URLSearchParams(enabled ? "" : "playout=0"),
    ws: {viewportSent: "0 0"}, ended: false, onHome: false, overlay() {}, showOwner() {}, opusSock: null,
    canvas: {}, fit() {}, fillFrame() {}, getMacArm() {},
    frameW: 64, frameH: 64, streamW: 0, streamH: 0, clearTimeout, setInterval() {},
    send(msg) { assert.equal(msg, "ack"); acks++; },
    requestAnimationFrame(fn) { ticks.push(fn); },
    ctx: {drawImage(img) { draws.push([time, img.n]); }},
    VideoDecoder: class {
      constructor({output}) { this.output = output; }
      configure() { this.state = "configured"; }
      decode(chunk) { this.output(image(id, chunk.timestamp)); }
      close() { this.state = "closed"; }
    },
    EncodedVideoChunk: class { constructor(init) { Object.assign(this, init); } },
    Blob, createImageBitmap: async () => image(id),
  };
  const api = vm.runInNewContext(frames + visibility + `
    mode = "${codec}"; bestRtt = ${rtt};
    ({receive: b => { onFrame(b, ws); return chain; }, stop: () => socketClosed(ws),
      sync: offset => {clockOffset = offset;}, stats: window.apksimStats})
  `, env);
  return {
    draws, stats: api.stats, sync: api.sync,
    reconnect() {
      api.stop();
      env.ws = {viewportSent: "0 0"};
    },
    async arrive(t, source, still = false, width = 64) {
      time = t;
      const buf = new ArrayBuffer(25), dv = new DataView(buf);
      dv.setInt32(0, width); dv.setInt32(4, 64);
      dv.setBigInt64(8, BigInt((source + 5000) * 1000));  // clocks differ
      dv.setUint8(20, still ? 2 : id ? 0 : 1);
      id++;
      await api.receive(buf);
      assert.equal(acks, id, "ack at decode, independent of presentation");
      assert(api.stats().queuedFrames <= 8);
    },
    tick(t) {
      time = t;
      const due = ticks; ticks = [];
      for (const fn of due) fn(t);
    },
    hide(hidden) { env.document.hidden = hidden; change(); },
    stop() {
      api.stop();
      assert.equal(closed, id, "every picture released");
      assert.equal(api.stats().queuedFrames, 0);
    }
  };
}

// 100 Hz, a 10 ms link with an extra 24 ms every eighth frame. TCP delivers the
// following frames in order as one burst. Count empty refreshes after the estimator fills.
async function motion(codec, enabled, rtt) {
  const s = tab(codec, rtt, enabled);
  let arrival = 0, tick = 5;
  for (let i = 0; i < 200; i++) {
    const source = i * 10;
    arrival = Math.max(arrival, source + 10 + (i % 8 === 5 ? 24 : 0));
    for (; tick < arrival; tick += 10) s.tick(tick);
    if (i === 80) s.sync(5000);
    await s.arrive(arrival, source);
  }
  const stats = s.stats();
  assert.equal(stats.playoutMs, enabled ? Math.min(50, rtt + 24) : 0);
  if (enabled) assert.equal(stats.jitterMs, 24);
  for (; tick < 2200; tick += 10) s.tick(tick);
  assert.equal(s.stats().playoutMs, 0);
  assert.equal(s.draws.at(-1)[1], 200, "tail drained");
  const shown = s.draws.filter(([t]) => t >= 605 && t < 1905);
  for (const [i, [t, n]] of shown.entries()) {
    if (i) assert(n > shown[i-1][1], "no reversal");
    assert(t - (n-1)*10 <= 70, "10 ms link + 50 ms buffer + one refresh");
  }
  await s.arrive(2300, 2290);
  s.tick(2305);
  assert.deepEqual(s.draws.at(-1), [2305, 201], "immediate feedback after idle");
  s.stop();
  return 130 - shown.length;
}

(async () => {
  for (const codec of ["jpeg", "h264", "vp9"]) {
    const old = await motion(codec, false, 10);
    const buffered = await motion(codec, true, 10);
    const capped = await motion(codec, true, 90);
    console.log(codec, "empty refreshes of 130:", {old, buffered, capped});
    assert(old > 0 && buffered === 0 && capped === 0);
  }
  // Smooth remote link. A high RTT is still part of the planned budget, but
  // building it all at once would freeze the fourth frame for five refreshes.
  const remote = tab("h264", 90);
  for (const [start, sourceStart] of [[0, 0], [500, 600], [1200, 1300]]) {
    const before = remote.draws.length;
    for (let i = 0; i < 50; i++) {
      const t = start + i * 10;
      await remote.arrive(t, sourceStart + i * 10);
      remote.tick(t + 1);
    }
    const draws = remote.draws.slice(before);
    assert.equal(draws[0][0], start + 1, "first refresh after reset");
    for (let i = 1; i < draws.length; i++) {
      assert(draws[i][0] - draws[i-1][0] <= 20, "no multi-refresh pause while filling");
    }
    assert.equal(remote.stats().jitterMs, 0);
    assert.equal(remote.stats().playoutMs, 50);
    assert.equal(draws.at(-1)[0], start + 491);
    assert.equal(remote.stats().queuedFrames, 5);
    if (start === 500) remote.tick(1100); // drain before the idle restart
  }
  remote.stop();

  // A 60 Hz display with a 120 Hz stream. Keep up by skipping old frames.
  const slow = tab("vp9", 90);
  let peak = 0;
  for (let i = 0; i < 240; i++) {
    const t = Math.round(i * 1000 / 120);
    await slow.arrive(t, t);
    peak = Math.max(peak, slow.stats().queuedFrames);
    if (i % 2) slow.tick(t + 1);
  }
  assert.equal(peak, 8);
  assert.equal(slow.draws.length, 120);
  for (const [t, n] of slow.draws) {
    assert(t - Math.round((n-1) * 1000 / 120) <= 67, "50 ms plus one display refresh");
  }
  slow.stop();

  // A pair arriving before one refresh gets a grace period. If the extra
  // frame persists across nine refreshes, discard it even before it is 50 ms old.
  const behind = tab("jpeg", 1);
  await behind.arrive(0, 0);
  for (let i = 1; i <= 10; i++) {
    await behind.arrive(i * 10, i * 10);
    behind.tick(i * 10 + 2);
    assert.equal(behind.draws.at(-1)[1], i < 10 ? i : 11);
  }
  assert.equal(behind.stats().queuedFrames, 0);
  behind.stop();

  // A new size or socket supersedes buffered pictures even with a pending refresh.
  for (const resize of [false, true]) {
    const change = tab("jpeg", 90);
    for (let i = 0; i < 40; i++) {
      await change.arrive(i * 10, i * 10);
      change.tick(i * 10 + 1);
    }
    assert.equal(change.stats().queuedFrames, 5);
    if (!resize) change.reconnect();
    await change.arrive(400, 400, false, resize ? 128 : 64);
    change.tick(401);
    assert.deepEqual(change.draws.at(-1), [401, 41]);
    assert.equal(change.stats().queuedFrames, 0);
    change.stop();
  }

  // No initial clock sample, no extra delay. A slow stream also bypasses buffering.
  for (const [rtt, gap] of [[Infinity, 10], [90, 80]]) {
    const idle = tab("jpeg", rtt);
    for (let i = 0; i < 12; i++) {
      await idle.arrive(i * gap, i * gap);
      idle.tick(i * gap + 1);
      assert.equal(idle.draws.length, i + 1);
      assert.equal(idle.stats().playoutMs, 0);
    }
    idle.stop();
  }

  // The delay shrinks again after a burst ages out. A timestamp discontinuity starts fresh.
  const recovery = tab("vp9", 8);
  for (let i = 0; i < 80; i++) {
    const t = i * 10;
    await recovery.arrive(t + (i % 2 && i < 20 ? 8 : 0), t);
    recovery.tick(t + 9);
    if (i === 15) assert.equal(recovery.stats().playoutMs, 16);
  }
  assert.equal(recovery.stats().playoutMs, 8);
  await recovery.arrive(800, 0);
  recovery.tick(801);
  assert.deepEqual(recovery.draws.at(-1), [801, 81]);
  recovery.stop();

  const s = tab("h264", 80);
  for (let i = 0; i < 16; i++) await s.arrive(i * 8, i * 8);
  assert.equal(s.stats().queuedFrames, 8);
  await s.arrive(123, 120, true);
  s.tick(125);
  assert.equal(s.stats().stills, 1, "settled PNG supersedes queued video");
  s.tick(200);
  assert.deepEqual(s.draws, [[125, 17]]);
  for (let i = 0; i < 12; i++) await s.arrive(220 + i * 8, 200 + i * 8);
  s.hide(true);
  assert.equal(s.stats().queuedFrames, 1);
  s.hide(false);
  s.tick(310);
  assert.deepEqual(s.draws.at(-1), [310, 29]);
  await s.arrive(320, 300);
  s.stop();
  s.tick(330);
  assert.equal(s.draws.length, 2, "no draw after disconnect");
})().catch(e => { console.error(e); process.exitCode = 1; });
