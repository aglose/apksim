#!/usr/bin/env python3
"""Checks that the scripts the launcher runs are in what users get (issue 1130: `apksim maestro` had no maestro.py in the
Linux image). CI quick check, by reading only: no image, no JVM.

  - every $ROOT/scripts/NAME in `apksim` ships in the Mac release (package-release.sh), and in the image too unless that
    place is guarded: by `has_script` earlier in its case arm, or by `[[ -x $ROOT/scripts/NAME ]]` earlier on its line or
    in the `if` it is in. A guard in one place says nothing for another;
  - docker/scripts.list, the image's list, names files that exist, docker-build.sh stages it and docker/Dockerfile copies it;
  - every sibling a script in the image imports, or names as a quoted "NAME.py", is there (package-release.sh does this
    for the release).
"""
import os, re, sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SCRIPT = r'\$(?:ROOT|\{ROOT\})"?/scripts/([\w.-]*\w)'


def code(text):
    """The lines that are not comments, with the ones a backslash wraps joined."""
    return re.sub(r"\\\n\s*", " ", "\n".join(l for l in text.splitlines() if not l.lstrip().startswith("#")))


def runs(launcher):
    """The scripts the launcher runs, as {name: whether every place is guarded}."""
    out, arm, ifs = {}, set(), []  # arm: has_script's, to the next `;;`; ifs: (indent, name) of `if [[ -x ... ]]`, to its fi
    for line in launcher.splitlines():
        indent = len(line) - len(line.lstrip())
        tested = set()
        for m in re.finditer(r'(?P<test>(?:! (?:\[\[ )?)?-[xef] "?)?%s|has_script \S+ ([\w.-]+)|(?P<end>;;|\b(?:fi|else|elif)\b)'
                             % SCRIPT, line):
            if m["end"] == ";;":
                arm.clear()
            elif m["end"]:
                tested.clear()
                ifs = [i for i in ifs if i[0] != indent]
            elif m[3]:
                arm.add(m[3])
            elif m["test"] and m["test"][0] == "!":  # a test for its absence guards nothing
                pass
            elif m["test"]:
                tested.add(m[2])
                if re.match(r"\s*if\b", line):
                    ifs.append((indent, m[2]))
            else:
                out[m[2]] = out.get(m[2], True) and m[2] in arm | tested | {n for _, n in ifs}
    return out


def problems(read, exists):
    build, release = code(read("scripts/docker-build.sh")), code(read("scripts/package-release.sh"))
    run = runs(code(read("apksim")))
    in_release = {n for line in re.findall(r"^cp .*", release, re.M) for n in re.findall(SCRIPT, line)}
    listed = {l.strip() for l in read("docker/scripts.list").splitlines() if l.strip() and not l.startswith("#")}
    image = listed | set(re.findall(r'> "\$CTX/scripts/([\w.-]+)"', build))  # and what docker-build.sh writes there
    if len(run) < 8 or len(image) < 15 or len(in_release) < 20:
        return ["the lists were not read (launcher %d, image %d, release %d): this check needs updating"
                % (len(run), len(image), len(in_release))]
    out = ["the launcher runs scripts/%s, which the release does not ship: package-release.sh" % n for n in sorted(set(run) - in_release)]
    out += ["the launcher runs scripts/%s, which the Linux image does not ship: docker/scripts.list, or "
            "has_script in front of it" % n for n in sorted(set(run) - image) if not run[n]]
    out += ["docker/scripts.list names %s, which scripts/ does not have" % n for n in sorted(listed) if not exists("scripts/" + n)]
    if "/docker/scripts.list" not in build:
        out.append("docker-build.sh does not stage docker/scripts.list")
    if not re.search(r"^COPY scripts/ /opt/apksim/scripts/$", code(read("docker/Dockerfile")), re.M):
        out.append("docker/Dockerfile does not copy scripts/")
    for f in sorted(n for n in image if n.endswith(".py") and exists("scripts/" + n)):
        text = read("scripts/" + f)
        names = set(re.findall(r'["\']([A-Za-z0-9_-]+\.(?:py|sh|tsv|html|woff2))["\']', text))
        for mods in re.findall(r"^\s*(?:import|from)\s+([\w., ]+)", text, re.M):
            names |= {m.split()[0] + ".py" for m in mods.split(" import ")[0].split(",") if m.strip()}
        out += ["scripts/%s loads %s, which the Linux image does not ship" % (f, n)
                for n in sorted(names - image) if exists("scripts/" + n)]
    return out


# The check must be able to fail, and must not fail on a form it can read: (file, edit, what a problem names or None).
SELF_TEST = [
    ("docker/scripts.list", lambda t: t.replace("\nmaestro.py\n", "\n"), "maestro.py"),  # the image of 0.102.0
    ("docker/scripts.list", lambda t: t.replace("\nmcp.py\n", "\n# mcp.py\n"), "mcp.py"),
    ("docker/scripts.list", lambda t: t + "gone.py\n", "gone.py"),
    ("docker/Dockerfile", lambda t: t.replace("COPY scripts/ ", "COPY other/ "), "does not copy scripts/"),
    ("scripts/docker-build.sh", lambda t: t.replace("docker/scripts.list", "docker/other.list"), "does not stage"),
    ("apksim", lambda t: t + '\nexec "$ROOT/scripts/avd.sh"\n', "avd.sh"),  # guarded in one place, not in this one
    ("apksim", lambda t: t + '\nx) has_script x avd.sh; exec "$ROOT/scripts/avd.sh" ;; y) "$ROOT/scripts/avd.sh" ;;\n', "avd.sh"),
    ("apksim", lambda t: t + '\nif [[ -x "$ROOT/scripts/use.sh" ]]; then\n  "$ROOT/scripts/use.sh"\nfi\n', None),
    ("apksim", lambda t: t + '\nif [[ -x "$ROOT/scripts/use.sh" ]]; then\n  :\nfi\n"$ROOT/scripts/use.sh"\n', "use.sh"),
    ("apksim", lambda t: t + '\nif [[ -x "$ROOT/scripts/use.sh" ]]; then "$ROOT/scripts/use.sh"; fi\n', None),
    ("apksim", lambda t: t + '\nif [[ -x "$ROOT/scripts/use.sh" ]]; then :; fi\n"$ROOT/scripts/use.sh"\n', "use.sh"),
    ("apksim", lambda t: t + '\nif [[ ! -x "$ROOT/scripts/use.sh" ]]; then\n  "$ROOT/scripts/use.sh"\nfi\n', "use.sh"),
    ("apksim", lambda t: t + "\nexec $ROOT/scripts/unquoted.sh\n", "unquoted.sh"),
    ("apksim", lambda t: t + '\nexec "${ROOT}/scripts/braces.sh"\n', "braces.sh"),
]


def main():
    def read(p):
        with open(os.path.join(ROOT, p), encoding="utf-8") as f:
            return f.read()

    def exists(p):
        return os.path.exists(os.path.join(ROOT, p))

    found = problems(read, exists)
    for i, (path, edit, name) in enumerate([] if found else SELF_TEST):
        got = problems(lambda p: edit(read(p)) if p == path else read(p), exists)
        if edit(read(path)) == read(path) or (not any(name in g for g in got) if name else got):
            found.append("self-test %d (%s): expected %s, got %s" % (i, path, name or "no problem", got or "none"))
    for p in found:
        print("FAIL " + p)
    if not found:
        print("shipped scripts ok")
    return 1 if found else 0


if __name__ == "__main__":
    sys.exit(main())
