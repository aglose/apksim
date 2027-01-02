package dev.apksim;

import android.net.INetworkStatsService;
import android.net.INetworkStatsSession;
import android.net.NetworkStats;
import android.net.NetworkStatsHistory;
import android.net.NetworkTemplate;
import android.net.connectivity.android.net.netstats.StatsResult;
import android.net.connectivity.android.net.netstats.TrafficStatsRateLimitCacheConfig;
import android.os.Binder;

/** The framework's NetworkStatsManager with an empty usage database (issue 847). Loaded on first lookup only. */
final class NetworkStatsService extends INetworkStatsService.Default {
  static final Binder BINDER = new Binder();
  static {
    BINDER.attachInterface(new NetworkStatsService(), INetworkStatsService.Stub.DESCRIPTOR);
  }

  @Override public Binder asBinder() { return BINDER; }
  @Override public INetworkStatsSession openSession() { return new Session(); }
  @Override public INetworkStatsSession openSessionForUsageStats(int flags, String pkg) { return openSession(); }
  @Override public NetworkStats getDataLayerSnapshotForUid(int uid) { return new NetworkStats(0, 0); }
  @Override public NetworkStats getUidStatsForTransport(int transport) { return new NetworkStats(0, 0); }
  @Override public String[] getMobileIfaces() { return new String[0]; }
  @Override public StatsResult getUidStats(int uid) { return new StatsResult(0, 0, 0, 0); }
  @Override public StatsResult getIfaceStats(String iface) { return new StatsResult(0, 0, 0, 0); }
  @Override public StatsResult getTotalStats() { return new StatsResult(0, 0, 0, 0); }
  @Override public TrafficStatsRateLimitCacheConfig getRateLimitCacheConfig() {
    return new TrafficStatsRateLimitCacheConfig(false, 0, 0);
  }

  private static final class Session extends INetworkStatsSession.Default {
    private static final long HOUR = 3_600_000L;

    @Override public int[] getRelevantUids() { return new int[0]; }
    @Override public NetworkStats getDeviceSummaryForNetwork(NetworkTemplate t, long start, long end) {
      return new NetworkStats(0, 0);
    }
    @Override public NetworkStats getSummaryForNetwork(NetworkTemplate t, long start, long end) {
      return new NetworkStats(0, 0);
    }
    @Override public NetworkStats getSummaryForAllUid(NetworkTemplate t, long start, long end, boolean tags) {
      return new NetworkStats(0, 0);
    }
    @Override public NetworkStats getTaggedSummaryForAllUid(NetworkTemplate t, long start, long end) {
      return new NetworkStats(0, 0);
    }
    @Override public NetworkStatsHistory getHistoryForNetwork(NetworkTemplate t, int fields) {
      return new NetworkStatsHistory(HOUR, 0, fields);
    }
    @Override public NetworkStatsHistory getHistoryIntervalForNetwork(NetworkTemplate t, int fields, long start, long end) {
      return getHistoryForNetwork(t, fields);
    }
    @Override public NetworkStatsHistory getHistoryForUid(NetworkTemplate t, int uid, int set, int tag, int fields) {
      return getHistoryForNetwork(t, fields);
    }
    @Override public NetworkStatsHistory getHistoryIntervalForUid(NetworkTemplate t, int uid, int set, int tag,
        int fields, long start, long end) {
      return getHistoryForNetwork(t, fields);
    }
  }
}
