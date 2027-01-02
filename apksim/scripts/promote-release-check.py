#!/usr/bin/env python3
"""Checks scripts/promote-release.py (release.yml's promotion of main's release candidate) with no network, among CI's
quick checks. release.yml's promote-check promotes real images in a registry of its own; only a tag's run (or a manual
run with `promote`) reaches ghcr.io and GitHub's API, so what would break there is checked here first:

- INERT, the paths a commit after a candidate may change, against release.yml's paths-ignore for main, on every file in
  the repository and on edge cases: a push that builds no candidate must be one a tag can release from as it is.
- find_candidate on made-up runs: the newest run on the tag's history whose commits since change only INERT paths (a
  renamed file by both its names); a code change, a comparison GitHub cut off, or no such run refuses.
- promote_mac on a made-up candidate with a hard link, a symlink, a long name and a pax record: every entry but the
  version file and README.md keeps its header and bytes under the new top folder; a file naming the version refuses.
- promote_image, make_index, tag_image and check_image against a fake registry that wants a bearer token (basic
  credentials, scope pull,push), sends blob reads to another host that must not see the token, checks each digest it is
  sent, and is never asked for the big layers: a Docker manifest, an OCI index with an attestation entry, pushed by
  digest (no tag moves) and then tagged, the same digests a second time, and the refusals.
- The same from candidates in a repository of their own, as release.yml has them: the token also asks to pull there,
  each layer is mounted (no big layer read or sent) and the image is the one a candidate beside the target gives; with a
  registry that does not mount, or answers the mount with an error, each layer is copied and arrives whole; a read
  that ends early is read again, and a PATCH that is stored and answered with an error goes whole to a new upload;
  a layer that comes back wrong refuses, pushes no manifest and deletes the upload it opened; a candidate from any
  other repository is refused.
- cmd_promote end to end (the GitHub side faked): the outputs release.yml reads, and no tag moved.
- gh: a failed call is tried again.

Usage: scripts/promote-release-check.py
"""
import argparse
import gzip
import hashlib
import importlib.util
import io
import json
import os
import re
import shutil
import subprocess
import sys
import tarfile
import tempfile
import threading
import urllib.parse
import uuid
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
spec = importlib.util.spec_from_file_location("promote_release", os.path.join(ROOT, "scripts", "promote-release.py"))
pr = importlib.util.module_from_spec(spec)
spec.loader.exec_module(pr)
CV = "0.0.0-ci.abc1234"  # the candidate's version
WORKFLOW = open(os.path.join(ROOT, "..", ".github", "workflows", "release.yml")).read()
failures = []


def check(ok, what):
    print(("ok    " if ok else "FAIL  ") + what, flush=True)
    if not ok:
        failures.append(what)


def refuses(what, fn, says):
    try:
        fn()
    except SystemExit as e:
        check(says in str(e), f"refuses {what}: {str(e)[:110]}")
        return
    check(False, f"refuses {what} (it went through)")


def sha(data):
    return "sha256:" + hashlib.sha256(data).hexdigest()


# ---- INERT and paths-ignore ---------------------------------------------------------------------------------------

def glob_re(glob):
    """GitHub's path filter patterns: ** is any characters, * and ? any but /."""
    out, i = "", 0
    while i < len(glob):
        if glob.startswith("**", i):
            out, i = out + ".*", i + 2
        elif glob[i] in "*?":
            out, i = out + ("[^/]*" if glob[i] == "*" else "[^/]"), i + 1
        else:
            out, i = out + re.escape(glob[i]), i + 1
    return re.compile(out + r"\Z")


lists = re.findall(r"^\s+paths-ignore:\s*\[([^\]]*)\]", WORKFLOW, re.M)
check(len(lists) == 1, "release.yml has one paths-ignore, as a [...] list")
globs = [g.strip().strip("'\"") for g in (lists[0] if lists else "").split(",") if g.strip()]
ignored = [glob_re(g) for g in globs]
files = [f for f in subprocess.run(["git", "-C", ROOT, "ls-files", "-z"], capture_output=True, text=True,
                                   check=True).stdout.split("\0") if f]
edge = ["docs", "docs/a.md", "docs/a/b/c.png", "docsx/a", "website/x", "websites/x", ".claude/settings.json",
        ".claude.json", "README.md", "AGENTS.md", "CLAUDE.md", "README.md.orig", "README.txt", "readme.md",
        "sub/README.md", "testapks/composeapp/README.md", "scripts/docs/x.py", "x/docs/y", "website"]
odd = [f for f in files + edge if bool(pr.INERT.match(f)) != any(r.match(f) for r in ignored)]
check(bool(globs) and not odd, f"INERT and paths-ignore ({', '.join(globs)}) agree on {len(files)} files and "
      f"{len(edge)} edge cases" + (f"; not on {odd[:5]}" if odd else ""))


# ---- find_candidate -----------------------------------------------------------------------------------------------

real_gh_api = pr.gh_api


def candidate_with(runs, compares):
    def gh_api(path):
        if "/actions/workflows/" in path:
            return {"workflow_runs": runs}
        return compares[re.search(r"/compare/([^.]+)\.\.\.", path).group(1)]
    pr.gh_api = gh_api
    try:
        return pr.find_candidate("o/r", "release.yml", "tag" + "0" * 37)
    finally:
        pr.gh_api = real_gh_api


