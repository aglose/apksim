#!/usr/bin/env python3
"""Baseline Profiles in ART's human-readable form, as `apksim --record-profile` writes them (docs/baseline-profile.md).

Usage: baseline-profile.py check APK PROFILE...       every rule names a class the APK's DEX files define, or a method
                                                      they define with code; no rule twice (exit 1 otherwise)
       baseline-profile.py merge OUT PROFILE...       the rules of all of them, their flags together (several journeys)
       baseline-profile.py compare A B [--apk APK] [--list N]
                                                      what of A's rules B has, by flags, and the packages of what it
                                                      misses; with --apk, A's rules this build no longer has are counted apart

The DEX reader here is its own (the standard library only), not the runtime's: `check` is a second opinion on it.
"""
import argparse
import collections
import re
import struct
import sys
import zipfile

RULE = re.compile(r"^([HSP]*)(\[*L[^;]+;)(?:->([^(]+)(\(\S*\)\S+))?$")


def uleb(b, p):
    r = s = 0
    while True:
        c = b[p]
        p += 1
        r |= (c & 0x7F) << s
        if c < 0x80:
            return r, p
        s += 7


def mutf8(raw):
    """DEX strings are MUTF-8: a surrogate pair is two three-byte sequences, NUL is C0 80."""
    s = raw.replace(b"\xc0\x80", b"\0").decode("utf-8", "surrogatepass")
    return s.encode("utf-16", "surrogatepass").decode("utf-16", "replace")


def dex_members(b):
    """(class descriptors, methods with code as LCls;->name(desc)ret) that one DEX file defines."""
    u32 = lambda p: struct.unpack_from("<I", b, p)[0]
    u16 = lambda p: struct.unpack_from("<H", b, p)[0]
    strings, types, protos, methods = u32(0x3C), u32(0x44), u32(0x4C), u32(0x5C)
    memo = {}

    def string(i):
        if i not in memo:
            _, p = uleb(b, u32(strings + 4 * i))
            memo[i] = mutf8(b[p:b.index(b"\0", p)])
        return memo[i]

    def type_(i):
        return string(u32(types + 4 * i))

    descs = {}

    def proto(i):
        if i not in descs:
            p = protos + 12 * i
            params = u32(p + 8)
            args = "".join(type_(u16(params + 4 + 2 * k)) for k in range(u32(params))) if params else ""
            descs[i] = "(" + args + ")" + type_(u32(p + 4))
        return descs[i]

    classes, code = set(), set()
    for c in range(u32(0x60)):
        d = u32(0x64) + 32 * c
        owner = type_(u32(d))
        classes.add(owner)
        p = u32(d + 24)
        if not p:
            continue
        sizes = []
        for _ in range(4):
            v, p = uleb(b, p)
            sizes.append(v)
        for _ in range(2 * (sizes[0] + sizes[1])):
            _, p = uleb(b, p)
        for n in sizes[2:]:
            idx = 0
            for _ in range(n):
                delta, p = uleb(b, p)
                _, p = uleb(b, p)
                off, p = uleb(b, p)
                idx += delta
                if off:
                    m = methods + 8 * idx
                    code.add(owner + "->" + string(u32(m + 4)) + proto(u16(m + 2)))
    return classes, code


def apk_members(path):
    classes, code = set(), set()
    with zipfile.ZipFile(path) as z:
        for n in z.namelist():
            if re.fullmatch(r"classes\d*\.dex", n):
                c, m = dex_members(z.read(n))
                classes |= c
                code |= m
    return classes, code


def read(path, problems=None):
    """{rule without flags: flags}"""
    out = {}
    with open(path, encoding="utf-8") as f:
        for n, line in enumerate(f, 1):
            line = line.rstrip("\n")
            if not line or line.startswith("#"):
                continue
            m = RULE.match(line)
            if not m:
                (problems if problems is not None else []).append(f"{path}:{n}: not a rule: {line}")
                continue
            key = line[len(m.group(1)):]
            if problems is not None:
                if key in out:
                    problems.append(f"{path}:{n}: twice: {key}")
                if m.group(3) and not m.group(1):
                    problems.append(f"{path}:{n}: a method without flags: {line}")
                if not m.group(3) and m.group(1):
                    problems.append(f"{path}:{n}: a class with flags: {line}")
            out[key] = "".join(x for x in "HSP" if x in m.group(1) + out.get(key, ""))
    return out


