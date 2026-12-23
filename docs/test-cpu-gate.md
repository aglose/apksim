# CPU of a test run

A test run can get more expensive without getting visibly slower: its processes run side by side, and its tests mostly
wait. Issue 602 is the example: 0.58 spent 16 CPU-seconds more than 0.54 in every process that started on an empty class
cache, and nobody noticed until it was released. [startup-gate.md](startup-gate.md) times launches; the `test-cpu-gate`
job in `.github/workflows/ci.yml` (`scripts/test-cpu-gate.py`) does the same for what a test run costs in CPU.

**It is advisory for now**: it writes its table to the job's summary and a warning annotation on the job, and passes ("Making
it required" below).

## What it measures

A fixed slice of the test app's suite (`scripts/test-cpu-gate.json`), in three shapes, run with this build and with a
release, the anchor:

| shape | tests | class cache | what it is there for |
|---|---|---|---|
| one process | 7 classes of library conformance tests (Compose, Espresso, RecyclerView, Room, fragments, lifecycle) | filled | what the tests themselves cost |
| isolated | 4 classes, a process each (`--isolate --group-size 20 -j 2 --prewarm off`) | filled | what starting a process costs, the listing's included |
| first run | 1 class in one process | empty | translating the app (issue 602) |

- The figure is user + system seconds of `instrument.py` and every process it waited for. In a container it is read inside
  it: from outside, it would be the docker client's. Work a run leaves behind in processes nobody waits for is not in it.