def changed(name, before=None):
    return dict(filename=name, **({"previous_filename": before} if before else {}))


runs = [{"id": n, "head_sha": f"c{n}"} for n in (3, 2, 1)]
run, names = candidate_with(runs, {"c3": {"status": "behind"},
                                   "c2": {"status": "ahead", "files": [changed("docs/a.md"), changed("README.md")]}})
check(run["head_sha"] == "c2" and names == ["README.md", "docs/a.md"],
      "find_candidate: the newest run on the tag's history, with the docs changed since")
run, names = candidate_with(runs, {"c3": {"status": "diverged"}, "c2": {"status": "behind"},
                                   "c1": {"status": "identical", "files": []}})
check(run["head_sha"] == "c1" and names == [], "find_candidate: past later and diverged commits, the tag's own commit")
asked = []
def by_branch(path):
    if "/actions/workflows/" in path:
        asked.append(path)
        return {"workflow_runs": [{"id": 9, "head_sha": "c9"}] if "branch=release/1.2.3&event=workflow_dispatch" in path else runs}
    return {"status": "ahead" if "/c9..." in path else "identical", "files": [changed("docs/a.md")]}
pr.gh_api = by_branch
try:
    run, names = pr.find_candidate("o/r", "release.yml", "tag" + "0" * 37, "1.2.3")
    check(run["head_sha"] == "c9" and names == ["docs/a.md"], "find_candidate: the version's release branch before main")
    run, _ = pr.find_candidate("o/r", "release.yml", "tag" + "0" * 37, "1.2.4")
    check(run["head_sha"] == "c3", "find_candidate: main's for a version without a branch, never another version's")
    asked.clear()
    pr.find_candidate("o/r", "release.yml", "tag" + "0" * 37)
    check(len(asked) == 1 and "branch=main&event=push" in asked[0], "find_candidate: only main without a version")
finally:
    pr.gh_api = real_gh_api
refuses("a code change since the candidate", lambda: candidate_with(
    runs, {"c3": {"status": "ahead", "files": [changed("docs/a.md"), changed("scripts/x.py")]}}), "scripts/x.py")
refuses("a file renamed into docs/", lambda: candidate_with(
    runs, {"c3": {"status": "ahead", "files": [changed("docs/x.py", "scripts/x.py")]}}), "scripts/x.py")
refuses("a comparison GitHub cut off", lambda: candidate_with(
    runs, {"c3": {"status": "ahead", "files": [changed(f"docs/{i}.md") for i in range(300)]}}), "300+ files")
refuses("no run on the tag's history", lambda: candidate_with(
    runs, {c: {"status": "behind"} for c in ("c3", "c2", "c1")}), "no release.yml run")


# ---- promote_mac --------------------------------------------------------------------------------------------------

APK = b"PK\x03\x04" + bytes(range(256)) * 8
CLIENT = b"PK\x03\x04" + b"the JVM client" * 8


def make_candidate_dist(folder, extra=()):
    top = f"apksim-{CV}-macos-arm64"
    members = []

    def add(name, data=None, kind=tarfile.REGTYPE, link="", mode=0o644, pax=None):
        m = tarfile.TarInfo(top + ("/" + name if name else ""))
        m.type, m.linkname, m.mode, m.mtime = kind, link, mode, 1764000000
        m.uid, m.gid, m.uname, m.gname = 501, 20, "runner", "staff"
        if pax:
            m.pax_headers = dict(pax)
        if data is not None:
            m.size = len(data)
        members.append((m, data))
    add("", kind=tarfile.DIRTYPE, mode=0o755)
    add("README.md", b"# apksim\nthe candidate's README\n")
    add("work", kind=tarfile.DIRTYPE, mode=0o755)
    add("work/release", (CV + "\n").encode())
    add("work/testapp.sha256", (hashlib.sha256(APK).hexdigest() + "\n").encode())
    add("bin/tool", b"#!/bin/sh\necho tool\n", mode=0o755, pax={"SCHILY.xattr.user.note": "kept"})
    add("bin/tool-again", kind=tarfile.LNKTYPE, link=f"{top}/bin/tool", mode=0o755)
    add("lib/libtool.dylib", kind=tarfile.SYMTYPE, link="../bin/tool", mode=0o755)
    add("share/" + "long-name-" * 12 + "/file.txt", b"a name past the 100 bytes of a ustar header\n")
    for name, data in extra:
        add(name, data)
    tar = os.path.join(folder, f"{top}.tar.gz")
    with tarfile.open(tar, "w:gz", format=tarfile.PAX_FORMAT) as t:
        for m, data in members:
            t.addfile(m, io.BytesIO(data) if data is not None else None)
    apk = os.path.join(folder, f"apksim-testapp-{CV}.apk")
    with open(apk, "wb") as f:
        f.write(APK)
    client = os.path.join(folder, "apksim-launcher.jar")
    with open(client, "wb") as f:
        f.write(CLIENT)
    with open(os.path.join(folder, "SHA256SUMS"), "w") as f:
        f.writelines(f"{pr.sha256_file(p)}  {os.path.basename(p)}\n" for p in (tar, apk, client))


