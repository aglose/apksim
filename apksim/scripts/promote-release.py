#!/usr/bin/env python3
"""Makes a release out of a release candidate, without rebuilding it (release.yml's `promote` job).

A candidate is what release.yml built and checked for a commit on main or on a release branch, with the version 0.0.0-ci.SHA7: the Mac
package (scripts/package-release.sh, checked as an installed copy) and an image per architecture (docker/Dockerfile,
pushed as ghcr.io/aglose/apksim-candidate:ARCH, a package of their own: the newest push is what the released image's
page on GitHub offers to pull). A release gives them its version, and nothing else changes:

  promote-release.py promote VERSION --image REPO --out DIR [--readme FILE]
      What a tag's run does: finds the candidate (as `candidate`), waits for the run that builds it to upload it,
      then `mac`, `image` for both architectures and `index`, all pushed by digest (no tag moves), and `check-image`
      on the index. Writes candidate-run, digest-amd64, digest-arm64 and index to $GITHUB_OUTPUT: release.yml tags
      them (`tag`) once the draft release exists. Promoting the same candidate as the same version again pushes the
      same digests.
  promote-release.py candidate [--commit SHA] [--version VERSION]
      Which run has the candidate for SHA (default $GITHUB_SHA), on VERSION's branch release/VERSION (a manual run) or
      else on main: the newest one for SHA or a commit before it, if the commits between change only paths no release is built from (INERT below; README.md is swapped in).
  promote-release.py mac FROM_DIR VERSION OUT_DIR [--readme FILE]
      FROM_DIR holds the candidate's apksim-OLD-macos-arm64.tar.gz, apksim-testapp-OLD.apk, apksim-launcher.jar and
      SHA256SUMS. OUT_DIR gets them for VERSION (the jar, the JVM client, names no version and is copied as it is): the tarball's top folder renamed and work/release (what `apksim --version` prints, and what
      marks an installed release) saying VERSION; every other entry copied as it is, header and bytes. --readme ships
      another README.md, the one file in the tarball a docs-only commit after the candidate can change.
  promote-release.py image CANDIDATE VERSION TARGET --platform linux/ARCH
      CANDIDATE is REPO@sha256:... (an image, or an index holding one for ARCH). Pushes TARGET (REPO:TAG, or REPO to
      push by digest only): the candidate's layers, then one layer that writes the version files the candidate's own
      last stamp wrote (work/release and app.aot.release, Dockerfile's last RUN) with VERSION, and the version label.
      Only manifests, the config and that layer are fetched or sent: the candidate's other layers stay in the
      registry, so it takes seconds. TARGET may be REPO where the candidate is in REPO-candidate (as a release's
      is): each layer it lacks is mounted from the candidate's (no bytes move), or, where the registry does not
      mount, copied through a temporary file.
  promote-release.py index TARGET REF...
      Pushes TARGET (REPO:TAG, or REPO to push by digest only) as an index of the images REF... (REPO:TAG or
      REPO@sha256:...), as `docker buildx imagetools create` would.
  promote-release.py tag REF TARGET...
      Points each TARGET (REPO:TAG, in REF's repository) at REF (REPO@sha256:..., an image or an index).
  promote-release.py check-image REF VERSION --platform linux/ARCH [--digest-file FILE]
      Fails unless the image says VERSION: its version label, and the newest version files in its layers. FILE gets
      REPO@sha256:... of the image (for an index, its entry for ARCH).

Registry access: REGISTRY_USER and REGISTRY_TOKEN (a GitHub token for ghcr.io) when set, else anonymous (a public image
reads without); `image` into another repository asks for a token that may pull from the candidate's as well.
--insecure speaks plain HTTP (a local registry in tests). GitHub's API (promote, candidate): the `gh` command, with
GH_TOKEN in a workflow (actions: read).

It refuses a candidate whose files name its version anywhere but the version files (that copy would then be stale), a
tarball with entries outside its top folder or a link into it by name, and a test app whose SHA-256 is not the
tarball's work/testapp.sha256 (the first launch's training checks the download against it).
"""
import argparse
import base64
import concurrent.futures
import gzip
import hashlib
import http.client
import io
import json
import os
import re
import shutil
import subprocess
import sys
import tarfile
import tempfile
import time
import urllib.error
import urllib.parse
import urllib.request

MAC_TARBALL = re.compile(r"^apksim-(.+)-macos-arm64\.tar\.gz$")
RELEASE_VERSION = re.compile(r"^[0-9]+\.[0-9]+\.[0-9]+([-+][0-9A-Za-z.-]+)?$")
VERSION_LABEL = "org.opencontainers.image.version"
# The files docker/Dockerfile's last RUN writes for a release (app.aot.release only beside a startup cache).
STAMP_FILES = ("opt/apksim/work/release", "opt/apksim/work/app.aot.release")
STAMP_LAYER_MAX = 1 << 20  # the stamp layer is a few hundred bytes; never fetch a big layer to look for it

# What a commit on main can change without changing what a release is built from or ships: neither the tarball nor the
# images hold these (docker-build.sh's context has no docs; package-release.sh ships README.md alone, which `mac
# --readme` swaps in). release.yml's paths-ignore for main lists the same paths: keep the two in step.
INERT = re.compile(r"^(docs/|website/|\.claude/)|^(README|AGENTS|CLAUDE)\.md$")
CANDIDATE_FILES = 300  # GitHub's compare lists at most 300 files; past that, it cannot say what changed

