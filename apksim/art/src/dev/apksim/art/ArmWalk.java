package dev.apksim.art;

import java.util.*;
import java.util.concurrent.ConcurrentHashMap;

import static java.nio.charset.StandardCharsets.UTF_8;

/** Bionic directory walks. Paths passed back to a library keep its spelling, including relative roots.
 * Only GuestFiles resolves names. Guest callbacks can start another walk. */
final class ArmWalk {
  private final ArmRuntime rt;
  private final ArmMemory m;
  private final GuestFiles fs;
  private final Map<Long, Walk> walks = new ConcurrentHashMap<>();
  volatile String cwd = "/";

  ArmWalk(ArmRuntime rt) {
    this.rt = rt;
    m = rt.mem;
    fs = rt.vm.storage;
  }

  private static String join(String base, String name) {
    return base.isEmpty() || base.endsWith("/") ? base + name : base + "/" + name;
  }

  String resolve(String path) {
    return path.isEmpty() || path.startsWith("/") ? path : join(cwd, path);
  }

  private long inode(GuestFiles.Resolved r) {
    return r.node().id != 0 ? r.node().id : Integer.toUnsignedLong(r.path().hashCode());
  }

  // The same LP64 struct stat for fstatat, FTSENT and the ftw callback.
  void stat(long out, GuestFiles.Resolved r) {
    GuestFiles.Node n = r.node();
    int mode = n.symlink() ? 0120777 : (n.folder() ? 0040000 : n.fifo ? 0010000 : 0100000) | n.mode;
    stat(out, inode(r), mode, n.folder() ? 2 : n.links, n.size, n.modified, n.allocated());
  }

  void stat(long out, long ino, int mode, int links, long bytes, long mtime, long allocated) {
    m.fill(out, 128, 0);
    m.write(out + 8, 8, ino);
    m.write(out + 16, 4, mode);
    m.write(out + 20, 4, links);
    m.write(out + 24, 4, 10000);
    m.write(out + 28, 4, 10000);
    m.write(out + 48, 8, bytes);
    m.write(out + 56, 4, 4096);
    m.write(out + 64, 8, (allocated + 511) / 512);
    m.write(out + 88, 8, mtime / 1000);
    m.write(out + 96, 8, mtime % 1000 * 1_000_000);
  }

  // Android's LP64 FTS and FTSENT offsets and enum values are also in native/bionic_fts.c.
  // FTS_XDEV and FTW_MOUNT need no filtering. GuestFiles has a single device.
  private static final int COMFOLLOW = 1, LOGICAL = 2, NOCHDIR = 4, NOSTAT = 8, PHYSICAL = 16, SEEDOT = 32,
      NAMEONLY = 0x1000;
  private static final int D = 1, DC = 2, OTHER = 3, DNR = 4, DOT = 5, DP = 6, FILE = 8, INIT = 9,
      NS = 10, NSOK = 11, SL = 12, SLNONE = 13;
  private static final int AGAIN = 1, FOLLOW = 2, NOINSTR = 3, SKIP = 4;

  private static final class Entry {
    final long address, stat;
    final String path, key;
    final Entry parent;
    final int level;
    Entry next;
    int info, error;
    String resolved;

    Entry(long address, long stat, String path, String key, Entry parent) {
      this.address = address;
      this.stat = stat;
      this.path = path;
      this.key = key;
      this.parent = parent;
      level = parent == null ? -1 : parent.level + 1;
    }
  }

  private static long address(Entry e) { return e == null ? 0 : e.address; }

  private final class Walk implements AutoCloseable {
    final String start = cwd;
    final int options;
    final long compare;
    final long handle = m.allocate(80);
    final Map<Long, Entry> live = new HashMap<>();
    Entry current, children;
    boolean namesOnly;
    long path;
    int capacity;

    Walk(int flags, long compare) {
      options = flags;
      this.compare = compare;
      m.write(handle + 64, 8, compare);
      m.write(handle + 72, 4, options);
    }

    // All live entries point to the same buffer, including ancestors and yet-unvisited siblings.
    void ensure(int bytes) {
      if (capacity >= bytes) return;
      capacity = Math.max(4352, bytes + 256);
      long old = path;
      path = m.allocate(capacity);
      m.write(handle + 32, 8, path);
      m.write(handle + 48, 8, capacity);
      for (Entry e : live.values()) paths(e);
      if (old != 0) m.free(old);
    }