def tar_differences(old_tar, new_tar, old_top, new_top, readme):
    out = []
    with tarfile.open(old_tar) as a, tarfile.open(new_tar) as b:
        olds, news = a.getmembers(), b.getmembers()
        if len(olds) != len(news):
            return [f"{len(olds)} entries became {len(news)}"]
        for x, y in zip(olds, news):
            if y.name != new_top + x.name[len(old_top):]:
                out.append(f"{x.name} became {y.name}")
            out += [f"{y.name}: {k}" for k in ("type", "mode", "mtime", "uid", "gid", "uname", "gname")
                    if getattr(x, k) != getattr(y, k)]
            if x.pax_headers.get("SCHILY.xattr.user.note") != y.pax_headers.get("SCHILY.xattr.user.note"):
                out.append(f"{y.name}: its pax record")
            if (x.islnk() and y.linkname != new_top + x.linkname[len(old_top):]) or (x.issym() and y.linkname != x.linkname):
                out.append(f"{y.name}: links to {y.linkname}")
            if x.isfile():
                data = b.extractfile(y).read()
                want = {old_top + "/work/release": b"1.2.3\n", old_top + "/README.md": readme}.get(
                    x.name, a.extractfile(x).read())
                if data != want:
                    out.append(f"{y.name}: its bytes")
    return out


with tempfile.TemporaryDirectory() as tmp:
    cand, out = os.path.join(tmp, "cand"), os.path.join(tmp, "out")
    os.makedirs(cand)
    make_candidate_dist(cand)
    readme = b"# apksim\nthe tag's README\n"
    pr.promote_mac(cand, "1.2.3", out, readme, from_version=CV)
    check(sorted(os.listdir(out)) == ["SHA256SUMS", "apksim-1.2.3-macos-arm64.tar.gz", "apksim-launcher.jar",
                                      "apksim-testapp-1.2.3.apk"],
          "promote_mac: the tarball and the test app, named for the version, the JVM client and SHA256SUMS")
    with open(os.path.join(out, "apksim-launcher.jar"), "rb") as f:
        check(f.read() == CLIENT, "promote_mac: the JVM client is the candidate's")
    sums = [line.split() for line in open(os.path.join(out, "SHA256SUMS"))]
    check(len(sums) == 3 and all(pr.sha256_file(os.path.join(out, n)) == h for h, n in sums),
          "promote_mac: SHA256SUMS holds the new files' hashes")
    diffs = tar_differences(os.path.join(cand, f"apksim-{CV}-macos-arm64.tar.gz"),
                            os.path.join(out, "apksim-1.2.3-macos-arm64.tar.gz"),
                            f"apksim-{CV}-macos-arm64", "apksim-1.2.3-macos-arm64", readme)
    check(not diffs, "promote_mac: work/release says the version, README.md is the tag's, and every other entry "
          "(hard link, symlink, long name, pax record) has its header and bytes" + (f"; not {diffs[:4]}" if diffs else ""))
    refuses("a candidate of another version", lambda: pr.promote_mac(
        cand, "1.2.3", os.path.join(tmp, "out2"), from_version="0.0.0-ci.fffffff"), "not the candidate's")
    bare = os.path.join(tmp, "bare")
    os.makedirs(bare)
    make_candidate_dist(bare)
    with open(os.path.join(bare, "apksim-launcher.jar"), "ab") as f:
        f.write(b"x")
    refuses("a JVM client that is not the one listed", lambda: pr.promote_mac(
        bare, "1.2.3", os.path.join(tmp, "out4")), "apksim-launcher.jar does not match")
    named = os.path.join(tmp, "named")
    os.makedirs(named)
    make_candidate_dist(named, extra=[("work/notes.txt", f"built as {CV}\n".encode())])
    refuses("a file that names the candidate's version", lambda: pr.promote_mac(
        named, "1.2.3", os.path.join(tmp, "out3")), "names the candidate's version")


# ---- The images, in a fake registry -------------------------------------------------------------------------------

class Repo:
    """A repository's own blobs, manifests and tags."""
    def __init__(self):
        self.blobs, self.manifests, self.tags = {}, {}, {}


MAIN, CAND = Repo(), Repo()  # the released image's repository, and the candidates' own
REPOS = {"aglose/apksim": MAIN, "aglose/apksim-candidate": CAND}
BLOBS, MANIFESTS, TAGS, LOG, BAD = MAIN.blobs, MAIN.manifests, MAIN.tags, [], []
TOKENS, OPEN, COPIES = {}, {}, []  # each token's scopes; uploads begun and not ended; big layers read or sent
MOUNTS, COPYING, CORRUPT = [True], [False], [False]  # what the registry does, and what a check expects of it
# MOUNTS[0] is True, False (an upload is opened instead) or a status the mount is refused with. SHORT: how many reads
# of a big layer end early. LOST: how many PATCHes are stored and then answered 502, as when the answer is lost.
SHORT, LOST = [0], [0]


def store(data, repo=MAIN):
    repo.blobs[sha(data)] = data
    return sha(data)


def stamp_tar(release, aot):
    raw = io.BytesIO()
    with tarfile.open(fileobj=raw, mode="w", format=tarfile.PAX_FORMAT) as t:
        for name, data in (("opt/apksim/work", None), ("opt/apksim/work/release", release),
                           ("opt/apksim/work/app.aot.release", aot)):
            m = tarfile.TarInfo(name)
            m.mtime = 1764000000
            if data is None:
                m.type, m.mode = tarfile.DIRTYPE, 0o755
            else:
                data = (data + "\n").encode()
                m.size, m.mode = len(data), 0o644
            t.addfile(m, io.BytesIO(data) if data is not None else None)
    return raw.getvalue()