OCI_INDEX = "application/vnd.oci.image.index.v1+json"
DOCKER_LIST = "application/vnd.docker.distribution.manifest.list.v2+json"
OCI_MANIFEST = "application/vnd.oci.image.manifest.v1+json"
DOCKER_MANIFEST = "application/vnd.docker.distribution.manifest.v2+json"
MANIFEST_TYPES = (OCI_INDEX, DOCKER_LIST, OCI_MANIFEST, DOCKER_MANIFEST)
LAYER_TYPE = {OCI_MANIFEST: "application/vnd.oci.image.layer.v1.tar+gzip",
              DOCKER_MANIFEST: "application/vnd.docker.image.rootfs.diff.tar.gzip"}
# Layers a candidate may have: gzip, or plain tar (a `docker push` of a loaded image can send its layers as they are:
# promote-check's arm64 one, loaded on an amd64 runner, did). The added layer is gzip whatever the others are.
GZIP_LAYERS = tuple(LAYER_TYPE.values())
TAR_LAYERS = ("application/vnd.oci.image.layer.v1.tar", "application/vnd.docker.image.rootfs.diff.tar")
# Where main's candidates are: the released image's repository with this after its name (release.yml's `image` job).
# A candidate from any other repository is refused.
CANDIDATE_SUFFIX = "-candidate"
UPLOAD_TIMEOUT = 900  # seconds for the registry to answer a copied layer's PATCH or PUT: over 1 GB to store


def fail(msg):
    sys.exit(f"promote-release.py: {msg}")


def sha256_file(path):
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for block in iter(lambda: f.read(1 << 20), b""):
            h.update(block)
    return h.hexdigest()


def digest(data):
    return "sha256:" + hashlib.sha256(data).hexdigest()


# ---- The Mac package ----------------------------------------------------------------------------------------------

def check_sums(folder, names):
    """FROM_DIR's SHA256SUMS must list each file with its hash (a truncated or wrong download stops here)."""
    sums = {}
    with open(os.path.join(folder, "SHA256SUMS")) as f:
        for line in f:
            parts = line.split()
            if len(parts) == 2:
                sums[parts[1].lstrip("*")] = parts[0]
    for n in names:
        if n not in sums:
            fail(f"{folder}/SHA256SUMS does not list {n}")
        if sha256_file(os.path.join(folder, n)) != sums[n]:
            fail(f"{n} does not match its SHA-256 in {folder}/SHA256SUMS")


def restamp_tarball(src, dst, old, new, readme):
    """Copies tarball src to dst for version new. Returns the test app hash it ships (work/testapp.sha256)."""
    old_top, new_top = f"apksim-{old}-macos-arm64", f"apksim-{new}-macos-arm64"
    release, readme_name = f"{old_top}/work/release", f"{old_top}/README.md"
    seen, testapp_sha = set(), None

    def rename(name):
        if name == old_top or name.startswith(old_top + "/"):
            return new_top + name[len(old_top):]
        fail(f"{name} is outside the tarball's top folder {old_top}")

    with tarfile.open(src, "r:gz") as tin, open(dst + ".tmp", "wb") as raw:
        with gzip.GzipFile(filename="", fileobj=raw, mode="wb", compresslevel=6, mtime=0) as gz:
            with tarfile.open(fileobj=gz, mode="w|", format=tarfile.PAX_FORMAT) as tout:
                for m in tin:
                    out = m.replace(name=rename(m.name), deep=False)
                    # A name or link in a pax record would win over the header's: let tarfile write the new ones.
                    out.pax_headers = {k: v for k, v in m.pax_headers.items() if k not in ("path", "linkpath")}
                    if m.islnk():
                        out.linkname = rename(m.linkname)
                    elif m.issym() and old_top in m.linkname:
                        fail(f"{m.name} links to {m.linkname}, by the top folder's name")
                    if not m.isfile():
                        tout.addfile(out)
                        continue
                    data = tin.extractfile(m).read()
                    if m.name == release:
                        seen.add(m.name)
                        if data != (old + "\n").encode():
                            fail(f"{m.name} says {data!r}, not the candidate's version {old!r}")
                        data = (new + "\n").encode()
                    elif m.name == readme_name and readme is not None:
                        seen.add(m.name)
                        data = readme
                    elif old.encode() in data:
                        fail(f"{m.name} names the candidate's version {old}: teach promote-release.py to stamp it")
                    if m.name == f"{old_top}/work/testapp.sha256":
                        testapp_sha = data.decode().strip()
                    out.size = len(data)
                    tout.addfile(out, io.BytesIO(data))
    if release not in seen:
        fail(f"the tarball has no {release}")
    if readme is not None and readme_name not in seen:
        fail(f"the tarball has no {readme_name} to replace")
    if not testapp_sha:
        fail(f"the tarball has no {old_top}/work/testapp.sha256")
    os.replace(dst + ".tmp", dst)
    return testapp_sha


CLIENT_JAR = "apksim-launcher.jar"  # the JVM client: the same name and bytes in every version


