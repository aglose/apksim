package dev.apksim.serve;

import java.io.IOException;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.StandardCopyOption;
import java.util.ArrayList;
import java.util.List;
import java.util.Map;
import java.util.stream.Stream;

/**
 * A device's proxy setting while a device session's network inspector uses it (issue 707, docs/beam.md "The inspector
 * on a device"), and its way back. The inspector needs the device's global HTTP proxy (`settings put global
 * http_proxy 127.0.0.1:PORT`, reached through `adb reverse`); a device left pointing at a proxy that is gone has no
 * network, so every way a session can end must put the setting back to what was found:
 *
 * <ul>
 * <li><b>A marker file first.</b> Before anything on the device changes, `DIR/SERIAL.json` records what was found, the
 *     port and the process that owns the change. It is removed only after the setting has been read back as no longer
 *     ours.
 * <li><b>The session's own end</b> (quit, the page leaving, the agent gone): the bridge's shutdown restores.
 * <li><b>The bridge killed</b>, or the device gone when it ended: the marker stays. The agent restores from it when the
 *     session's process has ended, when it starts, and every few seconds while a marker has no living owner and its
 *     device is attached ({@link #recover}).
 * <li><b>The device unplugged</b>: nothing on this Mac can reach it, so a small watchdog left running on the device
 *     (a shell loop, {@link #watchdog}) asks the proxy every 3 s whether it is still there and, after three misses,
 *     puts the setting back itself. It ends when the setting is no longer ours.
 * </ul>
 *
 * <p>Put back means: the value found, or for none (`null`) `:0`, which is what makes Android drop the proxy (deleting
 * the setting alone leaves the proxy in force), and then the setting deleted once the system has taken that in. A
 * setting someone changed meanwhile is theirs and is left alone.
 */
final class DeviceProxyGuard {
  private DeviceProxyGuard() {}

  /** What the device's own setting may look like for this to promise it back: `null`, empty, or host:port. */
  private static final String RESTORABLE = "null|[A-Za-z0-9._\\-\\[\\]:]{0,300}";
  /** What `settings get` answers when it worked: `null` or a value. Empty, or an error's words, is no answer. */
  private static final String ANSWERED = "null|[A-Za-z0-9._\\-\\[\\]:]{1,300}";

  record Marker(String serial, String was, int port, long pid, long started) {
    String json() {
      return "{\"serial\":" + Http.q(serial) + ",\"was\":" + Http.q(was) + ",\"port\":" + port + ",\"pid\":" + pid + ",\"started\":" + started + "}\n";
    }

    /** Whether the process that made the change still runs (the same process, not a later one with its number). */
    boolean ownerAlive() {
      return ProcessHandle.of(pid).filter(ProcessHandle::isAlive)
          .map(h -> h.info().startInstant().map(i -> Math.abs(i.toEpochMilli() - started) < 5_000).orElse(true)).orElse(false);
    }

    String ours() {
      return "127.0.0.1:" + port;
    }
  }

  static Path file(Path dir, String serial) {
    // A serial is [A-Za-z0-9._:-]; ':' (an address) is not for a file name everywhere.
    return dir.resolve(serial.replace(':', '_') + ".json");
  }

  static Marker read(Path f) {
    try {
      if (Json.parse(Files.readString(f)) instanceof Map<?, ?> m && m.get("serial") instanceof String s && s.matches(DeviceHandoff.SERIAL)
          && m.get("was") instanceof String w && w.matches(RESTORABLE) && m.get("port") instanceof Number p && m.get("pid") instanceof Number pid
          && m.get("started") instanceof Number st && p.intValue() > 0 && p.intValue() < 65536) {
        return new Marker(s, w, p.intValue(), pid.longValue(), st.longValue());
      }
    } catch (IOException | RuntimeException e) {
      // unreadable: below
    }
    return null;
  }

