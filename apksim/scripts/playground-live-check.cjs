// Offline lifecycle check for the live sample client, including a rejected VP9 decoder.
const assert = require("node:assert/strict");
const sockets = [], elements = new Map();
function element(id) {
  if (!elements.has(id)) elements.set(id, {
    hidden: id === "stream", dataset: {},
    style: {setProperty(name, value){ this[name] = value; }},
    classList: {add(){}, remove(){}, replace(){}, toggle(){}},
    querySelectorAll: () => [], querySelector: element, contains: () => true,
    focus(){ document.activeElement = this; }, setAttribute(){}, getContext: () => ({clearRect(){}, drawImage(){}}),
  });
  return elements.get(id);
}
global.document = {getElementById:element, querySelector:element, body:{}, hasFocus:() => true};
global.window = {addEventListener(){}};
global.cancelAnimationFrame = () => {};
const timers = new Map(); // delay -> the last callback set with it
global.setTimeout = (fn, ms) => { timers.set(ms, fn); return ms; };
global.clearTimeout = ms => { timers.delete(ms); };
function fire(ms) {
  const fn = timers.get(ms);
  assert(fn, "no timer of " + ms + " ms");
  timers.delete(ms);
  fn();
}
const settle = () => new Promise(setImmediate);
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
  assert(timers.has(12000));
  first.onopen();
  assert(!timers.has(12000), "the wait for the socket must not end a session that opened");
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

  // A refused handshake gets one more try after a pause, then the preview: a paused service is not hammered.
  function refuse(socket) {
    socket.readyState = 3;
    socket.onerror();
    socket.onclose({code:1006});
  }
  refuse(sockets[2]);
  phase(1, "Trying once more");
  await settle();
  assert.equal(sockets.length, 3, "pause before the retry");
  fire(2000);
  await settle();
  assert.equal(sockets.length, 4);
  refuse(sockets[3]);
  previewActive();
  await settle();
  assert.equal(sockets.length, 4, "one retry per click");

  // A container that hangs while starting: the socket never opens, and the retry waits longer than the first try.
  await element("live").onclick();
  assert(element("unavailable").hidden);
  sockets[4].readyState = 0;
  fire(12000);
  phase(1, "Trying once more");
  fire(2000);
  await settle();
  assert.equal(sockets.length, 6);
  sockets[4].onopen(); // The abandoned socket cannot advance the retry.
  phase(1, "Trying once more");
  assert(timers.has(35000) && !timers.has(20000));
  sockets[5].onopen();
  phase(2, "Launching ComposeApp");
  sockets[5].readyState = 3;
  fire(20000);
  previewActive();

  // Stop during the pause cancels the retry.
  await element("live").onclick();
  refuse(sockets[6]);
  element("end").onclick();
  assert(!timers.has(2000));
  await settle();
  assert.equal(sockets.length, 7);
  assert(!element("live").hidden && element("unavailable").hidden);

  // The decoder fallback of a retry does not earn another one.
  await element("live").onclick();
  refuse(sockets[7]);
  fire(2000);
  await settle();
  sockets[8].onopen();
  sockets[8].onmessage({data:"c vp9"});
  sockets[8].onmessage({data:new ArrayBuffer(24)});
  sockets[8].close();
  await settle();
  assert(sockets[9].url.endsWith("/jpeg"));
  refuse(sockets[9]);
  previewActive();

  // A session that breaks after its first frame is not restarted.
  await element("live").onclick();
  element("stream").hidden = false;
  element(".glass").hidden = true;
  sockets[10].readyState = 3;
  sockets[10].onclose({code:1006});
  previewActive();

  // Open but no first frame: the app is stopped, and the retry waits for its socket to close.
  const studio = element(".studio"), field = {};
  await element("live").onclick();
  sockets[11].onopen();
  studio.contains = el => el !== field;
  document.activeElement = field; // The visitor went on to the form below: a retry leaves the focus there.
  fire(20000);
  assert.deepEqual(sockets[11].sent, ["stop"]);
  phase(1, "Closing the last session");
  await settle();
  assert.equal(sockets.length, 12);
  sockets[11].close();
  await settle();
  fire(2000);
  await settle();
  assert.equal(sockets.length, 13);
  assert.equal(document.activeElement, field);
  refuse(sockets[12]);
  previewActive();
  assert.equal(document.activeElement, field);

  // Offline: nothing to retry.
  await element("live").onclick();
  Object.defineProperty(globalThis, "navigator", {value:{onLine:false}, configurable:true});
  refuse(sockets[13]);
  previewActive();
  await element("live").onclick();
  previewActive();
  assert.equal(sockets.length, 14);
  Object.defineProperty(globalThis, "navigator", {value:{onLine:true}, configurable:true});

  delete global.WebSocket;
  await element("live").onclick();
  previewActive();
  await settle();
  assert.equal(sockets.length, 14);
})().catch(e => { console.error(e); process.exitCode = 1; });