def promote_mac(from_dir, version, out_dir, readme=None, from_version=None):
    """The candidate's Mac files in from_dir as version's in out_dir, with their SHA256SUMS."""
    if not RELEASE_VERSION.match(version):
        fail(f"{version!r} is not a version (X.Y.Z)")
    tars = [n for n in os.listdir(from_dir) if MAC_TARBALL.match(n)]
    if len(tars) != 1:
        fail(f"{from_dir} should hold one apksim-*-macos-arm64.tar.gz, not {tars}")
    old = MAC_TARBALL.match(tars[0]).group(1)
    if from_version and old != from_version:
        fail(f"{tars[0]} is version {old}, not the candidate's {from_version}")
    old_apk = f"apksim-testapp-{old}.apk"
    check_sums(from_dir, [tars[0], old_apk, CLIENT_JAR])
    os.makedirs(out_dir, exist_ok=True)
    tar, apk = f"apksim-{version}-macos-arm64.tar.gz", f"apksim-testapp-{version}.apk"
    started = time.time()
    testapp_sha = restamp_tarball(os.path.join(from_dir, tars[0]), os.path.join(out_dir, tar), old, version, readme)
    for src, dst in ((old_apk, apk), (CLIENT_JAR, CLIENT_JAR)):
        fd, tmp = tempfile.mkstemp(dir=out_dir)
        os.close(fd)
        shutil.copyfile(os.path.join(from_dir, src), tmp)
        os.chmod(tmp, 0o644)
        os.replace(tmp, os.path.join(out_dir, dst))
    apk_sha = sha256_file(os.path.join(out_dir, apk))
    if apk_sha != testapp_sha:
        fail(f"{old_apk} is {apk_sha}, but the tarball's work/testapp.sha256 says {testapp_sha}")
    # As `shasum -a 256 TARBALL APK JAR` writes it (release.yml's full build; the tap job reads it).
    lines = [f"{sha256_file(os.path.join(out_dir, n))}  {n}\n" for n in (tar, apk, CLIENT_JAR)]
    with open(os.path.join(out_dir, "SHA256SUMS"), "w") as f:
        f.writelines(lines)
    print(f"{tars[0]} -> {tar} ({os.path.getsize(os.path.join(out_dir, tar)) // 1000000} MB, "
          f"{time.time() - started:.0f} s)")
    sys.stdout.writelines(lines)
    sys.stdout.flush()


def cmd_mac(a):
    promote_mac(a.from_dir, a.version, a.out_dir, open(a.readme, "rb").read() if a.readme else None)


# ---- Images (the OCI distribution API) ----------------------------------------------------------------------------

class NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, *args, **kwargs):
        return None  # followed by hand: a blob's redirect goes to storage that must not get the registry's token


