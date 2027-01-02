#!/usr/bin/env python3
"""A running instance's screenshot and UI tree in one offline page. See docs/ui-inspection.md."""
import argparse, base64, hashlib, json, math, os, re, socket, stat, struct, sys, tempfile, time
from pathlib import Path


def render(tree, png, *, changed=False):
    """Only the template supplies markup or executable code. The app supplies data, even in a local file."""
    display = tree.get("display") if isinstance(tree, dict) else None
    if not isinstance(display, dict) or not isinstance(tree.get("windows"), list) or any(
            type(display.get(k)) is not int or display[k] <= 0 for k in ("width", "height")):
        raise ValueError("ui tree needs a display and windows")
    stack = list(tree["windows"])
    while stack:
        n = stack.pop()
        if (not isinstance(n, dict) or not isinstance(n.get("bounds"), list) or len(n["bounds"]) != 4
                or not all(type(v) is int for v in n["bounds"]) or not isinstance(n.get("children", []), list)):
            raise ValueError("invalid ui tree node")
        stack.extend(n.get("children", []))
    if png_size(png) != (display["width"], display["height"]):
        raise ValueError("the screen changed size during capture, try again")
    page = Path(__file__).with_name("layout.html").read_text(encoding="utf-8")

    def digest(tag):
        source = re.search(rf"<{tag}>(.*?)</{tag}>", page, re.S).group(1)
        return "'sha256-" + base64.b64encode(hashlib.sha256(source.encode()).digest()).decode() + "'"

    csp = (f"default-src 'none'; script-src {digest('script')}; style-src {digest('style')}; "
           "img-src data:; base-uri 'none'; form-action 'none'")
    # Substitute JSON last. A literal '<' could close the element even with type="application/json".
    data = json.dumps(dict(tree=tree, changed=changed), allow_nan=False, separators=(",", ":")).replace("<", "\\u003c")
    return page.replace("__CSP__", csp).replace("__PNG__", base64.b64encode(png).decode()).replace("__DATA__", data)


def png_size(png):
    if not (png.startswith(b"\x89PNG\r\n\x1a\n\x00\x00\x00\rIHDR")
            and png.endswith(b"\x00\x00\x00\x00IEND\xae\x42\x60\x82") and len(png) > 45):
        raise ValueError("shot did not produce a complete PNG")
    return struct.unpack_from(">II", png, 16)


def screenshot(command):
    # As in snapshot.py, a temporary path the Mac app can write and the control protocol can carry.
    tmp = tempfile.gettempdir()
    if re.search(r"\s", tmp):
        tmp = "/tmp"
    with tempfile.TemporaryDirectory(prefix="apksim-layout-", dir=tmp) as folder:
        directory = os.open(folder, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW)
        try:
            if command("shot " + folder + "/frame.png") != "ok":
                raise ValueError("shot failed")
            # The app can replace the file or directory before we read it. Never follow a link or wait on a pipe.
            fd = os.open("frame.png", os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK, dir_fd=directory)
            with os.fdopen(fd, "rb") as f:
                info = os.fstat(fd)
                if not stat.S_ISREG(info.st_mode):
                    raise ValueError("shot needs a regular file")
                if info.st_size > 128 << 20:
                    raise ValueError("shot exceeds 128 MiB")
                data = f.read(info.st_size + 1)
                if len(data) != info.st_size:
                    raise ValueError("shot changed while reading")
                png_size(data)
                return data
        finally:
            os.close(directory)


def capture(send, *, include_tree=True):
    """The commands are separate. Compare revisions so a moving screen never looks like an atomic capture."""
    if not include_tree:
        return None, screenshot(send), False
    tree = json.loads(send("ui tree"))
    png = screenshot(send)
    after = json.loads(send("ui rev"))
    if any(not isinstance(r, dict) or type(r.get("rev")) is not int for r in (tree, after)):
        raise ValueError("invalid ui revision")
    return tree, png, after["rev"] != tree["rev"]


def report(port, timeout):
    token_file = os.environ.get("APKSIM_CONTROL_TOKEN_FILE")
    token = Path(token_file).read_text(encoding="utf-8").strip() if token_file else None
    if token_file and (not token or re.search(r"\s", token)):
        raise ValueError("expected a single control token")
    deadline = time.monotonic() + timeout
    with socket.create_connection(("127.0.0.1", port), timeout=min(timeout, 5)) as sock:
        def command(line):
            sock.sendall((line + "\n").encode())
            reply = bytearray()
            while not reply.endswith(b"\n"):
                left = deadline - time.monotonic()
                if left <= 0:
                    raise TimeoutError("control connection timed out")
                sock.settimeout(left)
                chunk = sock.recv(65536)
                if not chunk:
                    raise ValueError("control connection closed before reply")
                reply.extend(chunk)
                if len(reply) > 32 << 20:
                    raise ValueError("control reply exceeds 32 MiB")
            answer = reply.decode().rstrip("\r\n")
            if answer.startswith(("error:", "failed ")):
                if line.startswith("auth ") or "--control-token-file" in answer:
                    raise ValueError("control token required or refused (check APKSIM_CONTROL_TOKEN_FILE)")
                raise ValueError(f"{line.split()[0]} failed, check the instance log")
            return answer

        if token and command("auth " + token) != "ok":
            raise ValueError("the instance refused the control token")
        tree, png, changed = capture(command)
        return render(tree, png, changed=changed)


def main():
    parser = argparse.ArgumentParser(prog="apksim layout", description=__doc__)
    parser.add_argument("port", type=int, metavar="PORT", help="local instance's --control port")
    parser.add_argument("--out", "-o", required=True, type=Path, metavar="FILE.html", help="save the offline report here")
    parser.add_argument("--timeout", type=float, default=30, metavar="SEC", help="control timeout in seconds (default 30)")
    args = parser.parse_args()
    if not 1 <= args.port <= 65535 or not math.isfinite(args.timeout) or not 0 < args.timeout <= 3600:
        parser.error("use a port from 1 to 65535 and a positive timeout up to 3600 seconds")
    try:
        page = report(args.port, args.timeout)
        # The report can contain private text and pictures. Keep it private and replace the destination atomically.
        temp = tempfile.NamedTemporaryFile(mode="w", encoding="utf-8", dir=args.out.parent, delete=False)
        try:
            with temp as f:
                f.write(page)
            os.replace(temp.name, args.out)
        except BaseException:
            Path(temp.name).unlink(missing_ok=True)
            raise
    except (OSError, ValueError, RecursionError) as e:
        sys.exit(f"apksim layout: {e}")
    print(f"Saved {args.out} (contains app text and a screenshot, review before sharing)")


if __name__ == "__main__":
    main()
