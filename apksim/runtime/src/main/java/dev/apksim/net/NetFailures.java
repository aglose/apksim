package dev.apksim.net;

import java.net.InetAddress;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.HashSet;
import java.util.Iterator;
import java.util.List;
import java.util.Map;
import java.util.Set;

/**
 * The app's requests that failed, counted whether or not any --network option is on: a connect that failed (refused,
 * unreachable, timed out, offline), a host name that did not resolve, a TLS handshake refused because nobody the app
 * trusts signed the server's certificate ({@link TlsTrust}), a request a replay had no answer for, and, while
 * the tap reads the app's connections (a recording, `--rec net`), an exchange that ended without an answer or with a
 * 5xx (not a stream the app reset itself, as a cancelled request is). `network failures` answers the count and the last
 * few; crawl.py reads it around a screen's reach (a screen reached while requests failed may show an error state that a
 * later walk does not: docs/crawl.md "Unstable screens").
 *
 * <p>A connect is counted per request, not per address ({@link #attempt}): a client that goes on to a host's next address
 * (OkHttp's routes and fast fallback, an IPv6 address first on a machine with no IPv6 route) leaves no failure behind
 * when that one connects, and one when none does. What the socket layer sees is one connect per address, so "the same
 * request" is: another address of the same host:port, whose connect starts no later than {@link #FALLBACK} after the
 * failure. A retry of the same address, or one later than that, is a request of its own. A failure a read has reported
 * stays: the count never goes down between two clears.
 *
 * <p>Counting costs next to nothing on a request that works: apart from connects (a lock and a short-lived object), each site is
 * on a path that is already throwing or failing. Not
 * counted: a failed lookup the JDK answers from its cache of failed lookups (10 s), a 4xx, failures inside connections
 * the JDK's own HttpURLConnection makes while no --network option is on, and anything native code does.
 */
public final class NetFailures {
  private NetFailures() {}

  /** How long after a failed connect the next address's connect may start and still be the same request. */
  static final long FALLBACK = 1_000_000_000L;

  private static final int KEEP = 5;
  private static final List<Line> LAST = new ArrayList<>();
  private static long count;

  private record Line(long at, String what) {}

  /** One connect to one address of a host, from {@link #attempt} until {@link #connected} or {@link #failed}. */
  static final class Attempt {
    private final String key;
    private final InetAddress address;
    private final long start = System.nanoTime();

    private Attempt(String key, InetAddress address) {
      this.key = key;
      this.address = address;
    }
  }

  /** Connects that failed on every address tried so far, not yet counted: another address may still connect. */
  private static final class Held {
    final String key;
    final Set<InetAddress> tried = new HashSet<>();
    long at;
    String line;

    Held(String key) {
      this.key = key;
    }
  }

  // All guarded by LAST.
  private static final List<Attempt> connecting = new ArrayList<>();
  private static final List<Held> held = new ArrayList<>();
  private static final Map<String, Map<InetAddress, Long>> connects = new HashMap<>();  // when each address last connected

  /** One failed request, [what] one line naming the host and why. */
  public static void note(String what) {
    synchronized (LAST) {
      add(System.nanoTime(), line(what));
    }
  }

  private static String line(String what) {
    String line = what.replace('\n', ' ').replace('\r', ' ');
    return line.length() > 200 ? line.substring(0, 200) + "..." : line;
  }

  private static Runnable observer;

  public static void onFailure(Runnable listener) {
    synchronized (LAST) {
      observer = listener;
    }
  }

  /** A passive reader must not commit a failed address while another can still succeed. */
  public static void settleElapsed() {
    synchronized (LAST) {
      settle();
    }
  }

  /** One more failure, kept among the last few by when it happened: a held one is added after later ones. */
  private static void add(long at, String line) {  // holding LAST
    count++;
    if (observer != null) observer.run();
    int i = LAST.size();
    while (i > 0 && LAST.get(i - 1).at - at > 0) i--;
    LAST.add(i, new Line(at, line));
    if (LAST.size() > KEEP) LAST.remove(0);
  }