- Both builds run the same two APKs (this commit's), each with its own `instrument.py`. The anchor gets no option it does not
  have, and the two must report the same tests with the same results, or the shape is not judged ("not the same tests").
- For the first run everything in the state folder's `cache/` but `framework` is set aside, which is how the Linux image
  ships; the other shapes get their own cache back after it.
- `--prewarm off`, so that the number of processes is that of the groups and the listing, and no pool's timing is in the figure.

The job has the Linux image that `build` made and pulls the anchor's from GHCR, each in one container. On a
pull request it runs once `linux-smoke` has passed, so that it takes no runner from one that waits for its checks, and only
when the change reaches what most of a test run's CPU goes to: the DEX translator, class loading and its caches, the framework
jar, the test runner, the image's recipe or the gate itself (`cpu` in `scripts/ci-changes.sh`; about a third of code changes).
Every code change that lands on `main` runs it.
With one batch of each shape it took 4.2 minutes on the Mac below at a load average of
31-40 (the same build in both arms, which passed: -12.7%, +3.7%, +1.5%); a second batch of every shape doubles that. On GitHub's `ubuntu-latest` its first run (this
PR's, the same tests with v0.98.0 against a build of 0.98.0 and these changes) took 3.6 minutes in all, one batch
of each shape within budget: +2.7%, +0.7%, +0.5%. One run says little of its spread there, so the job gives it `--minutes 20` of its 30 (loading this build's image and pulling the anchor's come before, out of
the other 10): after that no run starts, and a shape that
still needed one is reported as out of time rather than judged. A run of a slice that takes longer than `--timeout`
(180 s) is a hang: its whole process tree is killed (by parent, not process group, since `instrument.py` gives each test
process a group of its own; in a container, everything in it but its init), and a first run killed that way has its state folder's cache put back before the next run.
A run whose tests end differently from that build's first run of the shape is an error, not a figure.

## How it decides

The two builds take turns, in pairs whose order is shuffled, and each pair gives one ratio. A batch is 6 pairs of each shape
(`pairs`). It is over budget when the median ratio is over 1.08 (`max_more`). Within budget is the end of it; over it, the
shape gets another batch, and a third when the two disagree. Each is judged on its own, and two over budget fail.

CPU-seconds are not as steady as one would hope: the same work takes longer on a core that other
work shares, or on a Mac's efficiency cores. Measured with the same build in both arms, 16 pairs a shape, on an M4
Pro (12 cores) beside other sessions' builds and tests (load average 18-83, 2026-12-20):

| shape | median | one run's spread (standard deviation) | a pair's ratio: median, standard deviation, range |
|---|---|---|---|
| one process | 5.5 CPU-s | 17% | 0.98, 8%, 0.81-1.18 |
| isolated | 8.2 CPU-s | 16% | 0.98, 11%, 0.73-1.20 |
| first run | 3.3 CPU-s | 17% | 0.99, 9%, 0.90-1.36 |

The share of runs that fail, by the script's own rules on pairs drawn from those 16 (8,000 runs a cell, either build's figures
taken for the head's, then raised by the change):

| change | one process | isolated | first run |
|---|---:|---:|---:|
| none | 0.00% | 0.20% | 0.00% |
| +5% | 1.9% | 6.1% | 1.2% |
| +10% | 73% | 66% | 81% |
| +15% | 98% | 95% | 99.5% |
| +20% | 99.7% | 99.1% | 99.9% |

So the same build fails 1 job in 500, and +15% is caught at least 19 times in 20. A budget of 7% fails the same build 1 time in
220, with +15% caught 97% of the time at least; 10% lets one in twelve +15% isolated runs through. Also tried on the same figures, and
worse: the ratio of the two builds' medians, or of their least runs (more false failures and fewer catches), and asking
five of the six pairs to agree (+15% isolated caught 77% of the time). These are a busy Mac's figures: the
runner's own spread is not known yet.

A regression made on purpose (`--head-burn SEC`: each process spins for that long before it starts), the whole gate on the
same checkout in both arms, `--figure cpu`, load average 20-60:

| shape | spun | expected | first batch | second batch | |
|---|---|---|---|---|---|
| one process | 0.75 s | +17% | +25.5% | +31.0% | failed |
| isolated | 0.25 s in each of 5 processes | +18% | +20.8% | +11.6% | failed |
| first run | 0.43 s | +16% | +17.4% | +15.5% | failed |

At a load average of 80-135, ten processes wanting every core, 7 pairs of each gave +7.0%, +10.1% and +14.5%: the first would
have passed. There everything else got slower and the spinning did not.

### Instructions, on a Mac

A Mac's kernel also counts the instructions a process retires, and other work hardly moves those. The same 16 pairs:

| shape | median | one run's spread | a pair's ratio: standard deviation, range |
|---|---|---|---|
| one process | 35.5 G | 1.2% | 1.1%, 0.98-1.02 |
| isolated | 53.3 G | 1.2% | 1.5%, 0.96-1.01 |
| first run | 30.3 G | 2.6% | 3.5%, 0.91-1.05 |

So on a Mac that counts them the script judges those instead (`--figure cpu` for the seconds), and three pairs see what six
pairs of CPU-seconds cannot: drawn as above, +10% is caught 90% of the time or more. CI cannot use them: GitHub's `macos-15` is a
virtual machine whose kernel answers 0 (seen in another public project's log of `/usr/bin/time -l` there), and hosted
Linux runners are known for not exposing the counters; that, and reading them through `perf_event_open`, was not tried.
Instructions are not seconds: code that waits on memory costs time and few instructions, and a tight loop the reverse. They
tell that something changed; say what it costs in CPU-seconds.

The first thing it showed: the code this gate was added to, packaged as a release, retired 12% more instructions than 0.98.0 in
one process, 10% more isolated and 5% more on a first run (4 pairs of each). In CPU-seconds the same pairs said +7%, -1% and +3%, within
their spread. Not looked into: one process's 4 G more is for 69 tests and a process of the isolated shape has 1 G more, so it
grows with the tests, not the start.

## Its budget, and the anchor

`max_more` in `scripts/test-cpu-gate.json` is one budget for all shapes. As with the startup gate, the anchor is a fixed
release and not the merge base, so that small increases add up until they fail:

- **Cheaper by more than the budget** (the report says so when every pair agrees): once a release has it, make that the `anchor`.
- **The cost is wanted**: raise `max_more` in the same pull request and say why; the next release can become the anchor, and
  the budget goes back.
- **Not the same tests, or runs that fail**: a test of the slice changed into one the anchor cannot pass. Move the anchor
  to a release that can, or leave that class out of the slice.

## Making it required

After about 30 jobs on pull requests and `main`, look at the summaries (or the `test-cpu-gate` artifacts, whose JSON has
every run): nearly all of them compare builds that cost the same, so the share of first batches over budget, and the spread
of the pairs' ratios, are the runner's. If at most one batch in ten was over and no job failed that should not have, delete
the line `--advisory` from the job in `ci.yml`; the job then fails over budget. To block merging, name
`test-cpu-gate` in the ruleset's required checks: a skipped job counts as passed there. If the spread is larger than the
table's, raise `pairs` first, then `max_more`.

## Running it here

```bash
gh release download v0.98.0 -D /tmp/anchor -p 'apksim-0.98.0-macos-arm64.tar.gz' && tar -xzf /tmp/anchor/*.tar.gz -C /tmp/anchor
D=/tmp/anchor/apksim-0.98.0-macos-arm64; A=testapks/composeapp/app/build/outputs/apk
APKSIM_STANDBY=0 APKSIM_HOME=/tmp/anchor/state $D/apksim --train --headless $A/debug/app-debug.apk
python3 scripts/test-cpu-gate.py --base $D --base-home /tmp/anchor/state --head . --pairs 3 \
  $A/debug/app-debug.apk $A/androidTest/debug/app-debug-androidTest.apk
```

`--head .` is this checkout, after `scripts/build.sh` and `scripts/train.sh --headless`; the gate copies its startup cache into a
state folder of its own and leaves `work/` alone. `image:NAME` in place of a folder is a Linux image. Two checkouts compare
as well: `--base ../other-worktree`. `--shape "first run"` takes one shape, `--json FILE` keeps every run. To find a cause, bisect with it (two pairs
and instructions do), and look at one process with the JVM's own tools. `--self-test` checks the rules on made-up figures and the
script on stand-in builds, as folders and as images with a stand-in `docker` (a quick check in CI).

Not covered: memory and wall time; suites of other apps, whose class cache is larger (issue 602's app has 28,000 classes); the
pool and `--workers`; arm64 images. The job itself had not run in CI when this was written.
