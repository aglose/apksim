#!/usr/bin/env python3
"""Check the offline inspector and its CLI against a fake local instance. --chrome PATH adds Playwright UI checks."""
import argparse, base64, hashlib, json, os, re, socket, subprocess, tempfile
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

import layout

ROOT = Path(__file__).resolve().parents[1]
PNG = (ROOT / "testapks/flutter-fixture/assets/quad.png").read_bytes()
HOSTILE = '</script><script>throw Error("unsafe")</script>\u2028<img src=x>__PNG__'
TOKEN = "example-token-for-layout-check"
TREE = dict(rev=12, frame=8, display=dict(width=64, height=64, density=2), activity=HOSTILE, windows=[
    dict(id="w1", type="window", bounds=[0, 0, 64, 64], children=[
        {"id": "v1", "type": "view", "class": "Example", "bounds": [0, 0, 64, 64], "children": [
            dict(id="c1", type="compose", name="Text", z=2, bounds=[0, 0, 32, 32],
                 semantics=dict(text=HOSTILE, testTag="title")),
            dict(id="v2", type="view", text="Underneath", bounds=[0, 0, 32, 32]),
            dict(id="v3", type="view", text="Hidden", visibility="gone", z=4, bounds=[0, 0, 32, 32])
        ]}
    ])
])


def run(folder, mode):
    """Exercise auth, command order, files in paths with spaces, timeouts and rejected responses."""
    token = folder / "token"
    token.write_text(TOKEN + "\n")
    out = folder / "report file.html"
    target = folder / "keep"
    target.write_bytes(PNG)
    if not out.exists():
        out.symlink_to(target)
    original = out.read_bytes()
    shots = []

    def serve(server):
        server.settimeout(10)
        conn, _ = server.accept()
        with conn, conn.makefile("rw", encoding="utf-8") as f:
            assert f.readline().strip() == "auth " + TOKEN
            if mode == "auth":
                f.write("error: refused " + TOKEN + "\n")
                return
            f.write("ok\n")
            f.flush()
            assert f.readline().strip() == "ui tree"
            if mode == "timeout":
                conn.settimeout(3)
                assert not conn.recv(1)  # the script expires first
                return
            f.write(json.dumps(TREE) + "\n")
            f.flush()
            verb, path = f.readline().split()
            assert verb == "shot"
            shots.append(Path(path))
            if mode == "link":
                shots[0].symlink_to(target)
            elif mode == "pipe":
                os.mkfifo(path)
            else:
                shots[0].write_bytes(PNG if mode != "truncated" else PNG[:32])
            f.write("ok\n")
            f.flush()
            if mode in ("still", "moving"):
                assert f.readline().strip() == "ui rev"
                f.write(json.dumps({"rev": 12 if mode == "still" else 13}) + "\n")

    with socket.create_server(("127.0.0.1", 0)) as server, ThreadPoolExecutor(1) as pool:
        future = pool.submit(serve, server)
        env = {k: v for k, v in os.environ.items() if not k.startswith("APKSIM_")}
        env.update(APKSIM_HOME=str(folder), APKSIM_CONTROL_TOKEN_FILE=str(token), TMPDIR=str(folder))
        command = [ROOT / "apksim", "layout", str(server.getsockname()[1]), "--out", out]
        if mode == "timeout":
            command.extend(["--timeout", "0.2"])
        r = subprocess.run(command, text=True, capture_output=True, env=env, timeout=8)
        future.result()
    assert TOKEN not in r.stdout + r.stderr and "Traceback" not in r.stderr, mode
    assert target.read_bytes() == PNG and not any(p.parent.exists() for p in shots), mode
    if mode not in ("still", "moving"):
        assert r.returncode == 1 and out.read_bytes() == original, (mode, r)
        return
    assert r.returncode == 0 and not out.is_symlink() and out.stat().st_mode & 0o077 == 0, r
    page = out.read_text(encoding="utf-8")
    assert HOSTILE not in page and TOKEN not in page and "innerHTML" not in page and "unsafe-inline" not in page
    assert "data:image/png;base64," + base64.b64encode(PNG).decode() in page
    snapshot = re.search(r'id="snapshot">(.*?)</script>', page, re.S).group(1)
    assert json.loads(snapshot) == dict(tree=TREE, changed=mode == "moving")
    assert "default-src 'none'" in page
    for tag in ("script", "style"):
        body = re.search(rf"<{tag}>(.*?)</{tag}>", page, re.S).group(1)
        digest = base64.b64encode(hashlib.sha256(body.encode()).digest()).decode()
        assert f"{tag}-src 'sha256-{digest}'" in page
    return page


def browser_check(path, html):
    from playwright.sync_api import sync_playwright
    with sync_playwright() as p:
        browser = p.chromium.launch(executable_path=path)
        page = browser.new_page(viewport=dict(width=1280, height=800))
        errors = []
        page.on("pageerror", lambda e: errors.append(str(e)))
        page.on("request", lambda req: errors.append(req.url))
        page.on("console", lambda msg: errors.append(msg.text) if msg.type == "error" else None)
        page.set_content(html)
        assert page.locator("#notice").is_visible()
        screen = page.locator("#screen")
        screen.click(position=dict(x=20, y=20))
        assert "title" in page.locator("#detail").inner_text() and page.locator("img").count() == 1
        screen.click(position=dict(x=20, y=20))
        assert "Underneath" in page.locator("#detail").inner_text()
        page.get_by_role("button", name="dp").click()
        assert "16 × 16 dp" in page.locator("#detail").inner_text()
        page.get_by_role("searchbox").fill("TITLE")
        rows = page.get_by_role("treeitem")
        assert rows.count() == 1 and "unsafe" in rows.first.inner_text()
        page.get_by_role("searchbox").fill("")
        rows.first.focus()
        page.keyboard.press("ArrowLeft")
        assert rows.count() == 1
        page.keyboard.press("ArrowRight")
        page.keyboard.press("ArrowDown")
        assert "Example" in page.locator("#detail").inner_text()
        page.get_by_role("checkbox").check()
        assert page.locator("#bounds rect").count() == 4
        for w in (320, 800, 1280):
            page.set_viewport_size(dict(width=w, height=720))
            assert page.evaluate("document.body.scrollWidth <= innerWidth")
        assert not errors, errors
        browser.close()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--chrome", help="Chromium executable")
    args = parser.parse_args()
    with tempfile.TemporaryDirectory(prefix="layout check ") as tmp:
        for mode in ("still", "auth", "link", "pipe", "truncated", "timeout", "moving"):
            page = run(Path(tmp), mode)
    if args.chrome:
        browser_check(args.chrome, page)
    print("ok  offline layout inspector")


if __name__ == "__main__":
    main()