    void paths(Entry e) {
      boolean relative = e.level > 0 && (options & NOCHDIR) == 0;
      m.write(e.address + 40, 8, relative ? e.address + 120 : path);
      m.write(e.address + 48, 8, path);
    }

    Entry entry(Entry parent, String name, String full, String key) {
      byte[] bytes = name.getBytes(UTF_8);
      int offset = (120 + bytes.length + 16) & ~15;
      boolean stat = (options & NOSTAT) == 0;
      long p = m.allocate(offset + (stat ? 128 : 0));
      Entry e = new Entry(p, stat ? p + offset : 0, full, key, parent);
      live.put(p, e);
      m.write(p + 8, 8, address(parent));
      paths(e);
      m.write(p + 64, 8, full.getBytes(UTF_8).length);
      m.write(p + 72, 8, bytes.length);
      m.write(p + 100, 2, e.level);
      m.write(p + 106, 2, NOINSTR);
      m.write(p + 112, 8, e.stat);
      m.put(p + 120, bytes);
      return e;
    }

    void kind(Entry e, int info, int error) {
      m.write(e.address + 56, 4, e.error = error);
      m.write(e.address + 102, 2, e.info = info);
    }

    void inspect(Entry e, boolean follow) {
      boolean logical = follow || (options & LOGICAL) != 0;
      GuestFiles.Resolved r = fs.resolveAt(e.key, logical);
      int info;
      if (r.errno() != 0) {
        int error = r.errno();
        if (!logical || (r = fs.resolveAt(e.key, false)).errno() != 0 || !r.node().symlink()) {
          if (e.stat != 0) m.fill(e.stat, 128, 0);
          kind(e, NS, error);
          return;
        }
        info = SLNONE;
      } else if (r.node().folder()) {
        info = D;
        m.write(e.address + 80, 8, inode(r));
        m.write(e.address + 96, 4, 2);
        if (e.level > 0 && (e.path.endsWith("/.") || e.path.endsWith("/.."))) info = DOT;
        else for (Entry p = e.parent; p.level >= 0; p = p.parent) {
          if (r.path().equals(p.resolved)) {
            m.write(e.address, 8, p.address);
            info = DC;
            break;
          }
        }
      } else info = r.node().symlink() ? SL : r.node().fifo ? OTHER : FILE;
      e.resolved = r.path();
      if (e.stat != 0) stat(e.stat, r);
      kind(e, info, 0);
    }

    Entry link(List<Entry> list) {
      if (compare != 0 && list.size() > 1) {
        long pair = m.allocate(16);
        try {
          list.sort((a, b) -> {
            m.write(pair, 8, a.address);
            m.write(pair + 8, 8, b.address);
            return (int) rt.function(compare, pair, pair + 8);
          });
        } finally { m.free(pair); }
      }
      Entry next = null;
      for (int i = list.size() - 1; i >= 0; i--) {
        Entry e = list.get(i);
        m.write(e.address + 16, 8, address(e.next = next));
        next = e;
      }
      return next;
    }

    void open(List<String> roots) {
      ensure(4096);
      Entry parent = entry(null, "", "", "");
      List<Entry> list = new ArrayList<>();
      for (String root : roots) {
        Entry e = entry(parent, root, root, root.startsWith("/") || root.isEmpty() ? root : join(start, root));
        m.write(e.address + 40, 8, e.address + 120);
        inspect(e, (options & COMFOLLOW) != 0);
        list.add(e);
      }
      current = entry(null, "", "", "");
      kind(current, INIT, 0);
      m.write(current.address + 16, 8, address(current.next = link(list)));
      m.write(handle, 8, current.address);
    }

    void release(Entry e) {
      live.remove(e.address);
      m.free(e.address);
    }

    void discardChildren() {
      while (children != null) {
        Entry e = children;
        children = e.next;
        release(e);
      }
      m.write(handle + 8, 8, 0);
    }