class Registry:
    def __init__(self, host, repo, insecure=False):
        self.host, self.repo = host, repo
        self.base = f"{'http' if insecure else 'https'}://{host}"
        self.token = None
        self.reads = []  # other repositories on this host the token is to read as well (mount_blob's sources)
        self.opener = urllib.request.build_opener(NoRedirect)

    def _auth(self, challenge):
        """Gets a bearer token for the challenge's realm (Docker's token flow); basic credentials if given."""
        params = dict(re.findall(r'(\w+)="([^"]*)"', challenge))
        if not challenge.lower().startswith("bearer") or "realm" not in params:
            fail(f"{self.host} asks for {challenge!r}, which this does not speak")
        q = [("service", params.get("service", self.host)),
             ("scope", f"repository:{self.repo}:pull,push" if os.environ.get("REGISTRY_TOKEN") else
              f"repository:{self.repo}:pull")] + [("scope", f"repository:{r}:pull") for r in self.reads]
        req = urllib.request.Request(params["realm"] + "?" + urllib.parse.urlencode(q))
        if os.environ.get("REGISTRY_TOKEN"):
            cred = f"{os.environ.get('REGISTRY_USER', 'token')}:{os.environ['REGISTRY_TOKEN']}"
            req.add_header("Authorization", "Basic " + base64.b64encode(cred.encode()).decode())
        with urllib.request.urlopen(req, timeout=60) as r:
            body = json.load(r)
        self.token = body.get("token") or body.get("access_token")

    def request(self, method, path, data=None, headers=None, retry=True, stream=False, accept=(), retries=4,
                timeout=120):
        """(status, headers, body). data is bytes, or an open file (sent from its start, with a Content-Length in
        headers). With stream, the body is the open response, for the caller to read and close. An error status in
        accept is returned, not fatal. retries is how often a request the registry failed or never answered is sent
        again: 0 for one that is not safe to send twice (an upload's PATCH appends)."""
        url = path if path.startswith("http") else f"{self.base}/v2/{self.repo}/{path}"
        for attempt in range(5):
            if hasattr(data, "seek"):
                data.seek(0)
            req = urllib.request.Request(url, data=data, method=method, headers=dict(headers or {}))
            if self.token and urllib.parse.urlsplit(url).netloc == self.host:
                req.add_header("Authorization", f"Bearer {self.token}")
            try:
                r = self.opener.open(req, timeout=timeout)
                if stream:
                    return r.status, {k.lower(): v for k, v in r.headers.items()}, r
                with r:
                    return r.status, {k.lower(): v for k, v in r.headers.items()}, r.read()
            except urllib.error.HTTPError as e:
                if e.code == 401 and retry and attempt == 0 and e.headers.get("WWW-Authenticate"):
                    self._auth(e.headers["WWW-Authenticate"])
                    continue
                if e.code in (301, 302, 303, 307, 308) and method in ("GET", "HEAD"):
                    url = urllib.parse.urljoin(url, e.headers["Location"])
                    continue
                if e.code in (429, 500, 502, 503, 504) and attempt < retries:
                    time.sleep(2 * (attempt + 1))
                    continue
                if e.code in accept:
                    return e.code, {k.lower(): v for k, v in e.headers.items()}, e.read()
                fail(f"{method} {url}: HTTP {e.code} {e.read()[:300]!r}")
            except urllib.error.URLError as e:
                if attempt < retries:
                    time.sleep(2 * (attempt + 1))
                    continue
                fail(f"{method} {url}: {e}")
        fail(f"{method} {url}: no answer")

    def manifest(self, ref):
        """(media type, body bytes, digest) of a manifest or index, by tag or digest."""
        _, h, body = self.request("GET", f"manifests/{ref}", headers={"Accept": ", ".join(MANIFEST_TYPES)})
        mt = json.loads(body).get("mediaType") or h.get("content-type", "").split(";")[0]
        d = digest(body)
        if ref.startswith("sha256:") and ref != d:
            fail(f"{self.repo}@{ref} came back as {d}")
        return mt, body, d

    def image(self, ref, platform):
        """The image manifest for platform: ref itself, or the entry for platform of the index ref names."""
        mt, body, d = self.manifest(ref)
        if mt in (OCI_INDEX, DOCKER_LIST):
            os_, arch = platform.split("/", 1)
            hits = [m for m in json.loads(body)["manifests"]
                    if (m.get("platform") or {}).get("os") == os_ and (m.get("platform") or {}).get("architecture") == arch]
            if len(hits) != 1:
                fail(f"{self.repo}@{d} has {len(hits)} images for {platform}")
            mt, body, d = self.manifest(hits[0]["digest"])
        if mt not in (OCI_MANIFEST, DOCKER_MANIFEST):
            fail(f"{self.repo}@{d} is a {mt}, not an image manifest")
        return mt, json.loads(body), d

    def blob(self, d):
        _, _, body = self.request("GET", f"blobs/{d}")
        if digest(body) != d:
            fail(f"blob {d} came back as {digest(body)}")
        return body

    def has_blob(self, d):
        try:
            status, _, _ = self.request("HEAD", f"blobs/{d}")
            return status == 200
        except SystemExit:
            return False

    def put_blob(self, data):
        d = digest(data)
        if self.has_blob(d):
            return d
        _, h, _ = self.request("POST", "blobs/uploads/", data=b"", headers={"Content-Length": "0"})
        loc = urllib.parse.urljoin(f"{self.base}/v2/{self.repo}/blobs/uploads/", h["location"])
        sep = "&" if "?" in loc else "?"
        self.request("PUT", f"{loc}{sep}digest={urllib.parse.quote(d)}", data=data,
                     headers={"Content-Type": "application/octet-stream", "Content-Length": str(len(data))})
        return d

    def mount_blob(self, d, size, src):
        """Makes blob d (size bytes) of src, another repository on this host, this repository's too: mounted, which
        moves no bytes, or copied through a temporary file where the registry opens an upload instead."""
        if self.has_blob(d):
            return "there"
        q = urllib.parse.urlencode({"mount": d, "from": src.repo})
        # 201: mounted. 202: not mounted (the registry does not mount), and an upload is open. An error (the token
        # may not mount from src, say) is no reason to give up either: the copy opens an upload of its own.
        status, h, _ = self.request("POST", f"blobs/uploads/?{q}", data=b"", headers={"Content-Length": "0"},
                                    accept=(400, 401, 403, 404, 405))
        if status == 201:
            return "mounted"
        uploads = f"{self.base}/v2/{self.repo}/blobs/uploads/"
        loc = urllib.parse.urljoin(uploads, h["location"]) if status == 202 else None

        def drop():
            try:  # the upload it opened, which the registry would else keep for a while
                self.request("DELETE", loc, retries=0, accept=range(400, 600))
            except BaseException:
                pass

        try:
            with tempfile.TemporaryFile() as f:
                for attempt in range(3):  # a read that breaks off or ends early is started again; a wrong blob is not
                    f.seek(0)
                    f.truncate()
                    sha, n = hashlib.sha256(), 0
                    try:
                        _, _, r = src.request("GET", f"blobs/{d}", stream=True)
                        with r:
                            for chunk in iter(lambda: r.read(1 << 20), b""):
                                sha.update(chunk)
                                f.write(chunk)
                                n += len(chunk)
                        if n < size:
                            raise OSError(f"ended after {n} of {size} bytes")
                        break
                    except (OSError, http.client.HTTPException) as e:
                        if attempt == 2:
                            fail(f"blob {d} of {src.repo}: {e}")
                        time.sleep(2 * (attempt + 1))
                if (f"sha256:{sha.hexdigest()}", n) != (d, size):
                    fail(f"blob {d} ({size} bytes) of {src.repo} came back as sha256:{sha.hexdigest()} ({n} bytes)")
                # As `docker push` sends a layer: the bytes in one PATCH, then a PUT that names the digest. Neither
                # is sent twice to one upload (a PATCH that arrived and was not answered would be there twice):
                # an upload that fails is dropped and another one opened.
                for attempt in range(3):
                    try:
                        if attempt and self.has_blob(d):
                            break  # the PUT arrived, and its answer did not
                        if loc is None:
                            _, h, _ = self.request("POST", "blobs/uploads/", data=b"", headers={"Content-Length": "0"})
                            loc = urllib.parse.urljoin(uploads, h["location"])
                        _, h, _ = self.request("PATCH", loc, data=f, retries=0, timeout=UPLOAD_TIMEOUT, headers={
                            "Content-Type": "application/octet-stream", "Content-Length": str(size)})
                        loc = urllib.parse.urljoin(uploads, h["location"])
                        sep = "&" if "?" in loc else "?"
                        self.request("PUT", f"{loc}{sep}digest={urllib.parse.quote(d)}", data=b"", retries=0,
                                     timeout=UPLOAD_TIMEOUT, headers={"Content-Length": "0"})
                        loc = None
                        break
                    except (SystemExit, OSError, http.client.HTTPException):
                        if loc:
                            drop()
                            loc = None
                        if attempt == 2:
                            raise
                        time.sleep(2 * (attempt + 1))
        except BaseException:
            if loc:
                drop()
            raise
        return "copied"

    def put_manifest(self, ref, mt, body):
        _, h, _ = self.request("PUT", f"manifests/{ref}", data=body, headers={"Content-Type": mt})
        if h.get("docker-content-digest", digest(body)) != digest(body):
            fail(f"{self.repo}: the registry stored {h['docker-content-digest']} for manifest {digest(body)}")
        return digest(body)


