// Offline lifecycle check for the live sample client, including a rejected VP9 decoder.
const assert = require("node:assert/strict");
const sockets = [], elements = new Map();
function element(id) {
  if (!elements.has(id)) elements.set(id, {
    hidden: id === "stream",
    classList: {add(){}, remove(){}, replace(){}, toggle(){}},
    querySelectorAll: () => [], querySelector: element, contains: () => true,
    focus(){}, setAttribute(){}, getContext: () => ({clearRect(){}, drawImage(){}}),
  });
  return elements.get(id);
}
global.document = {getElementById:element, querySelector:element};
global.window = {addEventListener(){}};
global.cancelAnimationFrame = () => {};
global.setTimeout = () => {};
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
  first.onmessage({data:"c vp9"});
  first.onmessage({data:new ArrayBuffer(24)});
  assert.deepEqual(first.sent, ["stop"]);
  await Promise.resolve();
  assert.equal(sockets.length, 1, "wait for the old app to exit before JPEG fallback");
  first.close();
  await Promise.resolve();
  const second = sockets[1];
  assert(second.url.endsWith("/jpeg"));
  element("turn").onclick();
  element("end").onclick();
  assert.deepEqual(second.sent, ["rotate right", "stop"]);
  assert(!element(".glass").hidden && !element("live").hidden);
  const restart = element("live").onclick();
  await Promise.resolve();
  assert.equal(sockets.length, 2);
  second.close();
  await restart;
  assert.equal(sockets.length, 3);
  sockets[2].close();
  assert(!element("live").hidden);
})().catch(e => { console.error(e); process.exitCode = 1; });
