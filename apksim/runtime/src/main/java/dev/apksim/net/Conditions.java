package dev.apksim.net;

import java.util.Locale;
import java.util.concurrent.ThreadLocalRandom;

/**
 * A network condition: offline, extra round-trip time (with jitter), bandwidth each way, and loss (refused
 * connections and exchanges reset before their response). Immutable; Net swaps the current one.
 */
record Conditions(String name, boolean offline, int rttMs, int jitterMs, int downKbps, int upKbps,
    double refusePercent, double resetPercent) {

  static final Conditions ONLINE = new Conditions("online", false, 0, 0, 0, 0, 0, 0);
  static final Conditions OFFLINE = new Conditions("offline", true, 0, 0, 0, 0, 0, 0);
  static final Conditions THREE_G = new Conditions("3g", false, 300, 0, 750, 250, 0, 0);
  static final Conditions LOSSY = new Conditions("lossy", false, 150, 100, 1000, 1000, 2, 3);

  /** online|offline|3g|lossy, or latency:MS and bandwidth:KBPS, one or both (a comma or a space between them, and a space for the colon). */
  static Conditions parse(String spec) {
    String s = spec.trim().toLowerCase(Locale.ROOT);
    return switch (s) {
      case "online", "none", "" -> ONLINE;
      case "offline", "airplane" -> OFFLINE;
      case "3g" -> THREE_G;
      case "lossy" -> LOSSY;
      default -> custom(spec, s.split("[\\s:,]+"));
    };
  }

  private static Conditions custom(String spec, String[] words) {
    if (words.length == 0) throw new IllegalArgumentException("unknown network profile " + spec);
    int rtt = -1;
    int kbps = -1;
    for (int i = 0; i < words.length; i += 2) {
      boolean latency = words[i].equals("latency");
      if (!latency && !words[i].equals("bandwidth")) throw new IllegalArgumentException("unknown network profile " + spec);
      int n = i + 1 < words.length && words[i + 1].matches("\\d{1,9}") ? Integer.parseInt(words[i + 1]) : -1;
      if (n < 0) throw new IllegalArgumentException(words[i] + " takes a number of " + (latency ? "ms" : "kbps") + ", not " + spec);
      if ((latency ? rtt : kbps) >= 0) throw new IllegalArgumentException(words[i] + " twice in " + spec);
      if (latency) rtt = n; else kbps = n;
    }
    String name = kbps < 0 ? "latency " + rtt : rtt < 0 ? "bandwidth " + kbps : "latency " + rtt + " bandwidth " + kbps;
    return new Conditions(name, false, Math.max(rtt, 0), 0, Math.max(kbps, 0), Math.max(kbps, 0), 0, 0);
  }

  boolean shaped() {
    return rttMs > 0 || downKbps > 0 || upKbps > 0 || refusePercent > 0 || resetPercent > 0;
  }

  /** One round trip, with jitter. */
  int rtt() {
    if (rttMs <= 0) return 0;
    if (jitterMs <= 0) return rttMs;
    return Math.max(0, rttMs + ThreadLocalRandom.current().nextInt(-jitterMs, jitterMs + 1));
  }

  boolean refuse() {
    return refusePercent > 0 && ThreadLocalRandom.current().nextDouble(100) < refusePercent;
  }

  boolean reset() {
    return resetPercent > 0 && ThreadLocalRandom.current().nextDouble(100) < resetPercent;
  }

  /** Sleeps as long as n bytes take at kbps (0: unlimited). */
  static void pace(int n, int kbps) {
    if (kbps <= 0 || n <= 0) return;
    sleep(n * 8L / kbps);
  }

  static void sleep(long ms) {
    if (ms <= 0) return;
    try {
      Thread.sleep(ms);
    } catch (InterruptedException e) {
      Thread.currentThread().interrupt();
    }
  }

  String describe() {
    if (offline) return "offline";
    if (!shaped()) return "online";
    StringBuilder b = new StringBuilder(name).append(" (");
    if (rttMs > 0) b.append("rtt ").append(rttMs).append(jitterMs > 0 ? "±" + jitterMs : "").append(" ms, ");
    if (downKbps > 0) b.append(downKbps).append('/').append(upKbps).append(" kbps, ");
    if (refusePercent > 0) b.append(refusePercent).append("% refused, ");
    if (resetPercent > 0) b.append(resetPercent).append("% reset, ");
    b.setLength(b.length() - 2);
    return b.append(')').toString();
  }
}