def seed_image(arch, mt, aot=CV, plain=False, repo=MAIN, salt=b""):
    """A candidate image: a big layer (never to be read) and the stamp layer, gzip or (plain) a tar as it is, as a push
    of a loaded image can send it. Returns its manifest's digest."""
    big = hashlib.sha256(arch.encode() + aot.encode() + salt).digest() * (pr.STAMP_LAYER_MAX // 32 + 1000)
    stamp = stamp_tar(CV, aot)
    stamp_blob = stamp if plain else gzip.compress(stamp, mtime=0)
    stamp_type = "application/vnd.oci.image.layer.v1.tar" if plain else pr.LAYER_TYPE[mt]
    config = json.dumps({
        "architecture": arch, "os": "linux", "created": "2026-12-01T00:00:00Z",
        "config": {"Env": ["PATH=/opt/apksim"], "Labels": {pr.VERSION_LABEL: CV}},
        "rootfs": {"type": "layers", "diff_ids": [sha(b"big " + arch.encode()), sha(stamp)]},
        "history": [{"created_by": "COPY /opt/apksim"}, {"created_by": f"RUN |1 VERSION={CV} stamp"}]}).encode()
    oci = mt == pr.OCI_MANIFEST
    body = json.dumps({
        "schemaVersion": 2, "mediaType": mt,
        "config": {"mediaType": "application/vnd.oci.image.config.v1+json" if oci else
                   "application/vnd.docker.container.image.v1+json", "digest": store(config, repo), "size": len(config)},
        "layers": [{"mediaType": pr.LAYER_TYPE[mt], "digest": store(big, repo), "size": len(big)},
                   {"mediaType": stamp_type, "digest": store(stamp_blob, repo), "size": len(stamp_blob)}]}).encode()
    repo.manifests[sha(body)] = (mt, body)
    return sha(body)


def seed_index(image, repo=MAIN):
    """An index of an arm64 image and an attestation, as a `docker push` of a build with provenance is."""
    attestation = json.dumps({"schemaVersion": 2, "mediaType": pr.OCI_MANIFEST, "layers": [],
                              "config": {"mediaType": "application/vnd.oci.image.config.v1+json",
                                         "digest": store(b"{}", repo), "size": 2}}).encode()
    repo.manifests[sha(attestation)] = (pr.OCI_MANIFEST, attestation)
    index = json.dumps({"schemaVersion": 2, "mediaType": pr.OCI_INDEX, "manifests": [
        {"mediaType": pr.OCI_MANIFEST, "digest": image, "size": len(repo.manifests[image][1]),
         "platform": {"architecture": "arm64", "os": "linux"}},
        {"mediaType": pr.OCI_MANIFEST, "digest": sha(attestation), "size": len(attestation),
         "platform": {"architecture": "unknown", "os": "unknown"},
         "annotations": {"vnd.docker.reference.type": "attestation-manifest"}}]}).encode()
    repo.manifests[sha(index)] = (pr.OCI_INDEX, index)
    return sha(index)


amd_image = seed_image("amd64", pr.DOCKER_MANIFEST)
TAGS["candidate-amd64"] = amd_image
arm_image = seed_image("arm64", pr.OCI_MANIFEST, plain=True)
arm_index = seed_index(arm_image)
TAGS["candidate-arm64"] = arm_index
odd_image = seed_image("amd64", pr.DOCKER_MANIFEST, aot="0.0.0-ci.fffffff")  # a stamp file saying something else
# The candidates' own repository, as release.yml pushes them (its tags are the architectures): images whose big layer
# the released image's repository lacks, and whose stamp layer it has (as it has a base layer every release shares).
own_amd = seed_image("amd64", pr.DOCKER_MANIFEST, repo=CAND, salt=b"own")
own_arm = seed_image("arm64", pr.OCI_MANIFEST, plain=True, repo=CAND, salt=b"own")
own_bad = seed_image("amd64", pr.DOCKER_MANIFEST, repo=CAND, salt=b"bad")  # the one whose big layer reads wrong
own_403 = seed_image("amd64", pr.DOCKER_MANIFEST, repo=CAND, salt=b"refused")  # the one whose mount is refused
own_lost = seed_image("amd64", pr.DOCKER_MANIFEST, repo=CAND, salt=b"lost")  # the one sent over a bad connection
CAND.tags.update(amd64=own_amd, arm64=seed_index(own_arm, CAND))
BIG = [layer["digest"] for repo, d in ((MAIN, amd_image), (MAIN, arm_image), (MAIN, odd_image), (CAND, own_amd),
                                       (CAND, own_arm), (CAND, own_bad), (CAND, own_403), (CAND, own_lost))
       for layer in json.loads(repo.manifests[d][1])["layers"] if layer["size"] > pr.STAMP_LAYER_MAX]


class Registry(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def send(self, code, body=b"", headers=()):
        self.send_response(code)
        for k, v in headers:
            self.send_header(k, v)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        if self.command != "HEAD":
            self.wfile.write(body)

    def big(self, what):
        """A big layer read or sent: what a copy does, and nothing else may."""
        (COPIES if COPYING[0] else BAD).append(f"{self.command} {what}: a big layer")

    def handle_any(self):
        host, path = self.headers["Host"], self.path
        LOG.append((self.command, host, path))
        if path.startswith("/storage/"):  # where blob reads are sent: another host, which must not get the token
            if self.headers.get("Authorization"):
                BAD.append(f"the token went to {host}")  # served all the same: the check below says so
            d = path.split("/")[2]
            if d in BIG:
                self.big(path)
            data = next(repo.blobs[d] for repo in REPOS.values() if d in repo.blobs)
            if SHORT[0] and d in BIG:
                SHORT[0] -= 1
                return self.send(200, data[:len(data) // 2])
            return self.send(200, data[:-1] + bytes([data[-1] ^ 1]) if CORRUPT[0] and d in BIG else data)
        if host.startswith("127.0.0.1"):
            BAD.append(f"{self.command} {path} went to the storage host")
            return self.send(404)
        if path.startswith("/token"):
            scopes = urllib.parse.parse_qs(urllib.parse.urlsplit(path).query).get("scope", [])
            # Its own repository to pull and push, then any other to pull only.
            if not scopes or not re.fullmatch(r"repository:aglose/apksim(-candidate)?:pull,push", scopes[0]) or any(
                    not re.fullmatch(r"repository:aglose/apksim(-candidate)?:pull", x) for x in scopes[1:]):
                BAD.append(f"token asked for with {path}")
            if self.headers.get("Authorization") != "Basic c29tZW9uZTpzZWNyZXQ=":  # someone:secret
                BAD.append("no basic credentials for the token")
            TOKENS[f"T{len(TOKENS)}"] = scopes
            return self.send(200, json.dumps({"token": f"T{len(TOKENS) - 1}"}).encode())
        token = (self.headers.get("Authorization") or "").removeprefix("Bearer ")
        if token not in TOKENS:
            return self.send(401, b"", [("WWW-Authenticate", f'Bearer realm="http://{host}/token",service="fake"')])
        m = re.match(r"^/v2/(aglose/apksim(?:-candidate)?)/(manifests|blobs)/(.+?)(\?.*)?$", path)
        if not m:
            return self.send(404)
        name, kind, ref, query = m.group(1), m.group(2), m.group(3), urllib.parse.parse_qs((m.group(4) or "?")[1:])
        repo = REPOS[name]
        if not any(x.startswith(f"repository:{name}:") for x in TOKENS[token]):
            BAD.append(f"{self.command} {path} with a token for {TOKENS[token]}")
        n = int(self.headers.get("Content-Length") or 0)
        data = self.rfile.read(n) if n else b""
        if len(data) > pr.STAMP_LAYER_MAX:
            self.big(path)
        if kind == "manifests":
            if self.command in ("GET", "HEAD"):
                d = repo.tags.get(ref, ref)
                if d not in repo.manifests:
                    return self.send(404)
                return self.send(200, repo.manifests[d][1],
                                 [("Content-Type", repo.manifests[d][0]), ("Docker-Content-Digest", d)])
            if self.command == "PUT":
                d = sha(data)
                if ref.startswith("sha256:") and ref != d:
                    BAD.append(f"manifest {d} sent as {ref}")
                    return self.send(400)
                missing = [x["digest"] for x in json.loads(data).get("layers", []) if x["digest"] not in repo.blobs]
                if missing:  # as a registry answers a manifest whose layers its repository lacks
                    BAD.append(f"manifest {d} names {len(missing)} layers {name} lacks")
                    return self.send(400)
                repo.manifests[d] = (self.headers["Content-Type"], data)
                if not ref.startswith("sha256:"):
                    repo.tags[ref] = d
                return self.send(201, b"", [("Docker-Content-Digest", d)])
        if ref == "uploads/" and self.command == "POST":
            d, source = query.get("mount", [""])[0], query.get("from", [""])[0]
            if d and f"repository:{source}:pull" not in [x.removesuffix(",push") for x in TOKENS[token]]:
                BAD.append(f"mount from {source} with a token for {TOKENS[token]}")
            elif d and MOUNTS[0] is True and d in REPOS[source].blobs:
                repo.blobs[d] = REPOS[source].blobs[d]
                return self.send(201, b"", [("Location", f"/v2/{name}/blobs/{d}"), ("Docker-Content-Digest", d)])
            elif d and MOUNTS[0]:
                return self.send(MOUNTS[0])
            session = str(uuid.uuid4())
            OPEN[session] = b""
            return self.send(202, b"", [("Location", f"/v2/{name}/blobs/uploads/{session}?_state=x")])
        if ref.startswith("uploads/") and ref[8:] in OPEN:
            if self.command == "PATCH":
                OPEN[ref[8:]] += data
                if LOST[0]:
                    LOST[0] -= 1
                    return self.send(502)
                return self.send(202, b"", [("Location", f"/v2/{name}/blobs/uploads/{ref[8:]}?_state=y")])
            if self.command == "DELETE":
                del OPEN[ref[8:]]
                return self.send(204)
            if self.command == "PUT":
                data, want = OPEN.pop(ref[8:]) + data, query["digest"][0]
                if sha(data) != want:
                    BAD.append(f"blob {sha(data)} sent as {want}")
                    return self.send(400)
                repo.blobs[want] = data
                return self.send(201, b"", [("Docker-Content-Digest", want)])
        if self.command in ("GET", "HEAD") and ref in repo.blobs:
            if self.command == "HEAD":
                return self.send(200)
            return self.send(307, b"", [("Location", f"http://127.0.0.1:{host.split(':')[1]}/storage/{ref}")])
        return self.send(404 if self.command in ("GET", "HEAD") else 405)

    do_GET = do_HEAD = do_PUT = do_POST = do_PATCH = do_DELETE = handle_any


server = ThreadingHTTPServer(("127.0.0.1", 0), Registry)
threading.Thread(target=server.serve_forever, daemon=True).start()
HOST = f"localhost:{server.server_address[1]}"
R = f"{HOST}/aglose/apksim"
RC = f"{R}-candidate"
os.environ.update(REGISTRY_USER="someone", REGISTRY_TOKEN="secret")
for k in ("http_proxy", "HTTP_PROXY", "https_proxy", "HTTPS_PROXY", "all_proxy", "ALL_PROXY"):
    os.environ.pop(k, None)

amd_candidate = pr.check_image(f"{R}:candidate-amd64", CV, "linux/amd64", True)
arm_candidate = pr.check_image(f"{R}:candidate-arm64", CV, "linux/arm64", True)
check(amd_candidate == f"{R}@{amd_image}" and arm_candidate == f"{R}@{arm_image}",
      "check_image: a candidate by tag, and an index's entry for the platform past its attestation")
tags = dict(TAGS)
amd = pr.promote_image(amd_candidate, "1.2.3", R, "linux/amd64", True, CV)
arm = pr.promote_image(f"{R}@{arm_index}", "1.2.3", R, "linux/arm64", True, CV)  # an index names it too
index = pr.make_index(R, [amd, arm], True)
check(TAGS == tags, "promote_image and make_index push by digest: no tag moved")
for arch in ("amd64", "arm64"):
    pr.check_image(index, "1.2.3", f"linux/{arch}", True)


def promoted_as_candidate(new, old, source=MAIN):
    """Whether new, in the released image's repository, is source's candidate old with the version 1.2.3 and no more."""
    old_mt, old_body = source.manifests[old]
    new_mt, new_body = MANIFESTS[new.split("@")[1]]
    o, n = json.loads(old_body), json.loads(new_body)
    oc, nc = json.loads(source.blobs[o["config"]["digest"]]), json.loads(BLOBS[n["config"]["digest"]])
    raw = gzip.decompress(BLOBS[n["layers"][-1]["digest"]])
    with tarfile.open(fileobj=io.BytesIO(raw)) as t:
        entries = [(m.name, m.mode, m.mtime, t.extractfile(m).read() if m.isfile() else None) for m in t]
    return (new_mt == old_mt and n["layers"][:-1] == o["layers"] and n["layers"][-1]["mediaType"] == pr.LAYER_TYPE[old_mt]
            and nc["config"]["Labels"][pr.VERSION_LABEL] == "1.2.3" and nc["config"]["Env"] == oc["config"]["Env"]
            and nc["rootfs"]["diff_ids"] == oc["rootfs"]["diff_ids"] + [sha(raw)]
            and nc["history"][:-1] == oc["history"] and nc["history"][-1].get("created") == oc["created"]
            and entries == [("opt/apksim/work", 0o755, 1764000000, None),
                            ("opt/apksim/work/release", 0o644, 1764000000, b"1.2.3\n"),
                            ("opt/apksim/work/app.aot.release", 0o644, 1764000000, b"1.2.3\n")])


for arch, new, old in (("amd64", amd, amd_image), ("arm64", arm, arm_image)):
    check(promoted_as_candidate(new, old),
          f"promote_image ({arch}, {'Docker' if arch == 'amd64' else 'OCI'} manifest, "
          f"{'tar' if arch == 'arm64' else 'gzip'} stamp layer): the candidate's layers and one gzip layer of the version files "
          "saying the version; the label, diff_ids and history to match")
check(pr.promote_image(amd_candidate, "1.2.3", R, "linux/amd64", True, CV) == amd
      and pr.make_index(R, [amd, arm], True) == index, "promoting again pushes the same digests")
pr.tag_image(amd, [f"{R}:1.2.3-amd64"], True)
pr.tag_image(arm, [f"{R}:1.2.3-arm64"], True)
pr.tag_image(index, [f"{R}:1.2.3"], True)
check(TAGS["1.2.3-amd64"] == amd.split("@")[1] and TAGS["1.2.3-arm64"] == arm.split("@")[1]
      and TAGS["1.2.3"] == index.split("@")[1], "tag_image: each tag names what it was given")
check(pr.check_image(f"{R}:1.2.3", "1.2.3", "linux/arm64", True) == arm, "check_image: the tagged index")
check(not BAD, "the registry saw the token asked for with pull,push and basic credentials, never sent to the storage "
      "host, every digest right, and no big layer read or sent" + (f"; but {BAD[:3]}" if BAD else ""))
check(sum(1 for _, _, p in LOG if p.startswith("/storage/")) > 0, "blob reads went through the storage host")

# Candidates in a repository of their own, as release.yml pushes them: the registry mounts their layers.
own_amd_ref = pr.check_image(f"{RC}:amd64", CV, "linux/amd64", True)
own_arm_ref = pr.check_image(f"{RC}:arm64", CV, "linux/arm64", True)
check(own_amd_ref == f"{RC}@{own_amd}" and own_arm_ref == f"{RC}@{own_arm}",
      "check_image: a candidate in the candidates' own repository, by its tag")


def layers_of(d):
    return [layer["digest"] for layer in json.loads(CAND.manifests[d][1])["layers"]]


def mounts_since(n):
    return [p for c, _, p in LOG[n:] if c == "POST" and "mount=" in p]


tags, own_tags, tokens, seen = dict(TAGS), dict(CAND.tags), len(TOKENS), len(LOG)
across = pr.promote_image(own_amd_ref, "1.2.3", R, "linux/amd64", True, CV)
check(promoted_as_candidate(across, own_amd, CAND) and all(BLOBS.get(d) == CAND.blobs[d] for d in layers_of(own_amd))
      and [p.split("?")[1] for p in mounts_since(seen)] == [urllib.parse.urlencode(
          {"mount": layers_of(own_amd)[0], "from": "aglose/apksim-candidate"})]
      and ["repository:aglose/apksim:pull,push", "repository:aglose/apksim-candidate:pull"] in list(TOKENS.values())[tokens:]
      and not OPEN and not BAD and TAGS == tags and CAND.tags == own_tags,
      "promote_image from the candidates' repository: the layer the target lacks mounted with a token that may pull "
      "there (the one it has, left alone), no big layer read or sent, no upload left open, no tag moved" + (f"; but {BAD[:3]}" if BAD else ""))
seen = len(LOG)
MANIFESTS[own_amd] = CAND.manifests[own_amd]  # the same candidate beside the target, whose layers are there by now
store(CAND.blobs[json.loads(CAND.manifests[own_amd][1])["config"]["digest"]])
check(pr.promote_image(own_amd_ref, "1.2.3", R, "linux/amd64", True, CV) == across and not mounts_since(seen)
      and pr.promote_image(f"{R}@{own_amd}", "1.2.3", R, "linux/amd64", True, CV) == across,
      "promoting it again mounts nothing and pushes the same digest, the one a candidate beside the target gives")

# A registry that opens an upload instead of mounting: the layer is read and sent, through a file.
MOUNTS[0], COPYING[0], seen = False, True, len(LOG)
copied = pr.promote_image(f"{RC}@{CAND.tags['arm64']}", "1.2.3", R, "linux/arm64", True, CV)
MOUNTS[0], COPYING[0] = True, False
check(promoted_as_candidate(copied, own_arm, CAND) and all(BLOBS.get(d) == CAND.blobs[d] for d in layers_of(own_arm))
      and len(mounts_since(seen)) == 1 and sum(1 for c, _, _ in LOG[seen:] if c == "PATCH") == 1
      and len(COPIES) == 2 and not OPEN and not BAD,
      "promote_image where the registry does not mount: the layer copied whole (read once and sent once), its "
      "upload ended" + (f"; but {BAD[:3]}" if BAD else ""))
MOUNTS[0], COPYING[0], CORRUPT[0], manifests, seen = False, True, True, len(MANIFESTS), len(LOG)
refuses("a layer that comes back wrong", lambda: pr.promote_image(
    f"{RC}@{own_bad}", "1.2.3", R, "linux/amd64", True, CV), "came back as")
MOUNTS[0], COPYING[0], CORRUPT[0] = True, False, False
check(len(MANIFESTS) == manifests and layers_of(own_bad)[0] not in BLOBS and not OPEN
      and sum(1 for c, _, _ in LOG[seen:] if c == "DELETE") == 1 and not BAD,
      "and then no layer and no manifest is pushed, and the upload it opened is deleted")
# A registry that refuses the mount outright (a token that may not mount from there): copied all the same.
MOUNTS[0], COPYING[0], seen, copies = 403, True, len(LOG), len(COPIES)
refused = pr.promote_image(f"{RC}@{own_403}", "1.2.3", R, "linux/amd64", True, CV)
MOUNTS[0], COPYING[0] = True, False
check(promoted_as_candidate(refused, own_403, CAND) and all(BLOBS.get(d) == CAND.blobs[d] for d in layers_of(own_403))
      and len(mounts_since(seen)) == 1 and sum(1 for c, _, _ in LOG[seen:] if c == "PATCH") == 1
      and len(COPIES) == copies + 2 and not OPEN and not BAD,
      "promote_image where the registry answers the mount with 403: the layer copied through an upload of its own"
      + (f"; but {BAD[:3]}" if BAD else ""))
# A read that ends early is read again; a PATCH the registry stored and answered with an error is not sent to that
# upload again (it would be there twice): the upload is deleted and the layer sent whole to a new one.
MOUNTS[0], COPYING[0], SHORT[0], LOST[0], seen, sleep = False, True, 1, 1, len(LOG), pr.time.sleep
pr.time.sleep = lambda s: None
try:
    lost = pr.promote_image(f"{RC}@{own_lost}", "1.2.3", R, "linux/amd64", True, CV)
finally:
    pr.time.sleep = sleep
MOUNTS[0], COPYING[0] = True, False
since = [c for c, _, _ in LOG[seen:]]
check(promoted_as_candidate(lost, own_lost, CAND) and all(BLOBS.get(d) == CAND.blobs[d] for d in layers_of(own_lost))
      and since.count("PATCH") == 2 and since.count("DELETE") == 1 and not SHORT[0] and not LOST[0]
      and sum(1 for c, _, p in LOG[seen:] if c == "GET" and p.startswith("/storage/") and p.split("/")[2] in BIG) == 2
      and not OPEN and not BAD,
      "a layer whose read ends early is read again, and one whose PATCH is answered 502 goes whole to a new upload"
      + (f"; but {BAD[:3]}" if BAD else ""))
refuses("a candidate from some other repository", lambda: pr.promote_image(
    f"{HOST}/aglose/other@{own_amd}", "1.2.3", R, "linux/amd64", True, CV), "-candidate")
refuses("a candidate of another version", lambda: pr.promote_image(
    amd_candidate, "1.2.4", R, "linux/amd64", True, "0.0.0-ci.fffffff"), "is version")
refuses("a stamp file saying another version", lambda: pr.promote_image(
    f"{R}@{odd_image}", "1.2.3", R, "linux/amd64", True, CV), "app.aot.release says")
refuses("a candidate by tag", lambda: pr.promote_image(f"{R}:candidate-amd64", "1.2.3", R, "linux/amd64", True),
        "by digest")
refuses("the wrong platform", lambda: pr.promote_image(amd_candidate, "1.2.3", R, "linux/arm64", True), "not linux/arm64")
refuses("a target on another registry", lambda: pr.promote_image(
    amd_candidate, "1.2.3", "other.example/aglose/apksim", "linux/amd64", True), "candidate's registry")
refuses("a target that is a digest", lambda: pr.promote_image(amd_candidate, "1.2.3", amd, "linux/amd64", True),
        "REPO:TAG")
refuses("not a version", lambda: pr.promote_image(amd_candidate, "v1.2", R, "linux/amd64", True), "not a version")
refuses("tagging by tag", lambda: pr.tag_image(f"{R}:1.2.3", [f"{R}:x"], True), "by digest")
refuses("a tag in another repository", lambda: pr.tag_image(amd, [f"{HOST}/other/repo:x"], True), "a tag in")
refuses("an image of another version", lambda: pr.check_image(f"{R}:1.2.3", "1.2.4", "linux/amd64", True),
        "version label")


# ---- cmd_promote, GitHub faked ------------------------------------------------------------------------------------

with tempfile.TemporaryDirectory() as tmp:
    dist, digests, out = (os.path.join(tmp, d) for d in ("dist", "digests", "out"))
    os.makedirs(dist)
    make_candidate_dist(dist)
    for arch, ref in (("amd64", own_amd_ref), ("arm64", own_arm_ref)):  # as release.yml's image job writes them
        os.makedirs(os.path.join(digests, arch))
        with open(os.path.join(digests, arch, "digest"), "w") as f:
            f.write(ref + "\n")
    saved = pr.find_candidate, pr.wait_artifact, pr.download, pr.parse_ref
    waited = []
    pr.find_candidate = lambda repo, wf, commit, version=None: ({"id": 42, "head_sha": "abc1234" + "0" * 33, "html_url": "run"},
                                                  ["README.md"])
    pr.wait_artifact = lambda repo, run, name, deadline: (waited.append(name), 0.0)[1]
    pr.download = lambda repo, run, name, dest: shutil.copytree(
        dist if name == "dist" else os.path.join(digests, name.split("-")[1]), dest)
    pr.parse_ref = lambda ref, insecure, real=saved[3]: real(ref, True)
    os.environ["GITHUB_OUTPUT"] = os.path.join(tmp, "outputs")
    readme = os.path.join(tmp, "README.md")
    with open(readme, "w") as f:
        f.write("# apksim\n")
    tags, own_tags = dict(TAGS), dict(CAND.tags)
    try:
        pr.cmd_promote(argparse.Namespace(version="1.2.4", image=R, out=out, readme=readme, timeout=60,
                                          commit="f" * 40, repo="o/r", workflow="release.yml"))
    finally:
        pr.find_candidate, pr.wait_artifact, pr.download, pr.parse_ref = saved
        del os.environ["GITHUB_OUTPUT"]
        outputs = dict(line.strip().split("=", 1) for line in open(os.path.join(tmp, "outputs")))
    read = set(re.findall(r"steps\.promote\.outputs\.([\w-]+)", WORKFLOW))
    # The three workers can start in any order. Each artifact must still be requested exactly once.
    check(sorted(waited) == ["candidate-amd64", "candidate-arm64", "dist"] and TAGS == tags and CAND.tags == own_tags
          and outputs.get("candidate-run") == "42" and read <= set(outputs)
          and sorted(os.listdir(out)) == ["SHA256SUMS", "apksim-1.2.4-macos-arm64.tar.gz", "apksim-launcher.jar",
                                              "apksim-testapp-1.2.4.apk"],
          f"cmd_promote: the Mac files, by digest only, and every output release.yml reads ({', '.join(sorted(read))})")
server.shutdown()


# ---- gh tries a failed call again ---------------------------------------------------------------------------------

calls = []


def flaky(cmd, **kwargs):
    calls.append(cmd)
    ok = len(calls) >= 3
    return subprocess.CompletedProcess(cmd, 0 if ok else 1, '{"ok": 1}' if ok else "", "" if ok else "HTTP 502")


saved = pr.subprocess.run, pr.time.sleep
pr.subprocess.run, pr.time.sleep = flaky, lambda s: None
try:
    check(pr.gh_api("rate_limit") == {"ok": 1} and len(calls) == 3, "gh: a failed call is tried again")
finally:
    pr.subprocess.run, pr.time.sleep = saved

print(f"\n{len(failures)} failed" if failures else "\npromote-release.py: all checks passed")
sys.exit(1 if failures else 0)
