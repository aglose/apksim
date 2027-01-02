"""What gen-device-probe.py and device-probe-check.py share (docs/conformance.md "Device-difference probe"): the
contexts, the lines the probe prints and the two tables' format."""
import pathlib, re

ROOT = pathlib.Path(__file__).resolve().parent.parent
TESTAPP = ROOT / "testapks/composeapp"
TABLE = TESTAPP / "device-probe-api37.tsv"
KNOWN = TESTAPP / "device-probe-known.tsv"
TEST_CLASS = "dev.apksim.composeapp.DeviceProbeTest"
PROBE_APP = "dev.apksim.probe"

# test: a test run's target context (DeviceProbeTest); app, activity: a running app's application context and Activity (:probe).
CONTEXTS = ["test", "app", "activity"]


def parse(text):
    """{(KEY, CONTEXT): VALUE} from `probe.CONTEXT.KEY=VALUE` lines: stdout, a file, or `am instrument -r` status lines."""
    rows = {}
    for line in text.splitlines():
        m = re.match(r"(?:INSTRUMENTATION_STATUS: )?probe\.(%s)\.(.+?)=(.*)$" % "|".join(CONTEXTS), line.rstrip("\r"))
        if m:
            rows[m.group(2), m.group(1)] = m.group(3)
    return rows


def contexts(field, where="?"):
    """The CONTEXTS column: `all`, or names separated by commas."""
    if field == "all":
        return list(CONTEXTS)
    names = field.split(",")
    if not names or set(names) - set(CONTEXTS):
        raise SystemExit("%s: contexts are %s or all, not %r" % (where, ", ".join(CONTEXTS), field))
    return names


def context_field(names):
    return "all" if len(set(names)) == len(CONTEXTS) else ",".join(c for c in CONTEXTS if c in names)


def rows(path, columns):
    """(line number, fields) of a table's lines that are not comments."""
    for n, line in enumerate(pathlib.Path(path).read_text().splitlines(), 1):
        if not line.strip() or line.startswith("#"):
            continue
        f = line.split("\t")
        if len(f) != columns:
            raise SystemExit("%s:%d: expected %d tab-separated fields, not %d" % (path, n, columns, len(f)))
        yield n, f


def read_table(path):
    """{(KEY, CONTEXT): VALUE} of the device table."""
    out = {}
    for n, (key, ctx, value) in rows(path, 3):
        for c in contexts(ctx, "%s:%d" % (path, n)):
            if (key, c) in out:
                raise SystemExit("%s:%d: %s is listed twice for %s" % (path, n, key, c))
            out[key, c] = value
    return out


def merged(values):
    """[(KEY, [CONTEXT...], VALUE)], the contexts that agree on one line, sorted."""
    by = {}
    for (key, c), v in values.items():
        by.setdefault((key, v), []).append(c)
    order = lambda cs: [CONTEXTS.index(c) for c in cs]
    return sorted(((k, sorted(cs, key=CONTEXTS.index), v) for (k, v), cs in by.items()), key=lambda r: (r[0], order(r[1])))
