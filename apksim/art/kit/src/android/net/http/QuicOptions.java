package android.net.http;

import java.time.Duration;
import java.util.LinkedHashSet;
import java.util.Set;

/** Settings for QUIC, which the engine keeps and has no use for. */
public class QuicOptions {
  private final Set<String> hosts;
  private final String agent;
  private final Duration idle;
  private final Integer cache;
  QuicOptions(Builder b) { hosts = new LinkedHashSet<>(b.hosts); agent = b.agent; idle = b.idle; cache = b.cache; }
  public Set<String> getAllowedQuicHosts() { return hosts; }
  public String getHandshakeUserAgent() { return agent; }
  public Duration getIdleConnectionTimeout() { return idle; }
  public boolean hasInMemoryServerConfigsCacheSize() { return cache != null; }
  public int getInMemoryServerConfigsCacheSize() {
    if (cache == null) throw new IllegalStateException("InMemoryServerConfigsCacheSize is not set");
    return cache;
  }

  public static final class Builder {
    private final Set<String> hosts = new LinkedHashSet<>();
    private String agent;
    private Duration idle;
    private Integer cache;
    public Builder() {}
    public Builder addAllowedQuicHost(String host) { hosts.add(host); return this; }
    public Builder setHandshakeUserAgent(String to) { agent = to; return this; }
    public Builder setIdleConnectionTimeout(Duration to) { idle = to; return this; }
    public Builder setInMemoryServerConfigsCacheSize(int to) { cache = to; return this; }
    public QuicOptions build() { return new QuicOptions(this); }
  }
}
