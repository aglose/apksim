#!/usr/bin/env python3
"""wearable-duplicate-node.py SOCKET: two connections that both say they are watch-1, to a listening wearable-fixture
instance (phone-1). The second is turned away, and what it sends must not change what the first one put. The first then asks for activities as no app's helper would.
Run by wearable-pilot-check.sh, which has the lines' format from WearablePilot."""
import base64
import socket
import sys


def text(s):
    return base64.b64encode(s.encode()).decode()


class Node:
    def __init__(self, path, node):
        self.socket = socket.socket(socket.AF_UNIX)
        self.socket.settimeout(10)
        self.socket.connect(path)
        self.lines = self.socket.makefile("rw", encoding="utf-8", newline="\n")
        self.send("HELLO", node, text(node))

    def send(self, *words):
        self.lines.write(" ".join(words) + "\n")
        self.lines.flush()

    def until(self, start):
        for line in self.lines:
            if line.startswith(start):
                return line.split()
        sys.exit(f"FAIL: closed before {start!r}")


def main():
    path = sys.argv[1]
    first = Node(path, "watch-1")
    first.send("PUT", "phone-1", "watch-1", text("/mine"), "=" + text("first"), "-")
    first.send("MSG", "phone-1", "watch-1", text("/do/get"), text("wear://watch-1/mine"))
    first.until("MSG watch-1 phone-1")  # it has the item

    second = Node(path, "watch-1")
    second.send("OWN", "phone-1", "watch-1", "-")  # "I have no items": would delete the first one's
    second.send("PUT", "phone-1", "watch-1", text("/mine"), "=" + text("second"), "-")
    second.send("BYE", "watch-1")
    second.send("HELLO", "watch-2", text("watch-2"))  # passed on once the lines before it were read
    first.until("HELLO watch-2")

    first.send("MSG", "phone-1", "watch-1", text("/do/get"), text("wear://watch-1/mine"))
    answer = base64.b64decode(first.until("MSG watch-1 phone-1")[4]).decode()
    if answer != "first":
        sys.exit(f"FAIL: a second watch-1 changed the first one's item to {answer!r}")
    print("OK: the first node's item is as it was")

    view, link, browsable = "android.intent.action.VIEW", "wearable-fixture://show", "android.intent.category.BROWSABLE"
    asked = [(view, link, browsable, "0"), (view, link, "", "1"), (view, link, "android.intent.category.DEFAULT", "1"),
             ("android.intent.action.EDIT", link, browsable, "1")]
    for n, (action, uri, category, code) in enumerate(asked):
        first.send("ACT", "phone-1", "watch-1", str(n), text(action), text(uri), text(category))
        got = first.until(f"OPENED watch-1 phone-1 {n} ")[4]
        if got != code:
            sys.exit(f"FAIL: {action} with category {category or 'none'} was answered {got}, not {code}")
    print("OK: a node that sends anything but a browsable VIEW opens nothing")


if __name__ == "__main__":
    main()