def parse_ref(ref, insecure):
    """REPO:TAG, REPO@sha256:... or REPO (host/name...) into (Registry, tag-or-digest-or-None)."""
    m = re.match(r"^([^/]+)/([^:@]+(?:/[^:@]+)*)(?:(@sha256:[0-9a-f]{64})|:([\w][\w.-]{0,127}))?$", ref)
    if not m or ("." not in m.group(1) and ":" not in m.group(1) and m.group(1) != "localhost"):
        fail(f"{ref!r} is not HOST/NAME[:TAG|@sha256:...]")
    return Registry(m.group(1), m.group(2), insecure), (m.group(3) or "")[1:] or m.group(4)


def stamp_layer(reg, manifest):
    """(index, member names and contents) of the newest small layer that holds work/release: the version stamp."""
    for i in range(len(manifest["layers"]) - 1, -1, -1):
        layer = manifest["layers"][i]
        if layer["size"] > STAMP_LAYER_MAX:
            continue
        if layer["mediaType"] not in GZIP_LAYERS + TAR_LAYERS:
            fail(f"layer {layer['digest']} is {layer['mediaType']}: promote-release.py reads tar and gzip layers")
        data = reg.blob(layer["digest"])
        with tarfile.open(fileobj=io.BytesIO(gzip.decompress(data) if layer["mediaType"] in GZIP_LAYERS else data)) as t:
            members = t.getmembers()
            if any(m.name == STAMP_FILES[0] for m in members):
                return i, [(m, t.extractfile(m).read() if m.isfile() else None) for m in members]
    fail("no layer holds opt/apksim/work/release: not a release image")


def promote_image(candidate, version, target, platform, insecure=False, from_version=None):
    """Pushes target as candidate's image for platform saying version. Returns REPO@sha256:... of what it pushed."""
    src, cand = parse_ref(candidate, insecure)
    if not cand or not cand.startswith("sha256:"):
        fail(f"{candidate}: name the candidate by digest (REPO@sha256:...)")
    dst, tag = parse_ref(target, insecure)
    if dst.host != src.host:
        fail("the target must be on the candidate's registry (its layers are mounted, not sent)")
    across = dst.repo != src.repo
    if across and src.repo != dst.repo + CANDIDATE_SUFFIX:
        fail(f"the candidate must be in the target's repository or in {dst.repo}{CANDIDATE_SUFFIX}")
    if across:
        dst.reads.append(src.repo)
    if tag and tag.startswith("sha256:"):
        fail(f"{target}: the target is REPO:TAG, or REPO alone to push by digest")
    if not RELEASE_VERSION.match(version):
        fail(f"{version!r} is not a version (X.Y.Z)")
    started = time.time()
    mt, manifest, image_digest = src.image(cand, platform)
    config = json.loads(src.blob(manifest["config"]["digest"]))
    if f"{config.get('os')}/{config.get('architecture')}" != platform:
        fail(f"{candidate} is {config.get('os')}/{config.get('architecture')}, not {platform}")
    old = (config.get("config", {}).get("Labels") or {}).get(VERSION_LABEL, "")
    if not old:
        fail(f"{candidate} has no {VERSION_LABEL} label: not a release candidate")
    if from_version and old != from_version:
        fail(f"{candidate} is version {old}, not {from_version}")

    # The new layer: the stamp layer's entries again (folders as they are), its version files saying VERSION.
    _, entries = stamp_layer(src, manifest)
    raw = io.BytesIO()
    with tarfile.open(fileobj=raw, mode="w", format=tarfile.PAX_FORMAT) as t:
        for m, data in entries:
            if m.isfile():
                if m.name not in STAMP_FILES:
                    fail(f"the stamp layer also writes {m.name}: teach promote-release.py about it")
                if data != (old + "\n").encode():
                    fail(f"{m.name} says {data!r}, not the candidate's version {old!r}")
                data = (version + "\n").encode()
                m = m.replace(deep=False)  # its time as the candidate's stamp had it: the same bytes every time
                m.size = len(data)
            t.addfile(m, io.BytesIO(data) if data is not None else None)
    layer_tar = raw.getvalue()
    layer_gz = gzip.compress(layer_tar, compresslevel=9, mtime=0)

    config.setdefault("config", {}).setdefault("Labels", {})[VERSION_LABEL] = version
    config["rootfs"]["diff_ids"].append(digest(layer_tar))
    config.setdefault("history", []).append({
        **({"created": config["created"]} if config.get("created") else {}),  # the candidate's, not the clock's
        "created_by": f"promote-release.py image: version {version} for candidate {old}",
        "comment": "release.yml promote"})
    config_bytes = json.dumps(config, separators=(",", ":")).encode()

    # In another repository the candidate's layers must be the target's too before its manifest names them.
    moved = [dst.mount_blob(layer["digest"], layer["size"], src) for layer in manifest["layers"]] if across else []
    dst.put_blob(layer_gz)
    manifest = dict(manifest)
    manifest["config"] = dict(manifest["config"], digest=dst.put_blob(config_bytes), size=len(config_bytes))
    manifest["layers"] = manifest["layers"] + [
        {"mediaType": LAYER_TYPE[mt], "digest": digest(layer_gz), "size": len(layer_gz)}]
    body = json.dumps(manifest, separators=(",", ":")).encode()
    pushed = dst.put_manifest(tag or digest(body), mt, body)
    print(f"{platform}: {src.repo}@{image_digest} ({old}) -> {dst.repo}{':' + tag if tag else ''}@{pushed} "
          f"({version}, {time.time() - started:.1f} s"
          + ("; layers: " + ", ".join(f"{moved.count(how)} {how}" for how in ("mounted", "copied", "there")
                                      if how in moved) if moved else "") + ")", flush=True)
    return f"{dst.host}/{dst.repo}@{pushed}"