  /** A connect to [address] of [host] is starting; [address] null: not one of several (the JDK looks the name up itself). */
  static Attempt attempt(String host, int port, InetAddress address) {
    Attempt a = new Attempt(host + ":" + port, address);
    synchronized (LAST) {
      connecting.add(a);  // before settling: what this connect may still take back is not counted under it
      settle();
    }
    return a;
  }

  /** [a] connected: the failures of the host's other addresses just before it, or beside it, were no request's failure. */
  static void connected(Attempt a) {
    synchronized (LAST) {
      if (!connecting.remove(a) || a.address == null) return;  // not in the list: reset since it started
      held.removeIf(h -> h.key.equals(a.key) && !h.tried.contains(a.address) && a.start - h.at <= FALLBACK);
      connects.computeIfAbsent(a.key, k -> new HashMap<>()).put(a.address, System.nanoTime());
    }
  }

  /** [a] failed, [what] one line naming the host and why; null: not a failure to count (counted elsewhere). */
  static void failed(Attempt a, String what) {
    synchronized (LAST) {
      if (!connecting.remove(a) || what == null) return;
      if (a.address == null) {
        add(System.nanoTime(), line(what));
        return;
      }
      // Another address connected while this one was still trying (the loser of a race, which the client then closes).
      for (Map.Entry<InetAddress, Long> c : connects.getOrDefault(a.key, Map.of()).entrySet()) {
        if (!c.getKey().equals(a.address) && c.getValue() - a.start >= 0) return;
      }
      // The next address of a request whose earlier one failed: the same request, one failure.
      Held same = null;
      for (Held h : held) {
        if (h.key.equals(a.key) && !h.tried.contains(a.address) && a.start - h.at <= FALLBACK) {
          same = h;
          break;
        }
      }
      if (same == null) held.add(same = new Held(a.key));
      same.tried.add(a.address);
      same.at = System.nanoTime();
      same.line = line(what);
      settle();
    }
  }

  /** Whether a connect under way could still turn [h] into no failure. */
  private static boolean pending(Held h) {  // holding LAST
    for (Attempt a : connecting) {
      if (a.address != null && a.key.equals(h.key) && !h.tried.contains(a.address) && a.start - h.at <= FALLBACK) return true;
    }
    return false;
  }

  /** Counts the held failures nothing can take back any more. */
  private static void settle() {  // holding LAST
    long now = System.nanoTime();
    for (Iterator<Held> i = held.iterator(); i.hasNext(); ) {
      Held h = i.next();
      if (now - h.at > FALLBACK && !pending(h)) {
        add(h.at, h.line);
        i.remove();
      }
    }
  }

  /** At each launch (AppInfo.load) and test (SimRunner.resetState), as Gaps: "since launch" means this app's. */
  public static void reset() {
    synchronized (LAST) {
      count = 0;
      LAST.clear();
      connecting.clear();
      held.clear();
      connects.clear();
    }
  }

  /**
   * Counts every held failure no connect under way may take back, whatever its age: a reader sees a failure as soon as
   * the client has stopped trying, without waiting out {@link #FALLBACK}, and what it was told stays counted.
   */
  private static void commit() {  // holding LAST
    for (Iterator<Held> i = held.iterator(); i.hasNext(); ) {
      Held h = i.next();
      if (!pending(h)) {
        add(h.at, h.line);
        i.remove();
      }
    }
  }

  /** The failures so far. */
  public static long count() {
    synchronized (LAST) {
      commit();
      return count;
    }
  }

  /**
   * `network failures [clear]`: "N failed[: LAST | LAST]" (the newest last), the count kept unless cleared. A failure a
   * connect under way may still take back is in neither the answer nor the clear.
   */
  static String command(boolean clear) {
    StringBuilder b = new StringBuilder();
    synchronized (LAST) {
      commit();
      b.append(count).append(" failed");
      String sep = ": ";
      for (Line l : LAST) {
        b.append(sep).append(l.what);
        sep = " | ";
      }
      if (clear) {
        count = 0;
        LAST.clear();
      }
    }
    return b.toString();
  }
}
