"""One short-lived sample session. Only the WebSocket gateway listens outside loopback."""
import asyncio
import json
from http import HTTPStatus
import os
from pathlib import Path
import re
import time
from urllib.request import build_opener, ProxyHandler

from websockets.asyncio.client import connect
from websockets.asyncio.server import serve
from websockets.exceptions import ConnectionClosed

# Never pass through a path, query, header or arbitrary command from a visitor.
COMMAND = re.compile(
    r"ack|key|back|appearance (?:dark|light)|rotate (?:left|right)|"
    r"touch (?:down|move|up|cancel) [0-9]{1,4} [0-9]{1,4}|"
    r"wheel [0-9]{1,4} [0-9]{1,4} -?[0-9]{1,2}(?:\.[0-9]{1,2})?|"
    r"key (?:DEL|ENTER|SPACE|DPAD_LEFT|DPAD_RIGHT|DPAD_UP|DPAD_DOWN|TAB)|"
    r"type [ -~]{1,64}"
)
ORIGIN = os.environ.get("DEMO_ORIGIN", "https://apksim.dev")
LIMIT = 48 * 1024 * 1024
CGROUP = Path("/sys/fs/cgroup")


def memory():
    """MiB charged to this container, including its server and gateway."""
    try:
        v2 = (CGROUP / "memory.current").exists()
        root = CGROUP if v2 else CGROUP / "memory"
        total = int((root / ("memory.current" if v2 else "memory.usage_in_bytes")).read_text())
        stat = dict(line.split() for line in (root / "memory.stat").read_text().splitlines())
        return {"total": total >> 20, "working": (total - int(stat["inactive_file"])) >> 20,
                "anon": int(stat["anon" if v2 else "rss"]) >> 20}
    except (OSError, ValueError, KeyError):
        return {}


async def session(browser, app):
    start = time.monotonic()
    sent = frames = 0
    peak = {}
    before = memory()

    async def measure():
        reported = False
        while True:
            for k, v in memory().items():
                peak[k] = max(v, peak.get(k, 0))
            if not reported and time.monotonic() - start >= 10:
                print(json.dumps(dict(event="active", memory=memory(), peak=peak)))
                reported = True
            await asyncio.sleep(.25)

    async def inputs(sim):
        count = 0
        since = start
        async for cmd in browser:
            if cmd == "stop":
                return
            if time.monotonic() - since >= 1:
                count, since = 0, time.monotonic()
            count += 1
            if count > 240 or not isinstance(cmd, str) or not COMMAND.fullmatch(cmd):
                return
            await sim.send(cmd)

    async def display(sim):
        nonlocal sent, frames
        async for msg in sim:
            if isinstance(msg, bytes):
                if sent + len(msg) > LIMIT:
                    await browser.send("limit")
                    return
                sent += len(msg)
                frames += 1
                await browser.send(msg)
            elif msg in ("c vp9", "c jpeg"):
                await browser.send(msg)
            elif msg.startswith("x "):
                return

    codec = "vp9" if browser.request.path == "/vp9" else "jpeg"
    url = f"ws://127.0.0.1:8091/ws?app={app}&codec={codec}"
    try:
        async with asyncio.timeout(300), connect(url, proxy=None, compression=None, ping_interval=None,
                                                  close_timeout=1, max_size=4 << 20) as sim:
            tasks = [asyncio.create_task(f(sim)) for f in (inputs, display)]
            tasks.append(asyncio.create_task(measure()))
            try:
                await asyncio.wait(tasks, return_when=asyncio.FIRST_COMPLETED)
            finally:
                for task in tasks:
                    task.cancel()
                await asyncio.gather(*tasks, return_exceptions=True)
    except (TimeoutError, ConnectionClosed):
        pass
    finally:
        print(json.dumps(dict(event="demo", seconds=round(time.monotonic() - start, 2),
                              frames=frames, bytes=sent, before=before, peak=peak, end=memory())))


async def main():
    process = await asyncio.create_subprocess_exec(
        "apksim", "serve", "--port", "8091", "--apps", "/work/apps.txt", "--max", "1",
        "--warm", "off", "--warm-standby", "0", "--idle", "60", "--rejoin-grace", "0",
        "--no-shell", "--bitrate", "1400", "--quality", "78", "--in-flight", "4",
        stderr=asyncio.subprocess.PIPE)
    async with asyncio.timeout(30):
        while line := await process.stderr.readline():
            if line.startswith(b"[serve] http://localhost:8091/"):
                break
        else:
            raise RuntimeError("Simulator did not start")
    local = build_opener(ProxyHandler({}))
    with local.open("http://127.0.0.1:8091/api/apps", timeout=5) as response:
        app, = json.load(response)
    busy = asyncio.Lock()

    def route(browser, request):
        if request.path == "/ready":
            return browser.respond(HTTPStatus.OK, "ready")
        if request.path not in ("/vp9", "/jpeg"):
            return browser.respond(HTTPStatus.NOT_FOUND, "Not found")

    async def handle(browser):
        if busy.locked():
            await browser.close(1008)
            return
        async with busy:
            await session(browser, app["id"])

    async with serve(handle, "0.0.0.0", int(os.environ.get("PORT", 8080)), origins=[ORIGIN],
                     process_request=route, max_size=128, max_queue=8, compression=None, close_timeout=1):
        print(json.dumps(dict(event="ready", memory=memory())))
        # Drain private serve diagnostics. No user input or app output goes to the public service log.
        while await process.stderr.read(4096):
            pass
        raise RuntimeError("Simulator stopped")


if __name__ == "__main__":
    asyncio.run(main())
