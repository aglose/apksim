package android.net.http;

import java.time.Duration;

/** Settings for name lookups, which are the host's here. */
public final class DnsOptions {
  public static final int DNS_OPTION_DISABLED = 2, DNS_OPTION_ENABLED = 1, DNS_OPTION_UNSPECIFIED = 0;
  private final int persist, stale, own, early;
  private final Duration period;
  private final StaleDnsOptions options;
  private DnsOptions(Builder b) { persist = b.persist; stale = b.stale; own = b.own; early = b.early; period = b.period; options = b.options; }
  public int getPersistHostCache() { return persist; }
  public Duration getPersistHostCachePeriod() { return period; }
  public int getStaleDns() { return stale; }
  public StaleDnsOptions getStaleDnsOptions() { return options; }
  public int getUseHttpStackDnsResolver() { return own; }
  public int getPreestablishConnectionsToStaleDnsResults() { return early; }

  public static final class Builder {
    private int persist, stale, own, early;
    private Duration period;
    private StaleDnsOptions options;
    public Builder() {}
    public Builder setPersistHostCache(int to) { persist = to; return this; }
    public Builder setPersistHostCachePeriod(Duration to) { period = to; return this; }
    public Builder setStaleDns(int to) { stale = to; return this; }
    public Builder setStaleDnsOptions(StaleDnsOptions to) { options = to; return this; }
    public Builder setUseHttpStackDnsResolver(int to) { own = to; return this; }
    public Builder setPreestablishConnectionsToStaleDnsResults(int to) { early = to; return this; }
    public DnsOptions build() { return new DnsOptions(this); }
  }

  public static class StaleDnsOptions {
    private final Duration fresh, expired;
    private final int cross, unresolved;
    StaleDnsOptions(Builder b) { fresh = b.fresh; expired = b.expired; cross = b.cross; unresolved = b.unresolved; }
    public Duration getFreshLookupTimeout() { return fresh; }
    public Duration getMaxExpiredDelay() { return expired; }
    public int getAllowCrossNetworkUsage() { return cross; }
    public int getUseStaleOnNameNotResolved() { return unresolved; }

    public static final class Builder {
      private Duration fresh, expired;
      private int cross, unresolved;
      public Builder() {}
      public Builder setFreshLookupTimeout(Duration to) { fresh = to; return this; }
      public Builder setMaxExpiredDelay(Duration to) { expired = to; return this; }
      public Builder setAllowCrossNetworkUsage(int to) { cross = to; return this; }
      public Builder setUseStaleOnNameNotResolved(int to) { unresolved = to; return this; }
      public StaleDnsOptions build() { return new StaleDnsOptions(this); }
    }
  }
}
