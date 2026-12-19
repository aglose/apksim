#!/usr/bin/env python3
"""Exercise the sample stream with websockets 15, against Docker or the deployed service."""
import argparse
import asyncio
import struct
import time

from websockets.asyncio.client import connect


async def check(url, origin, codec, idle):
    started = time.monotonic()
    count = size = 0
    async with connect(url + "/" + codec, origin=origin, proxy=None, compression=None, open_timeout=45) as socket:
        async def frame(expected):
            nonlocal count, size
            async with asyncio.timeout(35):
                while True:
                    data = await socket.recv()
                    if isinstance(data, str):
                        assert data == "c " + codec, data
                        continue
                    if not count:
                        print(codec, "first frame in %.2fs" % (time.monotonic() - started))
                    if codec == "jpeg":
                        assert data[20:22] == b"\xff\xd8"
                    count += 1
                    size += len(data)
                    await socket.send("ack")
                    if struct.unpack_from(">II", data) == expected:
                        return

        await frame((600, 1140))
        for cmd in ("touch down 536 976", "touch up 536 976", "appearance dark", "rotate right"):
            await socket.send(cmd)
        await frame((1140, 600))
        await socket.send("rotate left")
        await frame((600, 1140))
        if idle:
            # Keep the shader animating. Frame acknowledgements must not extend an idle session.
            await socket.send("touch down 524 1084")
            await socket.send("touch up 524 1084")
            last = time.monotonic()
            async with asyncio.timeout(85):
                async for data in socket:
                    if isinstance(data, bytes):
                        count += 1
                        size += len(data)
                        await socket.send("ack")
            assert time.monotonic() - last >= 58, "session ended early"
        else:
            await socket.send("stop")
            await asyncio.wait_for(socket.wait_closed(), 8)
        print(count, "frames,", size, "bytes in %.2fs" % (time.monotonic() - started))


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("url", help="ws:// or wss:// service URL without a path")
    parser.add_argument("--origin", default="https://apksim.dev")
    parser.add_argument("--codec", choices=["vp9", "jpeg"], default="vp9")
    parser.add_argument("--idle", action="store_true")
    parser.add_argument("--restart", action="store_true", help="immediately start a second session after Stop")
    args = parser.parse_args()
    url = args.url.rstrip("/")
    if args.restart:
        asyncio.run(check(url, args.origin, args.codec, False))
    asyncio.run(check(url, args.origin, args.codec, args.idle))