    int list(boolean names) {
      discardChildren();
      namesOnly = names;
      Entry dir = current;
      String[] files = fs.walkChildren(dir.resolved);
      if (files == null) return directoryError(dir.resolved);
      List<Entry> list = new ArrayList<>();
      if ((options & SEEDOT) != 0) {
        add(list, dir, ".");
        add(list, dir, "..");
      }
      for (String name : files) add(list, dir, name);
      children = link(list);
      m.write(handle + 8, 8, address(children));
      return 0;
    }

    void add(List<Entry> list, Entry dir, String name) {
      Entry e = entry(dir, name, join(dir.path, name), join(dir.resolved, name));
      if (namesOnly) kind(e, NSOK, 0);
      else {
        inspect(e, false);
        if ((options & (NOSTAT | PHYSICAL)) == (NOSTAT | PHYSICAL) && (e.info == FILE || e.info == SL || e.info == OTHER))
          kind(e, NSOK, 0);
      }
      list.add(e);
    }

    int instruction(Entry e) { return (int) m.read(e.address + 106, 2); }

    Entry advance() {
      Entry e = current;
      if (e == null) return null;
      int action = instruction(e);
      m.write(e.address + 106, 2, NOINSTR);
      if (action == AGAIN || action == FOLLOW && (e.info == SL || e.info == SLNONE)) {
        discardChildren();
        inspect(e, action == FOLLOW);
        return e;
      }
      if (e.info == D) {
        // As in bionic, the first child is current before its instruction takes effect.
        // For later siblings the same instruction applies before the entry is returned.
        if (action != SKIP) {
          int error = children == null || namesOnly ? list(false) : 0;
          if (error != 0) { kind(e, DNR, error); return e; }
          if (children != null) {
            Entry first = children;
            children = null;
            m.write(handle + 8, 8, 0);
            return first;
          }
        }
        discardChildren();
        kind(e, DP, 0);
        return e;
      }
      for (;;) {
        Entry next = e.next;
        Entry parent = e.parent;
        release(e);
        if (next == null) {
          if (parent.level < 0) return null;
          kind(parent, DP, 0);
          return parent;
        }
        if (next.level == 0) {
          String name = next.path.equals("/") ? "/" : next.path.substring(next.path.lastIndexOf('/') + 1);
          byte[] root = (name + "\0").getBytes(UTF_8);
          m.put(next.address + 120, root);
          m.write(next.address + 72, 8, root.length - 1);
          paths(next);
          return next;
        }
        e = next;
        if (instruction(e) == SKIP) continue;
        if (instruction(e) == FOLLOW) {
          inspect(e, true);
          m.write(e.address + 106, 2, NOINSTR);
        }
        return e;
      }
    }

    Entry read() {
      current = advance();
      m.write(handle, 8, address(current));
      if ((options & NOCHDIR) == 0) cwd = current == null || current.level == 0 ? start : current.parent.resolved;
      if (current != null) {
        byte[] bytes = (current.path + "\0").getBytes(UTF_8);
        ensure(bytes.length);
        m.put(path, bytes);
      }
      return current;
    }

    public void close() {
      if ((options & NOCHDIR) == 0) cwd = start;
      for (Entry e : live.values()) m.free(e.address);
      m.free(path);
      m.free(handle);
    }
  }

  private int directoryError(String key) {
    GuestFiles.Resolved r = fs.resolveAt(key, true);
    return r.errno() != 0 ? r.errno() : r.node().folder() ? 13 : 20;
  }

  private long ftw(ArmCpu cpu, long[] x, int flags) {
    if ((int) x[2] <= 0 || (flags & ~15) != 0) { rt.libc.errno(cpu, 22); return -1; }
    int options = ((flags & 1) != 0 ? PHYSICAL : LOGICAL) | ((flags & 8) == 0 ? NOCHDIR : 0);
    try (Walk w = new Walk(options, 0)) {
      w.open(List.of(m.string(x[0], 4096)));
      for (Entry e; (e = w.read()) != null;) {
        if (e.info == D && (flags & 4) == 0) {
          int error = w.list(false);
          if (error != 0) w.kind(e, DNR, error);
        }
        if (e.info == NS && e.level == 0) { rt.libc.errno(cpu, e.error); return -1; }
        if (e.info == DC || e.info == D && (flags & 4) != 0 || e.info == DP && (flags & 4) == 0) continue;
        int type = switch (e.info) {
          case D -> 1; case DNR -> 2; case DP -> 3; case NS -> 4; case SL -> 5; case SLNONE -> 6; default -> 0;
        };
        long extra = w.handle + 16; // scratch for struct FTW, not visible as an FTS handle
        m.write(extra, 4, e.path.substring(0, e.path.lastIndexOf('/') + 1).getBytes(UTF_8).length);
        m.write(extra + 4, 4, e.level);
        int result = (int) rt.function(x[1], w.path, e.stat, type, extra);
        if (result != 0) return result;
      }
      return 0;
    }
  }

