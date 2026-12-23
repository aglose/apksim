// The preview stays local until a visitor asks for a fresh, remote ComposeApp session.
(() => {
  const endpoint = "wss://apksim-demo-ops3kgxa3q-uc.a.run.app";
  const $ = id => document.getElementById(id);
  const studio = document.querySelector(".studio"), preview = studio.querySelector(".glass");
  const canvas = $("stream"), ctx = canvas.getContext("2d"), status = $("connection");
  const unavailable = $("unavailable");
  const local = studio.querySelectorAll(".tools [data-action]:not(.expand)");
  const remote = [$("previous"), $("turn"), $("night")];
  let active, clearStatus, pointer, move, scroll, wheel = 0;
  let released;

  function progress(step, title, detail) {
    $("stages").dataset.step = step;
    $("phase").textContent = title;
    $("detail").textContent = detail;
  }

  function send(cmd) {
    if (active?.socket?.readyState === WebSocket.OPEN) active.socket.send(cmd);
  }

  function finish(message, usePreview = false) {
    const session = active;
    if (!session) return;
    active = null;
    pointer = null;
    cancelAnimationFrame(move);
    cancelAnimationFrame(scroll);
    wheel = 0;
    clearTimeout(session.timer);
    if (session.socket?.readyState === 1) {
      // Let the instance release the app before Cloud Run suspends its CPU.
      released = new Promise(resolve => {
        const timeout = setTimeout(() => { session.socket.close(); resolve(); }, 15000);
        session.socket.onclose = () => { clearTimeout(timeout); resolve(); };
      }).then(() => { released = null; });
      session.socket.send("stop");
    } else session.socket?.close();
    if (session.decoder && session.decoder.state !== "closed") session.decoder.close();
    studio.classList.remove("connected", "connecting", "landscape");
    preview.hidden = preview.inert = $("live").hidden = false;
    canvas.hidden = $("end").hidden = true;
    for (const el of local) el.hidden = false;
    for (const el of remote) el.hidden = true;
    ctx.clearRect(0, 0, canvas.width, canvas.height);
    status.textContent = message;
    if (usePreview && unavailable) {
      // Cloud Run may reject the handshake before any budget or capacity reason reaches the browser.
      status.hidden = true;
      unavailable.hidden = false;
    } else {
      clearStatus = setTimeout(() => { status.hidden = true; $("hint").hidden = false; }, 6000);
    }
    if (document.hasFocus() && (document.activeElement === document.body || studio.contains(document.activeElement)))
      $("live").focus({preventScroll:true});
  }

  function draw(session, image) {
    if (session === active) {
      const w = image.displayWidth || image.width, h = image.displayHeight || image.height;
      if (canvas.width !== w || canvas.height !== h) {
        canvas.width = w;
        canvas.height = h;
        studio.style.setProperty("--stream-ratio", String(w / h));
        studio.classList.toggle("landscape", w > h);
      }
      ctx.drawImage(image, 0, 0);
      if (canvas.hidden) {
        clearTimeout(session.timer);
        studio.classList.replace("connecting", "connected");
        canvas.hidden = false;
        preview.hidden = true;
        for (const el of remote) el.hidden = false;
        status.textContent = "Live APK · Cloud Run · 5 min max";
        if (document.activeElement === $("end")) canvas.focus({preventScroll:true});
      }
      send("ack");
    }
    image.close();
  }

  async function start(jpeg = false, retry = false, pause = retry) {
    if (active) return;
    const session = active = {jpeg:Promise.resolve()};
    clearTimeout(clearStatus);
    if (unavailable) unavailable.hidden = true;
    studio.classList.add("connecting");
    preview.inert = $("hint").hidden = $("live").hidden = true;
    status.hidden = $("end").hidden = false;
    status.textContent = "Live demo · Use sample data only";
    $("night").setAttribute("aria-pressed", "false");
    for (const el of local) el.hidden = true;
    // finish() left the focus on Run if the visitor was here. A retry must not take it from another field.
    if (!retry || document.activeElement === $("live")) $("end").focus({preventScroll:true});
    const giveUp = () => finish("Live unavailable. Web preview active.", true);
    const failed = () => {
      if (active !== session) return;
      // A container can hang while it starts. A new request can get another one, so try once more before giving up.
      if (retry || !canvas.hidden) return giveUp();
      finish("Trying once more…");
      start(jpeg, true);
    };
    if (typeof WebSocket !== "function" || globalThis.navigator?.onLine === false) return giveUp();
    if (released) {
      progress(1, jpeg ? "Switching video formats" : "Closing the last session",
        jpeg ? "We’ll restart the app with a stream your browser can display." :
               "We’re waiting for the previous app to exit before starting a new one.");
      await released;
      if (active !== session) return;
    }
    if (pause) {
      progress(1, "Trying once more", "The first try didn’t get through. This one can take up to a minute.");
      await new Promise(resolve => { session.timer = setTimeout(resolve, 2000); });
      if (active !== session) return;
    } else progress(1, "Connecting to Cloud Run", "We’re requesting a Docker container for your live session.");
    // The socket opens when the container is ready: normally 3-6 s, and Cloud Run allows a slow one 30 s.
    session.timer = setTimeout(failed, retry ? 35000 : 12000);
    const fallback = () => {
      if (active !== session) return;
      finish("Switching video formats…");
      start(true, retry, false);
    };
    const video = !jpeg && typeof VideoDecoder === "function";
    let socket;
    try { socket = session.socket = new WebSocket(endpoint + (video ? "/vp9" : "/jpeg")); }
    catch { return failed(); }
    socket.binaryType = "arraybuffer";
    socket.onopen = () => {
      if (active !== session) return;
      clearTimeout(session.timer);
      session.timer = setTimeout(failed, 20000);
      progress(2, "Launching ComposeApp", "apksim is starting the sample APK in your Docker container.");
    };
    socket.onerror = failed;
    socket.onclose = event => {
      if (active !== session) return;
      if (canvas.hidden || event.code !== 1000) failed();
      else finish("Session ended. Start again anytime.");
    };
    socket.onmessage = ({data}) => {
      if (active !== session) return;
      if (typeof data === "string") {
        if (data === "rate") return finish("Input too fast. Start again anytime.");
        if (data === "limit") return finish("Stream limit reached. Start again anytime.");
        if (data !== "c vp9" && data !== "c jpeg") return;
        session.video = data === "c vp9";
        if (canvas.hidden)
          progress(3, "Opening the live stream", "Your browser is waiting for the app’s first frame.");
        return;
      }
      // FrameStream sends a 20-byte header. VP9 adds a keyframe flag before the encoded data.
      if (!session.video) {
        session.jpeg = session.jpeg.then(() => createImageBitmap(new Blob([data.slice(20)], {type:"image/jpeg"})))
          .then(image => draw(session, image)).catch(failed);
        return;
      }
      try {
        if (!session.decoder) {
          session.decoder = new VideoDecoder({output:image => draw(session, image), error:fallback});
          session.decoder.configure({codec:"vp09.00.41.08", optimizeForLatency:true});
        }
        const view = new DataView(data);
        session.decoder.decode(new EncodedVideoChunk({type:view.getUint8(20) ? "key" : "delta",
          timestamp:Number(view.getBigUint64(8)), data:new Uint8Array(data, 21)}));
      } catch { fallback(); }
    };
  }

  $("live").onclick = () => start();
  $("end").onclick = () => finish("Session stopped. Back to the preview.");
  $("previous").onclick = () => send("back");
  $("turn").onclick = () => send("rotate right");
  $("night").onclick = () => {
    const dark = $("night").getAttribute("aria-pressed") !== "true";
    $("night").setAttribute("aria-pressed", String(dark));
    send(dark ? "appearance dark" : "appearance light");
  };
  window.addEventListener("pagehide", () => finish("Session stopped."));
  const frame = window.frameElement;
  if (frame) {
    const link = frame.closest(".hero")?.querySelector(".run-live");
    if (link) link.onclick = e => {
      if (e.ctrlKey || e.metaKey || e.shiftKey || e.altKey) return;
      e.preventDefault();
      frame.scrollIntoView({block:"center"});
      start();
    };
  }

  function point(e) {
    const rect = canvas.getBoundingClientRect();
    const scale = (offset, size, pixels) => Math.max(0, Math.min(pixels - 1, Math.floor(offset * pixels / size)));
    return scale(e.clientX - rect.left - canvas.clientLeft, canvas.clientWidth, canvas.width) + " " +
           scale(e.clientY - rect.top - canvas.clientTop, canvas.clientHeight, canvas.height);
  }
  canvas.onpointerdown = e => {
    if (!e.isPrimary || e.button !== 0) return;
    canvas.focus({preventScroll:true});
    pointer = e.pointerId;
    canvas.setPointerCapture(pointer);
    send("touch down " + point(e));
  };
  canvas.onpointermove = e => {
    if (pointer !== e.pointerId) return;
    cancelAnimationFrame(move);
    move = requestAnimationFrame(() => send("touch move " + point(e)));
  };
  canvas.onpointerup = canvas.onpointercancel = e => {
    if (pointer !== e.pointerId) return;
    cancelAnimationFrame(move);
    pointer = null;
    send((e.type === "pointerup" ? "touch up " : "touch cancel ") + point(e));
  };
  canvas.onwheel = e => {
    e.preventDefault();
    wheel += e.deltaY * (e.deltaMode === 1 ? 40 : e.deltaMode === 2 ? 800 : 1);
    cancelAnimationFrame(scroll);
    scroll = requestAnimationFrame(() => {
      if (Math.abs(wheel) < 1) return;
      send("wheel " + point(e) + " " + Math.max(-50, Math.min(50, -wheel / 100)).toFixed(2));
      wheel = 0;
    });
  };
  const keys = {Enter:"ENTER", Backspace:"DEL", ArrowLeft:"DPAD_LEFT", ArrowRight:"DPAD_RIGHT",
                ArrowUp:"DPAD_UP", ArrowDown:"DPAD_DOWN", " ":"SPACE"};
  canvas.onkeydown = e => {
    if (e.ctrlKey || e.altKey || e.metaKey) return;
    if (keys[e.key]) send("key " + keys[e.key]);
    else if (/^[!-~]$/.test(e.key)) send("type " + e.key);
    else return;
    e.preventDefault();
  };
})();