def cmd_image(a):
    promote_image(a.candidate, a.version, a.target, a.platform, a.insecure, a.from_version)


def make_index(target, refs, insecure=False):
    """Pushes target (REPO:TAG, or REPO to push by digest) as an index of the images refs. Returns REPO@sha256:..."""
    dst, tag = parse_ref(target, insecure)
    if tag and tag.startswith("sha256:"):
        fail(f"{target}: the target is REPO:TAG, or REPO alone to push by digest")
    entries = []
    for ref in refs:
        reg, r = parse_ref(ref, insecure)
        if (reg.host, reg.repo) != (dst.host, dst.repo):
            fail(f"{ref} is not in {dst.host}/{dst.repo}")
        mt, body, d = reg.manifest(r or "latest")
        if mt not in (OCI_MANIFEST, DOCKER_MANIFEST):
            fail(f"{ref} is a {mt}: an index of images is made from images")
        config = json.loads(reg.blob(json.loads(body)["config"]["digest"]))
        entries.append({"mediaType": mt, "digest": d, "size": len(body),
                        "platform": {"architecture": config["architecture"], "os": config["os"]}})
    body = json.dumps({"schemaVersion": 2, "mediaType": OCI_INDEX, "manifests": entries},
                      separators=(",", ":")).encode()
    pushed = dst.put_manifest(tag or digest(body), OCI_INDEX, body)
    print(f"{target}@{pushed}: " + ", ".join(f"{e['platform']['os']}/{e['platform']['architecture']}"
                                             for e in entries), flush=True)
    return f"{dst.host}/{dst.repo}@{pushed}"


def cmd_index(a):
    make_index(a.target, a.refs, a.insecure)


def tag_image(ref, targets, insecure=False):
    """Points each target (REPO:TAG) at the manifest or index ref (REPO@sha256:...) names, in its repository."""
    reg, d = parse_ref(ref, insecure)
    if not d or not d.startswith("sha256:"):
        fail(f"{ref}: name what to tag by digest (REPO@sha256:...)")
    mt, body, _ = reg.manifest(d)
    for target in targets:
        dst, tag = parse_ref(target, insecure)
        if (dst.host, dst.repo) != (reg.host, reg.repo) or not tag or tag.startswith("sha256:"):
            fail(f"{target}: a tag in {reg.host}/{reg.repo} (REPO:TAG)")
        reg.put_manifest(tag, mt, body)
        print(f"{target} -> {d}", flush=True)


def cmd_tag(a):
    tag_image(a.ref, a.targets, a.insecure)


def check_image(ref, version, platform, insecure=False):
    """Fails unless the image ref names for platform says version. Returns REPO@sha256:... of that image."""
    reg, r = parse_ref(ref, insecure)
    _, manifest, d = reg.image(r or "latest", platform)
    config = json.loads(reg.blob(manifest["config"]["digest"]))
    label = (config.get("config", {}).get("Labels") or {}).get(VERSION_LABEL)
    if label != version:
        fail(f"{ref} ({platform}) has the version label {label!r}, not {version!r}")
    _, entries = stamp_layer(reg, manifest)
    files = {m.name: data for m, data in entries if m.isfile()}
    for name, data in files.items():
        if data != (version + "\n").encode():
            fail(f"{ref} ({platform}): {name} says {data!r}, not {version!r}")
    print(f"{ref} ({platform}, {d}): {version} in its label and in {', '.join(sorted(files))}", flush=True)
    return f"{reg.host}/{reg.repo}@{d}"


def cmd_check_image(a):
    image = check_image(a.ref, a.version, a.platform, a.insecure)
    if a.digest_file:
        with open(a.digest_file, "w") as f:
            f.write(image + "\n")


