#!/usr/bin/env python3
"""Checks crawl.py's data comparison without an app (docs/crawl.md): a SQLite database is its tables' content, not its
files (a changed -wal or a Room bookkeeping row is no change; a row in a user table is, and names the table), a file that
is not a database is None, and --data-ignore patterns match a file, a file#table or a file#key."""
import os, shutil, sqlite3, sys, tempfile, threading, types
from contextlib import closing
from unittest.mock import patch

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import crawl

with tempfile.TemporaryDirectory(prefix="crawl-data-check-") as d:
    p = os.path.join(d, "a.db")
    c = sqlite3.connect(p)
    try:
        c.execute("pragma journal_mode=wal")
        for t in ("events", "t", "room_master_table", "room_table_modification_log"):
            c.execute(f"create table {t}(x)")
        c.commit()
        a = crawl.sqlite_tables(p)
        assert set(a) == {"events", "t"}, a
        c.execute("insert into room_master_table values(1)")
        c.execute("insert into room_table_modification_log values(1)")
        c.commit()
        assert crawl.sqlite_tables(p) == a, "framework bookkeeping counted as a change"
        c.execute("insert into events values(1)")
        c.commit()
        b = crawl.sqlite_tables(p)
        assert b["t"] == a["t"] and b["events"] != a["events"], b
        # Non-UTF-8 bytes in a TEXT column must not fail the database read.
        c.execute("insert into t values(cast(x'fffe' as text))")
        c.commit()
        b2 = crawl.sqlite_tables(p)
        assert b2 is not None and b2["t"] != b["t"] and b2["events"] == b["events"], b2
        open(os.path.join(d, "n"), "w").write("x")
        assert crawl.sqlite_tables(os.path.join(d, "n")) is None
        ig = ["databases/a.db#events", "shared_prefs/*.xml#last*", "databases/b*.db"]
        assert crawl.data_ignored(ig, "databases/a.db", "events")
        assert not crawl.data_ignored(ig, "databases/a.db", "t") and not crawl.data_ignored(ig, "databases/a.db")
        assert crawl.data_ignored(ig, "shared_prefs/x.xml", "last_seen")
        assert crawl.data_ignored(ig, "databases/b1.db") and crawl.data_ignored(ig, "databases/b1.db", "t")
        # Reordered rows are no change; an unreadable database keeps its -wal in the comparison.
        c.execute("vacuum")
        c2 = crawl.sqlite_tables(p)
        assert c2 == b2, (c2, b2)
    finally:
        c.close()
    enc = os.path.join(d, "databases")
    os.makedirs(enc)
    for n, body in (("e.db", b"x" * 100), ("e.db-wal", b"w"), ("e.db-journal", b"j"), ("ok.db-wal", b"w")):
        open(os.path.join(enc, n), "wb").write(body)
    shutil.copy(p, os.path.join(enc, "ok.db"))
    # A readable journal-mode=persist database has a zeroed -journal that stays omitted when the DB is read.
    jp = os.path.join(enc, "j.db")
    jc = sqlite3.connect(jp)
    try:
        jc.execute("pragma journal_mode=persist")
        jc.execute("create table t(x)")
        jc.execute("insert into t values(1)")
        jc.commit()
    finally:
        jc.close()
    assert os.path.exists(jp + "-journal")
    inst = types.SimpleNamespace(ctx={}, slot_dirs=lambda: [d])
    state = crawl.Instance.data_state.__get__(inst)
    inst.say = lambda *a: ""
    st = state()
    assert "databases/e.db-wal" in st and "databases/e.db-journal" in st, sorted(st)
    assert "databases/ok.db-wal" not in st and isinstance(st["databases/ok.db"], dict), sorted(st)
    assert "databases/j.db-journal" not in st and isinstance(st["databases/j.db"], dict), sorted(st)
    # Ignoring a database file as a whole ignores its -wal and -journal too; ignoring <permission> drops it.
    inst.ctx = {"data_ignore": ["databases/ok.db", "databases/e.db", "databases/j.db", "<permission>"]}
    st2 = state()
    assert not any(k.startswith(("databases/ok.db", "databases/e.db", "databases/j.db")) for k in st2), sorted(st2)
    assert "<permission>" not in st2, sorted(st2)
    # Ignoring a single table drops only that table and still omits the readable database's -wal.
    inst.ctx = {"data_ignore": ["databases/ok.db#events"]}
    st3 = state()
    assert set(st3["databases/ok.db"]) == {"t"} and "databases/ok.db-wal" not in st3, st3
    # Incremental WAL page-level hashing matches full scan across clones, updates, inserts, deletes and schema changes.
    big_p = os.path.join(d, "big.db")
    bc = sqlite3.connect(big_p)
    try:
        bc.execute("pragma journal_mode=wal")
        bc.execute("create table big(id integer primary key, val text)")
        bc.execute("create table small(k text primary key, v text)")
        bc.executemany("insert into big values (?, ?)", [(i, "x" * 200) for i in range(1500)])
        bc.execute("insert into small values ('a', '1')")
        bc.commit()
        bc.execute("pragma wal_checkpoint(truncate)")
    finally:
        bc.close()
    clone_p = os.path.join(d, "big-clone.db")
    shutil.copy(big_p, clone_p)
    assert crawl.sqlite_tables(big_p) == crawl.sqlite_tables_read(big_p)
    cc = sqlite3.connect(clone_p)
    try:
        cc.execute("update small set v='2' where k='a'")
        cc.commit()
        assert crawl.sqlite_tables(clone_p) == crawl.sqlite_tables_read(clone_p)
        cc.executemany("insert into big values (?, ?)", [(1500 + i, "y" * 200) for i in range(400)])
        cc.execute("delete from big where id = 100")
        cc.commit()
        assert crawl.sqlite_tables(clone_p) == crawl.sqlite_tables_read(clone_p)
        cc.execute("create table extra(z int)")
        cc.execute("insert into extra values (42)")
        cc.commit()
        assert crawl.sqlite_tables(clone_p) == crawl.sqlite_tables_read(clone_p)
    finally:
        cc.close()
    # Equal names, sizes and first pages do not identify a database, even after copying a prepared slot.
    def slot(name):
        folder = os.path.join(d, name)
        os.mkdir(folder)
        return os.path.join(folder, "x.db")

    left, right, same = slot("left"), slot("right"), slot("same")
    for path, value in ((left, 10), (right, 20)):
        with closing(sqlite3.connect(path)) as db:
            db.executescript(f"pragma page_size=4096; create table t(x); insert into t values({value})")
    with open(left, "rb") as f, open(right, "rb") as g:
        assert f.read(4096) == g.read(4096) and f.read() != g.read()
    shutil.copyfile(left, same)
    a, b = crawl.sqlite_tables_read(left), crawl.sqlite_tables_read(right)
    assert a != b and crawl.sqlite_tables(left) == a
    with patch.object(crawl, "_sqlite_hash_table", side_effect=AssertionError("rescanned a true clone")):
        assert crawl.sqlite_tables(same) == a
    assert crawl.sqlite_tables(right) == b, "different slot with the same first page"
    old = os.stat(left)
    os.utime(right, ns=(old.st_atime_ns, old.st_mtime_ns))
    os.replace(right, left)
    assert crawl.sqlite_tables(left) == b, "replacement with preserved size and mtime"

    # An incremental BLOB write can touch only an overflow page. A checkpoint then changes only the
    # main file's tail. Both states must cause the same replay decision as a full read.
    path = slot("blob")
    probe = types.SimpleNamespace(ctx={"lock": threading.Lock(), "data_ignore": ["<permission>"]},
                                  slot_dirs=lambda: [os.path.dirname(path)])
    probe.data_state = crawl.Instance.data_state.__get__(probe)
    with closing(sqlite3.connect(path)) as db:
        db.executescript("""pragma page_size=4096; pragma journal_mode=wal;
                            create table t(x blob); insert into t values(zeroblob(16384));
                            pragma wal_checkpoint(truncate);""")
        probe.baseline = probe.data_state()
        if hasattr(db, "blobopen"):  # Python 3.11+
            with db.blobopen("t", "x", 1) as blob:
                blob.seek(12000)
                blob.write(b"X")
        else:
            db.execute("update t set x=?", (bytes(12000) + b"X" + bytes(4383),))
        db.commit()
        edited = crawl.sqlite_tables_read(path)
        assert edited != probe.baseline["x.db"]
        for phase in ("overflow WAL", "checkpoint"):
            if phase == "checkpoint":
                assert db.execute("pragma wal_checkpoint(truncate)").fetchone()[0] == 0
            probe._cached_data_state = None
            assert crawl.Instance.changed_files(probe) == ["x.db#t"], phase
            assert crawl.sqlite_tables(path) == edited == crawl.sqlite_tables_read(path), phase

    def scans(path):
        expected = crawl.sqlite_tables_read(path)
        assert isinstance(expected, dict)
        with patch.object(crawl, "_sqlite_hash_table", wraps=crawl._sqlite_hash_table) as hashed:
            assert crawl.sqlite_tables(path) == expected
        return [call[0][1] for call in hashed.call_args_list]

    # A finished rollback journal permits path hits only. Even an all-zero prefix can be a pending write.
    for mode in ("truncate", "persist"):
        path = slot(mode)
        with closing(sqlite3.connect(path)) as db:
            db.executescript(f"pragma journal_mode={mode}; create table t(x); insert into t values(1)")
        journal = path + "-journal"
        assert os.path.exists(journal) and (os.path.getsize(journal) == 0) == (mode == "truncate")
        with patch.object(crawl, "_SQLITE_BASE_CACHE", {}):
            assert scans(path) == ["t"] and scans(path) == [], mode
            assert not crawl._SQLITE_BASE_CACHE
            os.replace(journal, journal + ".old")
            shutil.copy2(journal + ".old", journal)
            assert scans(path) == ["t"], "replaced journal"
            for header in (bytes(12), bytes(12) + b"pending" + bytes(493)):
                with open(journal, "wb") as f:
                    f.write(header)
                assert scans(path) == scans(path) == ["t"], "ambiguous journal"
            assert not crawl._SQLITE_BASE_CACHE

    # An index entry and sqlite_sequence belong to known trees. Neither requires a scan of unrelated rows.
    for kind, columns in (("indexed", "k text primary key"),
                          ("auto", "id integer primary key autoincrement, k text unique")):
        path = slot(kind)
        with closing(sqlite3.connect(path)) as db:
            db.executescript(f"""pragma journal_mode=wal; create table untouched(x);
                                create table t({columns}); pragma wal_checkpoint(truncate);""")
            assert scans(path) == ["t", "untouched"]
            db.execute("insert into t(k) values('a')")
            db.commit()
            assert scans(path) == ["t"], kind

    # A file swapped between digest and SQL must not publish the replacement's rows under the original digest.
    victim = slot("swap")
    shutil.copyfile(same, victim)
    read = crawl.sqlite_tables_read

    def swap_before_read(path, with_roots=False):
        if with_roots:
            os.replace(left, path)
        return read(path, with_roots)

    with patch.object(crawl, "_SQLITE_BASE_CACHE", {}), patch.object(crawl, "_SQLITE_CACHE", {}):
        with patch.object(crawl, "sqlite_tables_read", swap_before_read):
            assert crawl.sqlite_tables(victim) == b
        assert not crawl._SQLITE_BASE_CACHE and not crawl._SQLITE_CACHE
        assert crawl.sqlite_tables(same) == read(same) == a

    # A stat or WAL reader failure must not turn edited rows into a reusable clean base.
    path = slot("fault")

    def fail_wal(name, *args, **kwargs):
        if name == path + "-wal":
            raise PermissionError(name)
        return original(name, *args, **kwargs)

    with closing(sqlite3.connect(path)) as db:
        db.executescript("""pragma journal_mode=wal; create table t(x); pragma wal_checkpoint(truncate);
                            insert into t values(42);""")
        for attr, original in (("_stat_key", crawl._stat_key), ("open", open)):
            with patch.object(crawl, "_SQLITE_BASE_CACHE", {}), patch.object(crawl, "_SQLITE_CACHE", {}):
                with patch.object(crawl, attr, fail_wal, create=True):
                    assert scans(path) == ["t"]
                assert not crawl._SQLITE_BASE_CACHE
                assert crawl.sqlite_tables(path) == read(path)

    # Background startup-sync tables rewritten on >=3 distinct fresh launches at shallow depth stop triggering relaunches,
    # while tables only mutated by explicit user actions (never during shallow navigation) keep triggering relaunches.
    s_ctx = {"lock": threading.Lock(), "first_values": {}, "nav_values": {}, "startup_writes": {}}
    base = {"databases/app.db": {"sync_cache": "v0", "user_items": "u0"}}
    fake_now = {"databases/app.db": {"sync_cache": "v1", "user_items": "u0"}}
    probe = types.SimpleNamespace(
        ctx=s_ctx, baseline=base, i=0, generation=1,
        data_state=lambda use_cache=False: fake_now,
    )
    learn = crawl.Instance.learn_defaults.__get__(probe)
    changed = crawl.Instance.changed_files.__get__(probe)
    for gen in (1, 2):
        probe.generation = gen
        fake_now = {"databases/app.db": {"sync_cache": f"ts-{gen}", "user_items": "u0"}}
        learn(nav_depth=1)
        assert changed() == ["databases/app.db#sync_cache"], f"gen {gen}: {changed()}"
    probe.generation = 3
    fake_now = {"databases/app.db": {"sync_cache": "ts-3", "user_items": "u0"}}
    learn(nav_depth=1)
    assert changed() == [], f"expected startup sync table ignored after 3 launches, got {changed()}"
    # User mutation on a different table still triggers a relaunch.
    fake_now = {"databases/app.db": {"sync_cache": "ts-4", "user_items": "u1"}}
    assert changed() == ["databases/app.db#user_items"], changed()
print("crawl-data-check: all passed")