def check(args):
    classes, code = apk_members(args.apk)
    bad = False
    for path in args.profile:
        problems = []
        rules = read(path, problems)
        for r in rules:
            if r not in (code if "->" in r else classes):
                problems.append(f"{path}: the APK does not define {r}")
        methods = [r for r in rules if "->" in r]
        for m in methods:
            if "S" in rules[m] and m.split("->")[0] not in rules:
                problems.append(f"{path}: a method of the start without its class: {m}")
        for p in problems[:20]:
            print(p)
        if len(problems) > 20:
            print(f"... and {len(problems) - 20} more")
        print(f"{path}: {len(methods)} methods, {len(rules) - len(methods)} classes, {len(problems)} problems")
        bad |= bool(problems) or not methods
    return 1 if bad else 0


def merge(args):
    out = {}
    for path in args.profile:
        for r, f in read(path).items():
            out[r] = "".join(x for x in "HSP" if x in f + out.get(r, ""))
    with open(args.out, "w", encoding="utf-8") as f:
        for r in sorted(out):
            f.write(out[r] + r + "\n")
    print(f"{args.out}: {len(out)} rules")
    return 0


def compare(args):
    a, b = read(args.a), read(args.b)
    if args.apk:
        classes, code = apk_members(args.apk)
        gone = [r for r in a if r not in (code if "->" in r else classes)]
        print(f"{len(gone)} of {args.a}'s {len(a)} rules name nothing this APK defines; left out below")
        for r in gone:
            del a[r]
    groups = collections.OrderedDict([("classes", [r for r in a if "->" not in r]), ("methods", [r for r in a if "->" in r])])
    for flags in sorted({a[r] for r in groups["methods"]}):
        groups["  " + (flags or "-") + " there"] = [r for r in groups["methods"] if a[r] == flags]
    for name, rules in groups.items():
        have = sum(r in b for r in rules)
        print(f"{name:14} {have:7} of {len(rules):7} ({100 * have / max(1, len(rules)):.1f}%)")
    extra = [r for r in b if r not in a and "->" in r]
    print(f"only in {args.b}: {len(extra)} methods, {sum(r not in a and '->' not in r for r in b)} classes")
    both = [r for r in a if r in b and "->" in r]
    for flag in "HSP":
        x, y = sum(flag in a[r] for r in both), sum(flag in b[r] for r in both)
        z = sum(flag in a[r] and flag in b[r] for r in both)
        print(f"{flag} on the {len(both)} shared methods: {x} there, {y} here, {z} in both")
    missing = [r for r in a if r not in b and "->" in r]
    packages = collections.Counter("/".join(r[1:].split(";")[0].split("/")[:3]) for r in missing)
    print("missing methods by package: " + ", ".join(f"{p} {n}" for p, n in packages.most_common(15)))
    loaded = sum(r.split("->")[0] in b for r in missing)
    print(f"of the {len(missing)} missing methods, {loaded} are in classes {args.b} has")
    for r in missing[:args.list]:
        print("  " + a[r] + r)
    return 0


def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    s = p.add_subparsers(dest="command", required=True)
    c = s.add_parser("check")
    c.add_argument("apk")
    c.add_argument("profile", nargs="+")
    m = s.add_parser("merge")
    m.add_argument("out")
    m.add_argument("profile", nargs="+")
    o = s.add_parser("compare")
    o.add_argument("a")
    o.add_argument("b")
    o.add_argument("--apk")
    o.add_argument("--list", type=int, default=0)
    args = p.parse_args()
    return {"check": check, "merge": merge, "compare": compare}[args.command](args)


if __name__ == "__main__":
    sys.exit(main())