# ---- The candidate's run (GitHub's API, through gh) ---------------------------------------------------------------

def gh(*args, tries=4, before=None):
    """Runs gh and returns its output. A failure is tried again (GitHub's API has the odd 5xx and dropped connection,
    and promote waits on it for many minutes), then fails. before runs before each try."""
    for attempt in range(tries):
        if before:
            before()
        r = subprocess.run(["gh", *args], capture_output=True, text=True)
        if r.returncode == 0:
            return r.stdout
        err = (r.stderr or r.stdout).strip()[:400]
        if attempt < tries - 1:
            print(f"gh {' '.join(args)}: {err} (trying again)", file=sys.stderr, flush=True)
            time.sleep(5 * (attempt + 1))
    fail(f"gh {' '.join(args)}: {err}")


def gh_api(path):
    return json.loads(gh("api", path))


def find_candidate(repo, workflow, commit, version=None):
    """(run, changed paths): the newest run of workflow for commit, or for a commit before it that differs from it
    only in INERT paths: a manual one on version's release branch (release/VERSION), else main's. Fails when there is
    none: the release is then built from the tag."""
    path = f"repos/{repo}/actions/workflows/{workflow}/runs"
    runs = []
    if version:
        runs = gh_api(f"{path}?branch=release/{version}&event=workflow_dispatch&per_page=30")["workflow_runs"]
    runs = runs + gh_api(f"{path}?branch=main&event=push&per_page=30")["workflow_runs"]
    for run in runs:
        c = gh_api(f"repos/{repo}/compare/{run['head_sha']}...{commit}")
        if c["status"] not in ("identical", "ahead"):
            continue  # a later commit, or one off the tag's history
        files = c.get("files") or []
        if len(files) >= CANDIDATE_FILES:
            fail(f"{commit[:7]} changes {len(files)}+ files since {run['head_sha'][:7]}, the newest candidate before it")
        changed = sorted({n for f in files for n in (f["filename"], f.get("previous_filename")) if n})
        other = [n for n in changed if not INERT.match(n)]
        if other:
            fail(f"the newest candidate before {commit[:7]} is {run['head_sha'][:7]} (run {run['id']}), and "
                 f"{commit[:7]} also changes {', '.join(other[:3])}{' ...' if len(other) > 3 else ''}")
        return run, changed
    fail(f"no {workflow} run on main or a release branch for {commit[:7]} or a commit before it, among the newest {len(runs)}")


def wait_artifact(repo, run, name, deadline):
    """Waits until run has the artifact name, uploaded by the job that built it once its checks passed. Returns the
    seconds it waited."""
    shown, started = False, time.time()
    while True:
        have = gh_api(f"repos/{repo}/actions/runs/{run['id']}/artifacts?name={name}")["artifacts"]
        if any(not x["expired"] for x in have):
            return time.time() - started
        if any(x["expired"] for x in have):
            fail(f"run {run['id']}'s {name} has expired")
        state = gh_api(f"repos/{repo}/actions/runs/{run['id']}")
        if state["status"] == "completed":
            if gh_api(f"repos/{repo}/actions/runs/{run['id']}/artifacts?name={name}")["total_count"]:
                return time.time() - started
            fail(f"run {run['id']} ended ({state['conclusion']}) without its {name} artifact")
        if time.time() > deadline:
            fail(f"run {run['id']} had no {name} artifact in time")
        if not shown:
            print(f"waiting for run {run['id']}'s {name} ({state['status']})", flush=True)
            shown = True
        time.sleep(5)


def download(repo, run, name, dest):
    gh("run", "download", str(run["id"]), "-R", repo, "-n", name, "-D", dest,
       before=lambda: shutil.rmtree(dest, ignore_errors=True))  # a failed try may leave part of it


def set_outputs(**values):
    """Lines for $GITHUB_OUTPUT (a step's outputs), and the log."""
    lines = "".join(f"{k.replace('_', '-')}={v}\n" for k, v in values.items())
    print(lines, end="", flush=True)
    if os.environ.get("GITHUB_OUTPUT"):
        with open(os.environ["GITHUB_OUTPUT"], "a") as f:
            f.write(lines)


CANDIDATE_ARTIFACTS = ("dist", "candidate-amd64", "candidate-arm64")


def resolve_commit(repo, commit):
    """A full commit SHA for commit: a local name (origin/main, a tag) if git knows it, else GitHub's."""
    if re.fullmatch(r"[0-9a-f]{40}", commit):
        return commit
    r = subprocess.run(["git", "rev-parse", "--verify", "--quiet", commit + "^{commit}"], capture_output=True, text=True)
    return r.stdout.strip() if r.returncode == 0 else gh_api(f"repos/{repo}/commits/{commit}")["sha"]


def cmd_candidate(a):
    commit = resolve_commit(a.repo, a.commit or os.environ.get("GITHUB_SHA") or fail("--commit: which commit"))
    run, changed = find_candidate(a.repo, a.workflow, commit, a.version)
    have = {x["name"] for x in gh_api(f"repos/{a.repo}/actions/runs/{run['id']}/artifacts?per_page=100")["artifacts"]
            if not x["expired"]}
    missing = [n for n in CANDIDATE_ARTIFACTS if n not in have]
    print(f"{commit[:7]}: candidate 0.0.0-ci.{run['head_sha'][:7]} from run {run['id']} ({run['status']}"
          f"{', ' + run['conclusion'] if run['conclusion'] else ''}; "
          + ("built" if not missing else ("building, without " if run["status"] != "completed" else "without ")
             + ", ".join(missing)) + f"), {run['html_url']}"
          + (f"; since then: {', '.join(changed)}" if changed else ""))