  long call(String name, ArmCpu cpu) {
    long[] x = cpu.x;
    long handle = x[0];
    int arg = (int) x[1];
    switch (name) {
      case "glob": return glob(cpu, m.string(handle, 4096), arg, x[2], x[3]);
      case "globfree": {
        long vector = m.read(handle + 32, 8);
        Glob result = globs.remove(vector);
        if (result != null) {
          for (long string : result.strings) m.free(string);
          m.free(vector);
        }
        m.write(handle + 32, 8, 0);
        return 0;
      }
      case "ftw", "ftw64", "nftw", "nftw64": return ftw(cpu, x, name.startsWith("n") ? (int) x[3] : 0);
      case "fts_open": {
        if ((arg & ~255) != 0 || m.read(handle, 8) == 0) { rt.libc.errno(cpu, 22); return 0; }
        List<String> roots = new ArrayList<>();
        for (long p = handle; m.read(p, 8) != 0; p += 8) {
          if (roots.size() >= 65536) { rt.libc.errno(cpu, 12); return 0; }
          roots.add(m.string(m.read(p, 8), 4096));
        }
        Walk w = new Walk((arg & LOGICAL) != 0 ? arg | NOCHDIR : arg, x[2]);
        try { w.open(roots); }
        catch (Throwable t) { w.close(); throw t; }
        walks.put(w.handle, w);
        return w.handle;
      }
    }
    Walk w = walks.get(handle);
    if (w == null) { rt.libc.errno(cpu, 22); return name.equals("fts_close") ? -1 : 0; }
    switch (name) {
      case "fts_read": {
        Entry e = w.read();
        if (e == null) rt.libc.errno(cpu, 0);
        return address(e);
      }
      case "fts_close": walks.remove(handle); w.close(); return 0;
      case "fts_set": {
        int action = (int) x[2];
        if (action < 0 || action > SKIP || !w.live.containsKey(x[1])) { rt.libc.errno(cpu, 22); return 1; }
        m.write(x[1] + 106, 2, action);
        return 0;
      }
      case "fts_children": {
        if (arg != 0 && arg != NAMEONLY) { rt.libc.errno(cpu, 22); return 0; }
        rt.libc.errno(cpu, 0);
        if (w.current == null) return 0;
        if (w.current.info == INIT) return address(w.current.next);
        if (w.current.info != D) return 0;
        int error = w.list(arg == NAMEONLY);
        if (error != 0) rt.libc.errno(cpu, error);
        return address(w.children);
      }
      default: throw new AssertionError(name);
    }
  }

  // Own the guest allocations independently of the caller's writable glob_t and path vector.
  private record Glob(long offset, List<Long> strings) {}
  private final Map<Long, Glob> globs = new ConcurrentHashMap<>();
  private static final int APPEND = 1, DOOFFS = 2, ERR = 4, MARK = 8, NOCHECK = 16, NOSORT = 32,
      ALTDIRFUNC = 64, BRACE = 128, MAGCHAR = 256, NOMAGIC = 512, NOESCAPE = 0x2000;