  /**
   * Points the device's proxy at this Mac's loopback `port` through `adb reverse`. The marker is written before the
   * device is touched; any failure after that undoes what was done and throws.
   */
  static Marker set(Path dir, String serial, int port) throws IOException {
    Files.createDirectories(dir);
    Path f = file(dir, serial);
    Marker old = Files.exists(f) ? read(f) : null;
    if (old != null) {
      if (old.ownerAlive()) throw new IOException("another session already holds the device's proxy setting");
      if (!restore(dir, serial, old)) throw new IOException("an earlier session's proxy setting on the device could not be put back yet");
      if (Files.exists(f)) throw new IOException("another session has just taken the device's proxy setting");
    } else {
      Files.deleteIfExists(f);  // unreadable: nothing in it to put back
    }
    DeviceTarget.Result got = DeviceTarget.run(serial, List.of("shell", "settings get global http_proxy"), 15);
    String was = got.out().strip();
    if (got.code() != 0 || !was.matches(RESTORABLE) || was.contains("\n")) {
      throw new IOException("the device's proxy setting could not be read (" + (was.length() > 80 ? was.substring(0, 80) : was) + ")");
    }
    ProcessHandle me = ProcessHandle.current();
    Marker m = new Marker(serial, was, port, me.pid(), me.info().startInstant().map(java.time.Instant::toEpochMilli).orElse(System.currentTimeMillis()));
    Path tmp = Files.createTempFile(dir, "marker", ".tmp");
    Files.writeString(tmp, m.json());
    Files.move(tmp, f, StandardCopyOption.ATOMIC_MOVE, StandardCopyOption.REPLACE_EXISTING);
    try {
      DeviceTarget.Result rev = DeviceTarget.run(serial, List.of("reverse", "tcp:" + port, "tcp:" + port), 15);
      if (rev.code() != 0) throw new IOException("adb reverse failed: " + rev.out().strip());
      DeviceTarget.Result put = DeviceTarget.run(serial, List.of("shell", "settings put global http_proxy " + m.ours() + "; settings get global http_proxy"), 15);
      if (put.code() != 0 || !put.out().strip().equals(m.ours())) throw new IOException("the device did not take the proxy setting: " + put.out().strip());
    } catch (IOException e) {
      restore(dir, serial, m);
      throw e;
    }
    return m;
  }

  /** The shell words that put `was` back in place of our value. */
  static String putBack(String was) {
    if (was.equals("null") || was.isEmpty() || was.equals(":0")) {
      // `:0` first: that is what makes ConnectivityService drop the proxy. The setting itself goes (when there was none)
      // only once the system's own copy is empty, since a deleted setting tells it nothing.
      return "settings put global http_proxy :0;"
          + (was.equals("null") ? " i=0; while [ $i -lt 15 ]; do h=$(settings get global global_http_proxy_host); case \"$h\" in ''|null) break;; esac;"
              + " i=$((i+1)); sleep 0.2; done; case \"$h\" in ''|null) settings delete global http_proxy >/dev/null;; esac;" : "");
    }
    return "settings put global http_proxy " + DeviceHandoff.q(was) + ";";
  }

  /** {@link #restore(Path, String, Marker)} of whichever marker the device has. */
  static boolean restore(Path dir, String serial) {
    return restore(dir, serial, null);
  }

  /**
   * Puts the device's setting back from its marker and removes the marker. True when nothing is left to do: restored,
   * or there was none. False when the device could not be reached or did not answer: the marker stays for the next
   * try. With `expected`, only that marker is acted on and removed: a caller that saw a dead session's marker a moment
   * ago (the agent's recovery) must not undo or forget the session that has started on the device since.
   */
  static boolean restore(Path dir, String serial, Marker expected) {
    Path f = file(dir, serial);
    if (!Files.exists(f)) return true;
    Marker m = read(f);
    if (m != null && expected != null && !m.equals(expected)) return true;  // another session's by now: its own to put back
    if (m == null) {
      // Not ours to interpret: left for a person, with its name saying so, rather than tried for ever.
      try {
        Files.move(f, f.resolveSibling(f.getFileName() + ".unreadable"), StandardCopyOption.REPLACE_EXISTING);
      } catch (IOException e) {
        // stays
      }
      return true;
    }
    try {
      // One call: only while the value is still ours (changed meanwhile, it is someone's own choice), then what it is now.
      String cmd = "pkill -f 'apksim-proxy-watch[-]" + m.port() + "$' >/dev/null 2>&1; cur=$(settings get global http_proxy);"
          + " if [ \"$cur\" = \"" + m.ours() + "\" ]; then " + putBack(m.was()) + " fi; echo \"now=$(settings get global http_proxy)\"";
      DeviceTarget.Result r = DeviceTarget.run(serial, List.of("shell", cmd), 20);
      String now = null;
      for (String l : r.out().split("\n")) if (l.strip().startsWith("now=")) now = l.strip().substring(4);
      // Restored only when the device said what the setting is now and it is not ours. No answer (the settings service
      // not up yet after a reboot, an error's words) proves nothing: the marker is all that can still put it back.
      if (r.code() != 0 || now == null || !now.matches(ANSWERED) || now.equals(m.ours())) return false;
      try {
        DeviceTarget.run(serial, List.of("reverse", "--remove", "tcp:" + m.port()), 10);
      } catch (IOException e) {
        // the proxy setting is back, which is what matters; a reverse goes with the device's adb connection anyway
      }
      if (m.equals(read(f))) Files.deleteIfExists(f);  // still the marker acted on, not one written since
      return true;
    } catch (IOException e) {
      return false;
    }
  }

