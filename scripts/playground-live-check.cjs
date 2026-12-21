// Offline lifecycle check for the live sample client, including a rejected VP9 decoder.
const assert = require("node:assert/strict");
const sockets = [], elements = new Map();
function element(id) {
  if (!elements.has(id)) elements.set(id, {
    hidden: id === "stream", dataset: {},
    style: {setProperty(name, value){ this[name] = value; }},
    classList: {add(){}, remove(){}, replace(){}, toggle(){}},
    querySelectorAll: () => [], querySelector: element, contains: () => true,
    focus(){}, setAttribute(){}, getContext: () => ({clearRect(){}, drawImage(){}}),
  });
  return elements.get(id);
}
global.document = {getElementById:element, querySelector:element};
global.window = {addEventListener(){}};
global.cancelAnimationFrame = () => {};
let timeout;
global.setTimeout = (fn, ms) => { if (ms === 20000) timeout = fn; };
global.VideoDecoder = class { configure(){throw Error("unsupported")} close(){} };
global.WebSocket = class {
  static OPEN = 1;
  constructor(url) { this.url = url; this.sent = []; this.readyState = 1; sockets.push(this); }
  send(cmd) { this.sent.push(cmd); }
  close() { this.readyState = 3; this.onclose({code:1000}); }
};
require("../website/assets/playground/live.js");
(async () => {
  assert.equal(sockets.length, 0);
  await element("live").onclick();
  const first = sockets[0];
  assert(first.url.endsWith("/vp9"));
  function phase(step, title) {
    assert.equal(Number(element("stages").dataset.step), step);
    assert.equal(element("phase").textContent, title);
    assert(element("detail").textContent);
    assert(element(".glass").inert && element("stream").hidden);
  }
  phase(1, "Connecting to Cloud Run");
  assert.match(element("detail").textContent, /Docker/);
  first.onopen();
  phase(2, "Launching ComposeApp");
  first.onmessage({data:"c vp9"});
  phase(3, "Opening the live stream");
  first.onmessage({data:new ArrayBuffer(24)});
  assert.deepEqual(first.sent, ["stop"]);
  await Promise.resolve();
  assert.equal(sockets.length, 1, "wait for the old app to exit before JPEG fallback");
  phase(1, "Switching video formats");
  first.close();
  await new Promise(setImmediate);
  const second = sockets[1];
  assert(second.url.endsWith("/jpeg"));
  phase(1, "Connecting to Cloud Run");
  first.onopen(); // A late callback from the failed decoder's session cannot advance the new one.
  phase(1, "Connecting to Cloud Run");
  second.onopen();
  phase(2, "Launching ComposeApp");
  second.onmessage({data:"c jpeg"});
  phase(3, "Opening the live stream");
  global.createImageBitmap = async () => ({width:600, height:1140, close(){}});
  second.onmessage({data:new ArrayBuffer(24)});
  await new Promise(setImmediate);
  assert(!element("stream").hidden && element(".glass").hidden);
  assert.equal(second.sent[0], "ack");
  assert.equal(Number(element(".studio").style["--stream-ratio"]), 600/1140);
  element("turn").onclick();
  element("end").onclick();
  assert.deepEqual(second.sent, ["ack", "rotate right", "stop"]);
  assert(!element(".glass").hidden && !element("live").hidden);
  const restart = element("live").onclick();
  await Promise.resolve();
  assert.equal(sockets.length, 2);
  phase(1, "Closing the last session");
  second.close();
  await restart;
  assert.equal(sockets.length, 3);
  function previewActive() {
    assert(!element("live").hidden && element("end").hidden);
    assert(!element(".glass").hidden && !element(".glass").inert);
    assert(element("stream").hidden && !element("unavailable").hidden);
  }

  // A disabled service can only signal a failed handshake. No automatic reconnect.
  sockets[2].readyState = 3;
  sockets[2].onerror();
  sockets[2].onclose({code:1006});
  previewActive();
  await Promise.resolve();
  assert.equal(sockets.length, 3);

  await element("live").onclick();
  assert(element("unavailable").hidden);
  sockets[3].readyState = 0;
  timeout();
  previewActive();

  await element("live").onclick();
  element("stream").hidden = false;
  element(".glass").hidden = true;
  sockets[4].readyState = 3;
  sockets[4].onclose({code:1006});
  previewActive();

  delete global.WebSocket;
  await element("live").onclick();
  previewActive();
  assert.equal(sockets.length, 5);
})().catch(e => { console.error(e); process.exitCode = 1; });
