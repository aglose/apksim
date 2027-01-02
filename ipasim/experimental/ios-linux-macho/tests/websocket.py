#!/usr/bin/env python3
"""Checks the WebSocket frames of runtime/websocket.c with the examples of RFC 6455, broken streams and random ones.

Built for this machine with address and undefined-behaviour sanitizers: needs a C compiler, OpenSSL's headers and Python.

  tests/websocket.py [ROUNDS]
"""
import os
import pathlib
import subprocess
import sys
import tempfile

HERE = pathlib.Path(__file__).resolve().parent
failed = 0


def frame(opcode, body=b"", final=True, mask=None, length=None, reserved=0):
    n, out = len(body), bytes([(0x80 if final else 0) | reserved | opcode])
    kind = length or (7 if n < 126 else 16 if n < 65536 else 64)
    m = 0x80 if mask else 0
    out += bytes([m | n]) if kind == 7 else bytes([m | (126 if kind == 16 else 127)]) + n.to_bytes(kind // 8, "big")
    return out + (mask + bytes(b ^ mask[i % 4] for i, b in enumerate(body)) if mask else body)


def main():
    global failed
    with tempfile.TemporaryDirectory() as t:
        exe = pathlib.Path(t) / "fuzz"
        cc = os.environ.get("CC") or ("clang" if subprocess.run(["which", "clang"], stdout=subprocess.DEVNULL).returncode == 0 else "cc")
        subprocess.run([cc, "-g", "-O1", "-std=gnu11", "-Wall", "-Wextra", "-D_GNU_SOURCE", "-fsanitize=address,undefined", "-fno-sanitize-recover=undefined",
                        HERE / "websocket_fuzz.c", HERE.parent / "runtime/websocket.c", "-o", exe, "-lcrypto"], check=True)

        def expect(want, *args, stdin=b""):
            global failed
            r = subprocess.run([exe, *map(str, args)], input=stdin, stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
            text = r.stdout.decode(errors="replace").strip()
            if r.returncode or text != want:
                failed += 1
                print(f"FAIL {args}: {text[-1500:]!r}, not {want!r}")

        def feed(want, *frames, server=0, most=0):
            expect(want, "feed", server, most, stdin=b"".join(frames))
        # RFC 6455: 1.3 and 5.7
        expect("s3pPLMBiTxaQ9kYGzzhZRbK+xOo=", "accept", "dGhlIHNhbXBsZSBub25jZQ==")
        feed("1:0:Hello 0", bytes.fromhex("810548656c6c6f"))
        feed("1:0:Hello 0", bytes.fromhex("818537fa213d7f9f4d5158"), server=1)
        feed("1:0:Hello 0", bytes.fromhex("010348656c 80026c6f"))
        feed("9:0:Hello 0", bytes.fromhex("890548656c6c6f"))
        feed("10:0:Hello 0", bytes.fromhex("8a8537fa213d7f9f4d5158"), server=1)
        feed("2:0:" + "x" * 65536 + " 0", bytes.fromhex("827f0000000000010000"), b"x" * 65536)
        # A ping between the parts of a message, and what comes after a close
        feed("9:0:p 1:0:abc 0", frame(1, b"a", False), frame(9, b"p"), frame(0, b"b", False), frame(0, b"c"))
        feed("8:1000:bye 0", frame(8, b"\x03\xe8bye"))
        feed("8:1005: 0", frame(8))
        feed("8:4321: 0", frame(8, (4321).to_bytes(2, "big")))
        # What breaks the protocol, and is not repaired by what follows
        good, m = frame(1, b"x"), b"\1\2\3\4"
        for bad in (frame(1, b"x", reserved=0x40), frame(3), frame(11), frame(9, b"", False), frame(9, b"x" * 126), frame(0, b"x"),
                    frame(1, b"x", mask=m), frame(1, b"x", length=16), frame(1, b"x" * 200, length=64), frame(8, b"\x03"), frame(8, (999).to_bytes(2, "big")),
                    frame(8, (1005).to_bytes(2, "big")), frame(8, (1006).to_bytes(2, "big")), frame(8, (5000).to_bytes(2, "big")), b"\x82\xff" + b"\xff" * 8, b"\x82\x7f" + b"\xff" * 8):
            feed("-1002", bad, good)
        feed("-1002", frame(1, b"a", False), frame(1, b"b"))
        feed("-1002", good, server=1)
        for bad in b"\xff", b"\xc0\x80", b"\xed\xa0\x80", b"\xf4\x90\x80\x80", b"\xe2\x82":
            feed("-1007", frame(1, bad))
            feed("2:0:" + bad.decode(errors="replace") + " 0", frame(2, bad))
        feed("1:0:\u20ac 0", frame(1, b"\xe2", False), frame(0, b"\x82\xac"))
        feed("-1007", frame(8, b"\x03\xe8\xff"))
        # The limit counts before the bytes are there, and over all parts
        feed("1:0:12345 0", frame(1, b"12345"), most=5)
        feed("-1009", b"\x81\x06", most=5)
        feed("-1009", frame(1, b"123", False), frame(0, b"456"), most=5)
        feed("-1009", b"\x82\x7f\0\0\0\x7f\xff\xff\xff\xff")
        head = "GET / HTTP/1.1\r\nHost: a\r\nupgrade: WebSocket\r\nConnection: keep-alive, Upgrade\r\nX-A:  b \r\n\r\nX-B: c\r\n"
        expect("1", "upgrade", head)
        expect("0", "upgrade", head.replace("Upgrade", "Upgraded"))
        expect("0", "upgrade", "GET / HTTP/1.1\r\n\r\nUpgrade: websocket\r\nConnection: Upgrade\r\n\r\n")
        expect("2 b", "header", head, "x-a")
        expect("0", "header", head, "X-B")
        expect("0", "header", head, "GET / HTTP/1.1")
        expect("", "rounds", 1, int(sys.argv[1]) if len(sys.argv) > 1 else 3000)
    print("websocket check:", f"{failed} failed" if failed else "ok")
    sys.exit(1 if failed else 0)


main()
