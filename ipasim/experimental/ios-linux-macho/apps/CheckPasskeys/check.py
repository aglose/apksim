"""Passkeys and security keys: what the authenticator makes is checked as a relying party does (WebAuthn 7.1 and 7.2), with openssl."""
import base64
import hashlib
import json
import subprocess
import tempfile

ARGS = ["--biometrics", "auto"]
SECONDS = 120
CHALLENGE = bytes((i * 7 + 0xF0) & 0xFF for i in range(33))


def cbor(b, at=0):
    """(value, where it ends) of what attestation objects hold: RFC 8949"""
    major, n = b[at] >> 5, b[at] & 31
    at += 1
    if n > 23:
        size = 1 << n - 24
        n, at = int.from_bytes(b[at:at + size], "big"), at + size
    if major < 2:
        return -1 - n if major else n, at
    if major < 4:
        return b[at:at + n] if major == 2 else b[at:at + n].decode(), at + n
    out = {}
    assert major == 5, major
    for _ in range(n):
        k, at = cbor(b, at)
        out[k], at = cbor(b, at)
    return out, at


def said(app, kind, before):
    lines = [s for s in app.log if s.startswith(f"GOT {kind} ")]
    app.expect(len(lines) == before + 1, f"{len(lines)} lines of {kind}")
    return [base64.b64decode(p) for p in lines[-1].split()[2:]]


def client(app, data, kind):
    c = json.loads(data)
    app.expect(c["type"] == kind and c["origin"] == "https://example.com", c)
    app.expect(base64.urlsafe_b64decode(c["challenge"] + "=" * (-len(c["challenge"]) % 4)) == CHALLENGE and "=" not in c["challenge"], c)


def registered(app, kind, before, flags):
    """(id, public key as DER)"""
    identifier, about, attestation = said(app, kind, before)
    client(app, about, "webauthn.create")
    o, end = cbor(attestation)
    app.expect(end == len(attestation) and o["fmt"] == "none" and o["attStmt"] == {}, o)
    d = o["authData"]
    app.expect(d[:32] == hashlib.sha256(b"example.com").digest() and d[32] == flags | 0x40 and d[33:37] == bytes(4) and d[37:53] == bytes(16), d.hex())
    n = int.from_bytes(d[53:55], "big")
    app.expect(d[55:55 + n] == identifier and n >= 16, d.hex())
    key, end = cbor(d, 55 + n)
    app.expect(end == len(d) and (key[1], key[3], key[-1], len(key[-2]), len(key[-3])) == (2, -7, 1, 32, 32), key)
    return identifier, bytes.fromhex("3059301306072a8648ce3d020106082a8648ce3d030107034200") + b"\4" + key[-2] + key[-3]


def signed(app, kind, before, flags, count, who):
    identifier, about, data, signature = said(app, kind, before)
    client(app, about, "webauthn.get")
    app.expect(identifier == who[0], "another credential")
    app.expect(data == hashlib.sha256(b"example.com").digest() + bytes([flags]) + count.to_bytes(4, "big"), data.hex())
    with tempfile.TemporaryDirectory() as t:
        for name, content in ("key", who[1]), ("signature", signature), ("data", data + hashlib.sha256(about).digest()):
            with open(f"{t}/{name}", "wb") as f:
                f.write(content)
        r = subprocess.run(["openssl", "dgst", "-sha256", "-verify", f"{t}/key", "-keyform", "DER", "-signature", f"{t}/signature", f"{t}/data"], capture_output=True, text=True)
        app.expect(r.returncode == 0 and "OK" in r.stdout, r.stdout + r.stderr)


def check(app):
    def press(title, accept, status, sees=None):
        app.tap_text(title)
        if accept:
            app.wait_text(accept)
            if sees:
                app.wait_text(sees)
                app.shot(title.replace(" ", "-").lower())
            app.tap_text(accept)
        app.wait_text(status)
    press("Sign in", "Cancel", "refused 1001 cancelled", "There is no passkey for example.com in this app’s data.")
    press("Register Ada", "Cancel", "refused 1001 cancelled")
    press("Register Ada", "Continue", "registered", "Create a Passkey?")
    ada = registered(app, "passkey", 0, 0x1D)
    press("Sign in", "Continue", "signed in as 1", "ada@example.com")
    signed(app, "assertion", 0, 0x1D, 0, ada)
    press("Register Ben", "Continue", "registered")
    ben = registered(app, "passkey", 1, 0x1D)
    press("Register excluded", "Continue", "refused 1006")
    app.tap_text("Sign in")
    app.tap_text("ben@example.com")
    app.shot("choice")
    app.tap_text("Continue")
    app.wait_text("signed in as 2")
    signed(app, "assertion", 1, 0x1D, 0, ben)
    press("Sign in elsewhere", "Cancel", "refused 1001 cancelled", "There is no passkey for example.org in this app’s data.")
    press("Quiet elsewhere", None, "refused 1001 cancelled")
    press("Withdrawn", None, "refused 1001 cancelled")
    app.no_text("Continue")
    # The app keeps its passkeys, and a new one of the same user takes the place of the first
    app.relaunch()
    press("Register Ada", "Continue", "registered")
    ada = registered(app, "passkey", 2, 0x1D)
    press("Sign in as last", "Continue", "signed in as 1", "ada@example.com")
    app.tap_text("Sign in")
    app.wait_text("ben@example.com")
    app.expect(sum(n.text == "ada@example.com" and n.role == "Button" for n in app.nodes()) == 1, app.nodes())
    app.tap_text("Cancel")
    # A security key counts what it signs, and does not say whether it knows the user unless asked
    press("Register odd key", None, "refused 1004")
    press("Register key", "Touch Security Key", "registered", "Use a Security Key?")
    key = registered(app, "key", 0, 1)
    for i in range(2):
        press("Sign in with key", "Touch Security Key", "signed in as k")
        signed(app, "key-assertion", i, 5, i + 1, key)
    press("Any key", "Cancel", "refused 1001 cancelled")  # it is not one that is found without its name
    # A face that is not known
    app.cmd("biometrics enroll")
    app.tap_text("Sign in as last")
    app.wait_text("Cancel")
    app.tap_text("Cancel")
    app.tap_text("Register Ada")
    app.tap_text("Continue")
    app.cmd("biometrics nomatch")
    app.wait_text("refused 1001 cancelled")
