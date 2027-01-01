#!/usr/bin/env python3
"""Deterministic interleavings for headless-os.py. Run without APKs, sockets or a JVM."""
import asyncio
import importlib.util
from pathlib import Path
import unittest
from unittest.mock import patch

spec = importlib.util.spec_from_file_location("headless_os", Path(__file__).with_name("headless-os.py"))
shell = importlib.util.module_from_spec(spec)
spec.loader.exec_module(shell)


class Process:
    def __init__(self):
        self.returncode = None
        self.stdout = asyncio.StreamReader()
        self.dead = asyncio.Event()

    def exit(self, status=0):
        self.returncode = status
        self.stdout.feed_eof()
        self.dead.set()

    async def wait(self):
        await self.dead.wait()
        return self.returncode

    def terminate(self):
        self.exit(-15)

    def kill(self):
        self.exit(-9)


class Routing(unittest.IsolatedAsyncioTestCase):
    async def asyncSetUp(self):
        self.calls = []
        self.launches = []
        self.failures = {}
        self.started = asyncio.Event()
        self.release = asyncio.Event()
        self.forwarded = asyncio.Event()

        async def launch(*args, **kwargs):
            self.assertIn("--headless", args)
            self.launches.append(args)
            return Process()

        async def control(port, command):
            self.calls.append((port, command))
            if command.startswith("system bound "):
                self.forwarded.set()
            if command == "blocked":
                self.started.set()
                await self.release.wait()
            failure = self.failures.get(command)
            if isinstance(failure, Exception):
                raise failure
            return failure or b"ok\n"

        for obj, name, replacement in ((asyncio, "create_subprocess_exec", launch), (shell, "control", control)):
            p = patch.object(obj, name, replacement)
            p.start()
            self.addCleanup(p.stop)
        self.s = shell.Session("launcher", "one.apk", "two two.apk", "three.apk")
        self.a = self.s.app
        await self.ready(self.a, 1)

    async def ready(self, app, port):
        proc = await asyncio.wait_for(app.spawn, 1)
        proc.stdout.feed_data(f"[apksim] control port {port}\n".encode())
        await asyncio.wait_for(app.ready.wait(), 1)

    async def drain(self, *apps):
        for app in apps:
            while app.pending:
                await asyncio.wait_for(asyncio.gather(*app.pending), 1)
                await asyncio.sleep(0)

    async def asyncTearDown(self):
        self.release.set()
        self.s.stop.set()
        for app in list(self.s.running.values()):
            app.started.set()
            proc = await asyncio.wait_for(app.spawn, 1)
            if proc:
                proc.exit()
            await asyncio.wait_for(app.task, 1)

    async def bind(self, kind="bind"):
        self.s.route(self.a, f"{kind} 9 AQ== two two.apk")
        b = self.s.running["two two.apk"]
        await self.ready(b, 2)
        await self.drain(b)
        return b

    async def test_cancel_before_launch(self):
        self.s.route(self.a, "broadcast AQ== -")
        self.s.route(self.a, "bind 9 AQ== one.apk")
        self.s.route(self.a, "bind 9 AQ== other.apk")
        self.s.route(self.a, "start 9 A\rquit two two.apk")
        self.assertEqual(list(self.s.running), ["one.apk"])
        self.s.route(self.a, "bind 9 AQ== two two.apk")
        self.s.route(self.a, "unbind 9")
        await self.ready(self.s.running["two two.apk"], 2)
        await self.drain(self.s.running["two two.apk"])
        self.assertEqual(self.calls, [])

    async def test_cold_launch_order_and_broadcast_fanout(self):
        self.s.route(self.a, "broadcast AQ== three.apk")
        self.s.route(self.a, "broadcast Ag== two two.apk")
        c, b = self.s.running["three.apk"], self.s.running["two two.apk"]
        await asyncio.wait_for(c.spawn, 1)
        self.assertFalse(b.spawn.done())
        self.s.route(self.a, "broadcast Aw== -")  # neither ready
        await self.ready(c, 3)
        await self.drain(c)
        await self.ready(b, 2)
        await self.drain(b)
        self.assertEqual(self.calls, [(3, "system broadcast AQ=="), (2, "system broadcast Ag==")])
        self.assertEqual([a[-1] for a in self.launches], ["one.apk", "three.apk", "two two.apk"])
        for args in self.launches:
            self.assertEqual("--no-activity" in args, args[-1] != self.a.apk)
            self.assertEqual([args[i+1] for i, arg in enumerate(args) if arg == "--peer"],
                             [p for p in self.s.installed if p != args[-1]])
        self.s.route(b, "broadcast BA== -")
        await self.drain(self.a, b, c)
        self.assertCountEqual(self.calls[2:], [(1, "system broadcast BA=="), (3, "system broadcast BA==")])

    async def test_nested_start_during_startup(self):
        self.s.route(self.a, "start 9 AQ== two two.apk")
        b = self.s.running["two two.apk"]
        await self.ready(b, 2)
        self.s.route(b, "start 9 Ag== three.apk")
        c = self.s.running["three.apk"]
        await self.ready(c, 3)
        await self.drain(self.a, b, c)
        self.s.route(c, "result 1 -1 Aw==")  # cannot answer for B
        (await c.spawn).exit(-9)
        await c.task
        await self.drain(self.a, b)
        self.assertEqual([cmd for port, cmd in self.calls if port == 1], ["home"])
        self.assertEqual([cmd for port, cmd in self.calls if port == 2],
                         ["system deliver 1 AQ==", "home", "system result 9 0 -", "resume"])
        self.s.route(b, "result 1 -1 BA==")
        await self.drain(self.a)
        self.assertEqual(self.calls[-2:], [(1, "system result 9 -1 BA=="), (1, "resume")])
        self.assertFalse(self.s.routes)

    async def test_independent_callers_reuse_id(self):
        b = await self.bind()
        self.s.route(b, "bound 1 1234:abcd 7")
        self.s.route(self.a, "broadcast AQ== three.apk")
        c = self.s.running["three.apk"]
        await self.ready(c, 3)
        self.s.route(c, "bind 9 AQ== two two.apk")
        await self.drain(self.a, b, c)
        self.s.route(b, "bound 2 1234:abcd 8")
        await self.drain(c)
        self.assertIn((1, "system bound 9 1234:abcd 7"), self.calls)
        self.assertIn((3, "system bound 9 1234:abcd 8"), self.calls)
        (await c.spawn).exit(1)
        await c.task
        await self.drain(b)
        self.assertEqual(self.calls[-1], (2, "system unbind 2"))
        self.assertEqual(list(self.s.routes), [1])

    async def test_shutdown_skips_queued_launch(self):
        self.s.route(self.a, "bind 9 AQ== two two.apk")
        self.s.route(self.a, "bind 10 Ag== three.apk")
        b, c = self.s.running["two two.apk"], self.s.running["three.apk"]
        await asyncio.wait_for(b.spawn, 1)
        self.s.stop.set()
        await b.close()
        await asyncio.wait_for(c.task, 1)
        self.assertEqual(len(self.launches), 2)
        self.assertFalse(c.pending)

    async def test_startup_timeout_releases_next_launch(self):
        with patch.object(shell, "STARTUP_TIMEOUT", 0):
            self.s.route(self.a, "start 9 AQ== two two.apk")
            self.s.route(self.a, "bind 10 Ag== three.apk")
            b, c = self.s.running["two two.apk"], self.s.running["three.apk"]
            await b.spawn  # run() has registered B's deadline before C can launch
        self.assertEqual(await asyncio.wait_for(b.task, 1), -9)
        await self.ready(c, 3)
        await self.drain(self.a, c)
        self.assertFalse(self.s.stop.is_set())
        self.assertEqual([cmd for port, cmd in self.calls if port == 1],
                         ["home", "system result 9 0 -", "resume"])
        self.assertIn((3, "system bind 2 Ag=="), self.calls)

    async def test_queued_connection_cancelled(self):
        b = await self.bind()
        self.a.send("blocked")
        await asyncio.wait_for(self.started.wait(), 1)
        self.s.route(b, "bound 1 1234:abcd 7")
        self.s.route(self.a, "unbind 9")
        self.release.set()
        await self.drain(self.a, b)
        self.assertEqual(self.calls, [(2, "system bind 1 AQ=="), (1, "blocked"), (2, "system unbind 1")])

    async def test_provider_reply_bypasses_blocked_main_thread_once(self):
        b = await self.bind("provider")
        self.a.send("blocked")
        await asyncio.wait_for(self.started.wait(), 1)
        for src in (self.a, b, b):
            self.s.route(src, "bound 1 1234:abcd 7")
        self.s.route(b, "result 1 0 -")
        await asyncio.wait_for(self.forwarded.wait(), 1)
        self.release.set()
        await self.drain(self.a)
        self.assertEqual(self.calls[2:], [(1, "system bound 9 1234:abcd 7")])

    async def test_rejected_service_handoff(self):
        b = await self.bind()
        self.failures["system bound 9 1234:abcd 7"] = b"error: connection refused\n"
        self.s.route(b, "bound 1 1234:abcd 7")
        await self.drain(self.a, b)
        self.assertFalse(self.s.routes)
        self.assertIn((1, "system unbound 9"), self.calls)
        self.assertIn((2, "system unbind 1"), self.calls)

    async def test_failed_provider_handoff(self):
        b = await self.bind("provider")
        self.failures["system bound 9 1234:abcd 7"] = ConnectionError()
        self.s.route(b, "bound 1 1234:abcd 7")
        await self.drain(self.a, b)
        self.assertFalse(self.s.routes)
        self.assertEqual(self.calls[-1], (1, "system unbound 9"))

    async def test_overlapping_results_and_peer_exit(self):
        for rid in (9, 10):
            self.s.route(self.a, f"start {rid} AQ== two two.apk")
        b = self.s.running["two two.apk"]
        await self.ready(b, 2)
        await self.drain(self.a, b)
        self.s.route(self.a, "result 2 0 -")  # not the target
        for _ in range(2):
            self.s.route(b, "result 2 -1 Ag==")
        await self.drain(self.a)
        self.assertNotIn((1, "resume"), self.calls)
        (await b.spawn).exit(7)
        await b.task
        await self.drain(self.a)
        self.assertEqual([cmd for port, cmd in self.calls if port == 1],
                         ["home", "system result 10 -1 Ag==", "system result 9 0 -", "resume"])
        self.assertFalse(self.s.routes)

    async def test_lost_bind_ack(self):
        self.failures["system bind 1 AQ=="] = ConnectionError()
        b = await self.bind()
        await self.drain(self.a, b)
        self.assertFalse(self.s.routes)
        self.assertIn((1, "system unbound 9"), self.calls)
        self.assertIn((2, "system unbind 1"), self.calls)


    async def test_relaunch_discards_old_lifetime(self):
        b = await self.bind()
        proc = await self.a.spawn
        self.a.send("blocked")
        await asyncio.wait_for(self.started.wait(), 1)
        self.s.route(b, "bound 1 1234:abcd 7")
        proc.stdout.feed_data(b"[apksim] restart: in app; launching it again\n"
                              b"[apksim] control port 3\n"
                              b"[apksim] system: bind 9 AQ== two two.apk\n")
        async def restarted():
            while self.a.port != 3:
                await asyncio.sleep(0)

        await asyncio.wait_for(restarted(), 1)
        self.release.set()
        await self.drain(self.a, b)
        self.assertEqual(self.a.port, 3)
        self.assertEqual([cmd for port, cmd in self.calls if port == 2],
                         ["system bind 1 AQ==", "system unbind 1", "system bind 2 AQ=="])
        self.s.route(b, "bound 1 1234:abcd 7")
        self.s.route(b, "bound 2 1234:abcd 8")
        await self.drain(self.a)
        self.assertEqual([x for x in self.calls if "system bound" in x[1]], [(3, "system bound 9 1234:abcd 8")])

    async def test_malformed_quit_reply_still_reaps(self):
        self.failures["quit"] = ValueError("overlong response")
        proc = await self.a.spawn
        self.s.stop.set()
        await asyncio.wait_for(self.a.close(), 1)
        self.assertIsNotNone(proc.returncode)

    async def test_exit_cancels_inflight_delivery(self):
        b = await self.bind()
        b.send("blocked")
        await asyncio.wait_for(self.started.wait(), 1)
        (await b.spawn).exit(9)
        await b.task
        self.assertFalse(b.pending)
        await self.drain(self.a)
        self.assertIn((1, "system unbound 9"), self.calls)


if __name__ == "__main__":
    unittest.main()