def cmd_promote(a):
    started = time.time()
    if not RELEASE_VERSION.match(a.version):
        fail(f"{a.version!r} is not a version (X.Y.Z)")
    commit = resolve_commit(a.repo, a.commit or os.environ.get("GITHUB_SHA") or fail("--commit: which commit"))
    run, changed = find_candidate(a.repo, a.workflow, commit, a.version)
    old = f"0.0.0-ci.{run['head_sha'][:7]}"
    print(f"candidate {old} from run {run['id']} ({run['html_url']})"
          + (f"; since then: {', '.join(changed)}" if changed else ""), flush=True)
    readme = open(a.readme, "rb").read() if a.readme else None
    deadline = time.time() + a.timeout
    with tempfile.TemporaryDirectory() as work:
        # Promote the Mac tarball and both architecture images in parallel (disjoint downloads and registry pushes).
        def do_mac():
            w = wait_artifact(a.repo, run, "dist", deadline)
            download(a.repo, run, "dist", os.path.join(work, "dist"))
            promote_mac(os.path.join(work, "dist"), a.version, a.out, readme, from_version=old)
            return w

        def do_arch(arch):
            w = wait_artifact(a.repo, run, f"candidate-{arch}", deadline)
            download(a.repo, run, f"candidate-{arch}", os.path.join(work, arch))
            with open(os.path.join(work, arch, "digest")) as f:
                candidate = f.read().strip()
            ref = promote_image(candidate, a.version, a.image, f"linux/{arch}", from_version=old)
            return w, ref

        with concurrent.futures.ThreadPoolExecutor(max_workers=3) as ex:
            f_mac = ex.submit(do_mac)
            f_amd = ex.submit(do_arch, "amd64")
            f_arm = ex.submit(do_arch, "arm64")
            w_mac = f_mac.result()
            w_amd, ref_amd = f_amd.result()
            w_arm, ref_arm = f_arm.result()
        waited = max(w_mac, w_amd, w_arm)
        images = {"amd64": ref_amd, "arm64": ref_arm}
    index = make_index(a.image, list(images.values()))
    with concurrent.futures.ThreadPoolExecutor(max_workers=2) as ex:
        list(ex.map(lambda arch: check_image(index, a.version, f"linux/{arch}"), images))
    print(f"promoted {old} as {a.version} in {time.time() - started:.0f} s, {waited:.0f} s of it waiting for the "
          f"candidate's build", flush=True)
    set_outputs(candidate_run=run["id"], candidate_sha=run["head_sha"], index=index.split("@")[1],
                **{f"digest_{arch}": ref.split("@")[1] for arch, ref in images.items()})


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    sub = ap.add_subparsers(dest="cmd", required=True)
    repo = os.environ.get("GITHUB_REPOSITORY", "aglose/apksim")
    for name, fn in (("promote", cmd_promote), ("candidate", cmd_candidate)):
        p = sub.add_parser(name)
        if name == "promote":
            p.add_argument("version")
            p.add_argument("--image", required=True, help="the image repository, e.g. ghcr.io/aglose/apksim")
            p.add_argument("--out", required=True, help="where the Mac files and SHA256SUMS go")
            p.add_argument("--readme", help="the README.md to ship in place of the candidate's")
            p.add_argument("--timeout", type=int, default=2400, help="seconds to wait for the candidate (2400)")
        else:
            p.add_argument("--version", help="look on this version's release branch (release/VERSION) first")
        p.add_argument("--commit", help="the commit to release (default $GITHUB_SHA)")
        p.add_argument("--repo", default=repo, help=f"OWNER/NAME on GitHub ({repo})")
        p.add_argument("--workflow", default="release.yml", help="the workflow that builds candidates")
        p.set_defaults(fn=fn)
    p = sub.add_parser("mac")
    p.add_argument("from_dir")
    p.add_argument("version")
    p.add_argument("out_dir")
    p.add_argument("--readme", help="the README.md to ship in place of the candidate's")
    p.set_defaults(fn=cmd_mac)
    for name, fn in (("image", cmd_image), ("index", cmd_index), ("tag", cmd_tag), ("check-image", cmd_check_image)):
        p = sub.add_parser(name)
        if name == "image":
            p.add_argument("candidate")
            p.add_argument("version")
            p.add_argument("target")
            p.add_argument("--from-version", help="the candidate's own version, checked")
        elif name == "index":
            p.add_argument("target")
            p.add_argument("refs", nargs="+")
        elif name == "tag":
            p.add_argument("ref")
            p.add_argument("targets", nargs="+")
        else:
            p.add_argument("ref")
            p.add_argument("version")
            p.add_argument("--digest-file", help="gets REPO@sha256:... of the image")
        if name not in ("index", "tag"):
            p.add_argument("--platform", required=True, help="linux/amd64 or linux/arm64")
        p.add_argument("--insecure", action="store_true", help="plain HTTP (a local test registry)")
        p.set_defaults(fn=fn)
    a = ap.parse_args()
    a.fn(a)


if __name__ == "__main__":
    main()
