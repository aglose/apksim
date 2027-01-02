package dev.apksim.net;

import java.util.Locale;

/** A standalone guest uses the same profile constants, jitter and loss distributions as the default engine. */
public final class TrafficProfile {
  public static final TrafficProfile ONLINE = new TrafficProfile("online", Conditions.ONLINE);
  public static final TrafficProfile OFFLINE = new TrafficProfile("offline", Conditions.OFFLINE);
  private final String spec;
  private final Conditions conditions;

  private TrafficProfile(String spec, Conditions conditions) { this.spec = spec; this.conditions = conditions; }

  public static TrafficProfile parse(String spec) {
    String s = spec.strip().toLowerCase(Locale.ROOT).replaceAll("\\s+", ":");
    if (!s.matches("online|offline|3g|lossy|(?:latency|bandwidth):[0-9]+(?:[:,](?:latency|bandwidth):[0-9]+)?"))
      throw new IllegalArgumentException("expected online, offline, 3g, lossy, latency:MS, bandwidth:KBPS or both");
    Conditions c = Conditions.parse(s);
    if (c.offline()) return OFFLINE;
    return c.shaped() ? new TrafficProfile(s, c) : ONLINE;
  }

  public String spec() { return spec; }
  public String describe() { return conditions.describe(); }
  public int rate(boolean down) { return down ? conditions.downKbps() : conditions.upKbps(); }
  public int rtt() { return conditions.rtt(); }
  public boolean refuse() { return conditions.refuse(); }
  public boolean reset() { return conditions.reset(); }
}
