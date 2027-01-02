#!/usr/bin/env python3
"""Prints a launch's sampled stacks (`--jvm -Dapksim.profile=true --jvm -Dapksim.profile.out=FILE`, Sampler.java) as a tree.

  scripts/prof-tree.py FILE [--min PCT] [--from FRAME] [--skip REGEX] [--self N]

Each line is a frame with the samples at or under it and its share of all samples; a chain of frames with one child is
folded into one line (first ... last). --min hides frames under PCT percent of the samples (default 2). --from starts
the tree at the first frame containing FRAME. --skip leaves frames matching REGEX out of the stacks (default: JUnit,
Robolectric's runner and reflection plumbing, and Robolectric's `$$robo$$` twins of framework methods). --self N also
lists the N frames with the most samples at the top of the stack."""
import collections, re, sys
argv = sys.argv[1:]


def option(name, default):
    if name not in argv:
        return default
    i = argv.index(name)
    value = argv[i + 1]
    del argv[i:i + 2]
    return value


min_pct = float(option("--min", "2"))
start = option("--from", None)
skip = re.compile(option("--skip", r"^(org\.junit|org\.robolectric\.(internal|RobolectricTestRunner|util\.PerfStats|android\.controller)|java\.lang\.(invoke|reflect|Thread)|jdk\.internal\.reflect|java\.util\.concurrent\.(FutureTask|ThreadPool))|\$\$robo\$\$"))
top_self = int(option("--self", "0"))
root = {}
counts = collections.Counter()
selfs = collections.Counter()
total = 0
for line in open(argv[0]):
    stack, _, n = line.rstrip("\n").rpartition(" ")
    if not stack:
        continue
    n = int(n)
    frames = [f for f in stack.split(";") if not skip.search(f)]
    if start:
        at = next((i for i, f in enumerate(frames) if start in f), None)
        if at is None:
            continue
        frames = frames[at:]
    if not frames:
        continue
    total += n
    selfs[frames[-1]] += n
    node = root
    for f in frames:
        entry = node.setdefault(f, [0, {}])
        entry[0] += n
        node = entry[1]


def show(node, depth):
    for name, (n, kids) in sorted(node.items(), key=lambda kv: -kv[1][0]):
        if n * 100 < min_pct * total:
            continue
        last, folded = name, 0
        while len(kids) == 1 and next(iter(kids.values()))[0] == n:
            last, (_, kids) = next(iter(kids.items()))
            folded += 1
        label = name if not folded else f"{name} ... {last}" if folded > 1 else f"{name} > {last}"
        print(f"{n:6d} {n * 100 / total:5.1f}%  {'  ' * depth}{label}")
        show(kids, depth + 1)


print(f"{total} samples")
show(root, 0)
if top_self:
    print("\ntop of stack:")
    for name, n in selfs.most_common(top_self):
        print(f"{n:6d} {n * 100 / total:5.1f}%  {name}")