  /** Whether a marker written in the last `withinMs` is still there: something this Mac's agent has yet to put back. */
  static boolean waiting(Path dir, long withinMs) {
    if (!Files.isDirectory(dir)) return false;
    try (Stream<Path> s = Files.list(dir)) {
      long since = System.currentTimeMillis() - withinMs;
      for (Path f : (Iterable<Path>) s::iterator) {
        if (f.getFileName().toString().endsWith(".json") && Files.getLastModifiedTime(f).toMillis() > since) return true;
      }
    } catch (IOException e) {
      // none seen
    }
    return false;
  }

  /** Whether `value`, what `settings get` answered, says the setting is someone else's or gone (no answer says neither). */
  static boolean notOurs(String value, Marker m) {
    return value.matches(ANSWERED) && !value.equals(m.ours());
  }

  /** The markers in `dir`. */
  static List<Marker> markers(Path dir) {
    List<Marker> out = new ArrayList<>();
    if (!Files.isDirectory(dir)) return out;
    try (Stream<Path> s = Files.list(dir)) {
      for (Path f : (Iterable<Path>) s::iterator) {
        if (!f.getFileName().toString().endsWith(".json")) continue;
        Marker m = read(f);
        if (m != null) out.add(m);
      }
    } catch (IOException e) {
      // none readable now
    }
    return out;
  }

  /**
   * Restores every device whose marker has no living owner and which adb has now; how many are still waiting (their
   * device is not attached, or did not answer). Cheap when there is no marker: one directory listing, and adb is not run.
   */
  static int recover(Path dir) {
    int waiting = 0;
    List<Marker> dead = new ArrayList<>();
    for (Marker m : markers(dir)) if (!m.ownerAlive()) dead.add(m);
    if (dead.isEmpty()) return 0;
    for (Marker m : dead) {
      boolean ready;
      try {
        // One short question of that device alone (not a listing, which describes every attached device).
        DeviceTarget.Result st = DeviceTarget.run(m.serial(), List.of("get-state"), 5);
        ready = st.code() == 0 && st.out().strip().equals("device");
      } catch (IOException e) {
        ready = false;
      }
      if (!ready || !restore(dir, m.serial(), m)) waiting++;
      else if (!Files.exists(file(dir, m.serial()))) System.err.println("[beam] put back the proxy setting of the device " + m.serial() + " (a session's inspector left it set)");
    }
    return waiting;
  }

  /**
   * Leaves a watchdog on the device: while the setting is ours it asks the proxy for `alivePath` every 3 s, and after
   * three answers missed in a row puts the setting back and ends. False (and no watchdog) when the device's shell
   * cannot ask now, so it would only ever see misses.
   */
  static boolean watchdog(Marker m, String alivePath) {
    if (!alivePath.matches("/[A-Za-z0-9-]{8,80}")) return false;
    String probe = "printf 'GET " + alivePath + " HTTP/1.0\\r\\n\\r\\n' | nc -w 3 127.0.0.1 " + m.port() + " 2>/dev/null";
    try {
      DeviceTarget.Result test = DeviceTarget.run(m.serial(), List.of("shell", probe), 15);
      if (!test.out().contains(alivePath)) return false;
      String loop = "n=0; while :; do sleep 3; [ \"$(settings get global http_proxy)\" = \"" + m.ours() + "\" ] || exit 0;"
          + " r=$(" + probe + "); case \"$r\" in *" + alivePath + "*) n=0;; *) n=$((n+1));; esac;"
          + " if [ $n -ge 3 ]; then " + putBack(m.was()) + " exit 0; fi; done";
      // Its own session and no hang-up: it must outlive the adb connection, which is the case it is there for.
      String start = "if command -v setsid >/dev/null 2>&1; then setsid nohup sh -c " + DeviceHandoff.q(loop) + " apksim-proxy-watch-" + m.port()
          + " >/dev/null 2>&1 </dev/null & else nohup sh -c " + DeviceHandoff.q(loop) + " apksim-proxy-watch-" + m.port() + " >/dev/null 2>&1 </dev/null & fi";
      return DeviceTarget.run(m.serial(), List.of("shell", start), 15).code() == 0;
    } catch (IOException e) {
      return false;
    }
  }
}