  private long glob(ArmCpu cpu, String pattern, int flags, long error, long out) {
    if ((flags & ALTDIRFUNC) != 0) { rt.libc.errno(cpu, 38); return -1; }
    long old = (flags & APPEND) == 0 ? 0 : m.read(out + 32, 8);
    Glob previous = globs.get(old);
    long offset = previous != null ? previous.offset : (flags & DOOFFS) == 0 ? 0 : m.read(out + 16, 8);
    if (offset < 0 || offset > 1_000_000) return -1;
    m.write(out + 8, 8, 0);
    m.write(out + 16, 8, offset);
    m.write(out + 24, 4, flags & ~MAGCHAR);
    m.write(out + 40, 8, error);
    if (previous == null) {
      m.write(out, 8, 0);
      m.write(out + 32, 8, 0);
    }
    List<String> matches = new ArrayList<>();
    Deque<String> patterns = new ArrayDeque<>();
    patterns.add(pattern);
    boolean magic = false;
    int budget = 100_000;
    while (!patterns.isEmpty()) {
      String part = patterns.removeFirst();
      if ((flags & BRACE) != 0) {
        int left = part.indexOf('{'), right = part.indexOf('}', left + 1);
        if (left >= 0 && right > left && part.substring(left, right).contains(",")) {
          String[] variants = part.substring(left + 1, right).split(",", -1);
          if (patterns.size() + variants.length > 4096 || (budget -= variants.length) < 0) return -1;
          for (int i = variants.length - 1; i >= 0; i--)
            patterns.addFirst(part.substring(0, left) + variants[i] + part.substring(right + 1));
          continue;
        }
      }
      List<String> paths = List.of(part.startsWith("/") ? "/" : "");
      for (String segment : part.split("/")) {
        if (segment.isEmpty()) continue;
        boolean wild = segment.indexOf('*') >= 0 || segment.indexOf('?') >= 0 || segment.indexOf('[') >= 0
            || (flags & NOESCAPE) == 0 && segment.indexOf('\\') >= 0;
        magic |= wild;
        List<String> next = new ArrayList<>();
        for (String base : paths) {
          if (--budget < 0) return -1;
          if (!wild) { next.add(join(base, segment)); continue; }
          String dir = resolve(base.isEmpty() ? "." : base);
          String[] names = fs.walkChildren(dir);
          if (names == null) {
            int why = directoryError(dir);
            if (error != 0) {
              byte[] bytes = (base + "\0").getBytes(UTF_8);
              long buffer = m.allocate(bytes.length);
              try {
                m.put(buffer, bytes);
                if ((int) rt.function(error, buffer, why) != 0) return -2;
              } finally { m.free(buffer); }
            }
            if ((flags & ERR) != 0) return -2;
            continue;
          }
          for (String name : names) {
            if (--budget < 0) return -1;
            if (name.startsWith(".") && !segment.startsWith(".")) continue;
            if (ArmStrings.matches(segment, name, (flags & NOESCAPE) != 0)) next.add(join(base, name));
          }
        }
        paths = next;
      }
      int before = matches.size();
      for (String path : paths) {
        String key = resolve(path);
        if (fs.lstatInfo(key) == null) continue;
        if ((flags & MARK) != 0 || part.endsWith("/")) {
          GuestFiles.Info target = fs.info(key);
          if (target != null && target.folder()) path = join(path, "");
          else if (part.endsWith("/")) continue;
        }
        matches.add(path);
      }
      if ((flags & NOSORT) == 0) matches.subList(before, matches.size()).sort(String::compareTo);
    }
    m.write(out + 24, 4, magic ? flags | MAGCHAR : flags & ~MAGCHAR);
    m.write(out + 8, 8, matches.size());
    if (matches.isEmpty()) {
      if ((flags & NOCHECK) == 0 && (magic || (flags & NOMAGIC) == 0)) return -3;
      matches.add(pattern);
    }
    List<Long> strings = previous == null ? new ArrayList<>() : new ArrayList<>(previous.strings);
    long vector = m.allocate((offset + strings.size() + matches.size() + 1) * 8);
    int kept = strings.size();
    try {
      for (String path : matches) {
        byte[] bytes = (path + "\0").getBytes(UTF_8);
        long p = m.allocate(bytes.length);
        strings.add(p);
        m.put(p, bytes);
      }
      for (int i = 0; i < strings.size(); i++) m.write(vector + (offset + i) * 8, 8, strings.get(i));
    } catch (Throwable t) {
      for (int i = kept; i < strings.size(); i++) m.free(strings.get(i));
      m.free(vector);
      throw t;
    }
    globs.put(vector, new Glob(offset, strings));
    if (previous != null && globs.remove(old, previous)) m.free(old);
    m.write(out, 8, strings.size());
    m.write(out + 32, 8, vector);
    return 0;
  }
}
