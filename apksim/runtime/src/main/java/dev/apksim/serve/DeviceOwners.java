package dev.apksim.serve;

import java.io.IOException;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.Iterator;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.concurrent.CompletableFuture;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.atomic.AtomicInteger;

/**
 * Whose connection it is that reaches a device session's proxy (issue 707): the session app's, or another app's on
 * the device, which the inspector must neither list nor read. The proxy sees only that a connection came through `adb
 * reverse`; the device knows more: `/proc/net/tcp` and `tcp6` list every socket with its owner's uid, and an app's
 * socket to the proxy is one whose remote port is the proxy's. So each new connection is answered from a look at that
 * table: the sockets to the proxy not seen before are the ones that just arrived.
 *
 * <p>Several may arrive together, and a look cannot tell which is which. When all the new sockets are the app's, or
 * none is, every waiting connection has its answer. When they are mixed, none is taken for the app's: a connection of
 * the app's is then carried unread and unlisted (it works as it would without the inspector), which is the safe way
 * to be wrong. A socket seen whose connection never arrives is forgotten after two seconds. The shell's own sockets
 * (the watchdog's questions) are not counted.
 */
final class DeviceOwners {
  private static final int SHELL_UID = 2000;
  private final String serial;
  private final int uid, port;
  private final Object lock = new Object();
  private final List<CompletableFuture<Boolean>> pending = new ArrayList<>();
  private boolean running;
  /** Device-side ports matched to a connection already. */
  private final Map<Integer, Integer> matched = new HashMap<>();
  /** Seen and not matched yet: the port, and its owner's uid and when it was first seen. */
  private final Map<Integer, long[]> fresh = new LinkedHashMap<>();
  /** Connections not taken for the app's because the look was mixed or failed. */
  final AtomicInteger unsure = new AtomicInteger();

  DeviceOwners(String serial, int uid, int port) {
    this.serial = serial;
    this.uid = uid;
    this.port = port;
  }

  /** The uid the device runs `pkg` under (its first user's), or -1. */
  static int uidOf(String serial, String pkg) {
    String out = DeviceTarget.shell(serial, "cmd package list packages -U " + DeviceHandoff.q(pkg));
    for (String l : out.split("\n")) {
      java.util.regex.Matcher m = java.util.regex.Pattern.compile("^package:(\\S+)\\s+uid:(\\d+)").matcher(l.strip());
      if (m.find() && m.group(1).equals(pkg)) return Integer.parseInt(m.group(2));
    }
    return -1;
  }

  /** The table's sockets whose remote port is `port`: device-side port → uid; null when the table cannot be read. */
  static Map<Integer, Integer> parse(String table, int port) {
    Map<Integer, Integer> out = new HashMap<>();
    boolean any = false;
    for (String l : table.split("\n")) {
      String[] f = l.strip().split("\\s+");
      if (f.length < 8 || !f[0].endsWith(":") || f[1].lastIndexOf(':') < 0 || f[2].lastIndexOf(':') < 0) continue;
      try {
        int local = Integer.parseInt(f[1].substring(f[1].lastIndexOf(':') + 1), 16), remote = Integer.parseInt(f[2].substring(f[2].lastIndexOf(':') + 1), 16);
        int owner = Integer.parseInt(f[7]);
        any = true;
        if (remote == port && owner != SHELL_UID && owner != 0) out.put(local, owner);
      } catch (NumberFormatException e) {
        // a header line
      }
    }
    return any ? out : null;
  }

  private Map<Integer, Integer> look() {
    try {
      DeviceTarget.Result r = DeviceTarget.run(serial, List.of("shell", "cat /proc/net/tcp /proc/net/tcp6 2>/dev/null"), 5, 4 << 20);
      return parse(r.out(), port);
    } catch (IOException e) {
      return null;
    }
  }

  /** Whether the device's table can be read at all (the device's rules may forbid it): without it nothing can be told apart. */
  boolean usable() {
    return uid > 0 && look() != null;
  }

  /** Whether the connection that just reached the proxy is the app's; waits for a look (five seconds at most). */
  boolean mine() {
    CompletableFuture<Boolean> w = new CompletableFuture<>();
    synchronized (lock) {
      pending.add(w);
      if (!running) {
        running = true;
        Thread.ofVirtual().name("device-owners").start(this::work);
      }
    }
    try {
      return w.get(5, TimeUnit.SECONDS);
    } catch (InterruptedException e) {
      Thread.currentThread().interrupt();
      return false;
    } catch (Exception e) {
      unsure.incrementAndGet();
      return false;
    }
  }

  private void work() {
    while (true) {
      List<CompletableFuture<Boolean>> batch;
      synchronized (lock) {
        if (pending.isEmpty()) {
          running = false;
          return;
        }
        batch = new ArrayList<>(pending);
        pending.clear();
      }
      List<Boolean> answers;
      try {
        answers = decide(look(), batch.size(), System.currentTimeMillis());
      } catch (RuntimeException e) {
        answers = null;
      }
      for (int i = 0; i < batch.size(); i++) batch.get(i).complete(answers != null && answers.get(i));
    }
  }

  /** One look's verdicts for `n` waiting connections (see the class comment); only the worker calls it. */
  List<Boolean> decide(Map<Integer, Integer> table, int n, long now) {
    List<Boolean> out = new ArrayList<>();
    if (table == null) {
      unsure.addAndGet(n);
      for (int i = 0; i < n; i++) out.add(false);
      return out;
    }
    matched.keySet().retainAll(table.keySet());
    for (Iterator<Map.Entry<Integer, long[]>> it = fresh.entrySet().iterator(); it.hasNext(); ) {
      Map.Entry<Integer, long[]> e = it.next();
      if (!table.containsKey(e.getKey())) {
        it.remove();
      } else if (now - e.getValue()[1] > 2_000) {
        matched.put(e.getKey(), (int) e.getValue()[0]);  // its connection never came: no longer in anyone's way
        it.remove();
      }
    }
    for (Map.Entry<Integer, Integer> e : table.entrySet()) {
      if (!matched.containsKey(e.getKey()) && !fresh.containsKey(e.getKey())) fresh.put(e.getKey(), new long[] {e.getValue(), now});
    }
    int mine = 0, other = 0;
    for (long[] v : fresh.values()) {
      if (v[0] == uid) mine++;
      else other++;
    }
    boolean verdict = mine > 0 && other == 0;
    if (mine > 0 && other > 0) unsure.addAndGet(n);
    for (int i = 0; i < n; i++) out.add(verdict);
    // As many sockets as connections answered are spoken for. Mixed, the app's go first: a later connection is then
    // never taken for the app's on the strength of a socket that was really this batch's.
    int take = n;
    for (int pass = 0; pass < 2 && take > 0; pass++) {
      for (Iterator<Map.Entry<Integer, long[]>> it = fresh.entrySet().iterator(); it.hasNext() && take > 0; ) {
        Map.Entry<Integer, long[]> e = it.next();
        if ((e.getValue()[0] == uid) == (pass == 0)) {
          matched.put(e.getKey(), (int) e.getValue()[0]);
          it.remove();
          take--;
        }
      }
    }
    return out;
  }
}
