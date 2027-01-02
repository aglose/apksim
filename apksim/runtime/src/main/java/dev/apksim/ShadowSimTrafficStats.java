package dev.apksim;

import android.net.TrafficStats;
import dev.apksim.net.TrafficCounters;
import org.robolectric.annotation.Implementation;
import org.robolectric.annotation.Implements;
import org.robolectric.annotation.Resetter;
import org.robolectric.shadows.ShadowTrafficStats;

/**
 * Answers TrafficStats byte and packet counters from {@link TrafficCounters} (fed by {@code Net.inputStream}/
 * {@code outputStream}) instead of Robolectric's {@code UNSUPPORTED (-1)}, while honoring explicit
 * {@code ShadowTrafficStats.set*()} overrides and keeping {@code getAndSetThreadStatsTag} on the same thread-local.
 */
@Implements(TrafficStats.class)
public class ShadowSimTrafficStats extends ShadowTrafficStats {
  @Resetter
  public static void reset() {
    TrafficCounters.reset();
  }

  @Implementation
  protected static int getAndSetThreadStatsTag(int tag) {
    int old = getThreadStatsTag();
    setThreadStatsTag(tag);
    return old;
  }

  private static long orCounter(long robo, long actual) {
    return robo != TrafficStats.UNSUPPORTED ? robo : actual;
  }

  @Implementation
  protected static long getTotalRxBytes() {
    return orCounter(ShadowTrafficStats.getTotalRxBytes(), TrafficCounters.totalRxBytes.get());
  }

  @Implementation
  protected static long getTotalTxBytes() {
    return orCounter(ShadowTrafficStats.getTotalTxBytes(), TrafficCounters.totalTxBytes.get());
  }

  @Implementation
  protected static long getTotalRxPackets() {
    return orCounter(ShadowTrafficStats.getTotalRxPackets(), TrafficCounters.totalRxPackets.get());
  }

  @Implementation
  protected static long getTotalTxPackets() {
    return orCounter(ShadowTrafficStats.getTotalTxPackets(), TrafficCounters.totalTxPackets.get());
  }

  @Implementation
  protected static long getMobileRxBytes() {
    return orCounter(ShadowTrafficStats.getMobileRxBytes(), TrafficCounters.mobileRxBytes.get());
  }

  @Implementation
  protected static long getMobileTxBytes() {
    return orCounter(ShadowTrafficStats.getMobileTxBytes(), TrafficCounters.mobileTxBytes.get());
  }

  @Implementation
  protected static long getMobileRxPackets() {
    return orCounter(ShadowTrafficStats.getMobileRxPackets(), TrafficCounters.mobileRxPackets.get());
  }

  @Implementation
  protected static long getMobileTxPackets() {
    return orCounter(ShadowTrafficStats.getMobileTxPackets(), TrafficCounters.mobileTxPackets.get());
  }

  @Implementation
  protected static long getMobileTcpRxPackets() {
    return TrafficCounters.mobileRxPackets.get();
  }

  @Implementation
  protected static long getMobileTcpTxPackets() {
    return TrafficCounters.mobileTxPackets.get();
  }

  @Implementation
  protected static long getLoopbackRxBytes() {
    return TrafficCounters.loopbackRxBytes.get();
  }

  @Implementation
  protected static long getLoopbackTxBytes() {
    return TrafficCounters.loopbackTxBytes.get();
  }

  @Implementation
  protected static long getLoopbackRxPackets() {
    return TrafficCounters.loopbackRxPackets.get();
  }

  @Implementation
  protected static long getLoopbackTxPackets() {
    return TrafficCounters.loopbackTxPackets.get();
  }

  @Implementation
  protected static long getUidRxBytes(int uid) {
    return uid == android.os.Process.myUid() ? TrafficCounters.totalRxBytes.get() : 0L;
  }

  @Implementation
  protected static long getUidTxBytes(int uid) {
    return uid == android.os.Process.myUid() ? TrafficCounters.totalTxBytes.get() : 0L;
  }

  @Implementation
  protected static long getUidRxPackets(int uid) {
    return uid == android.os.Process.myUid() ? TrafficCounters.totalRxPackets.get() : 0L;
  }

  @Implementation
  protected static long getUidTxPackets(int uid) {
    return uid == android.os.Process.myUid() ? TrafficCounters.totalTxPackets.get() : 0L;
  }

  @Implementation
  protected static long getUidTcpRxBytes(int uid) {
    return getUidRxBytes(uid);
  }

  @Implementation
  protected static long getUidTcpTxBytes(int uid) {
    return getUidTxBytes(uid);
  }

  @Implementation
  protected static long getUidUdpRxBytes(int uid) {
    return 0L;
  }

  @Implementation
  protected static long getUidUdpTxBytes(int uid) {
    return 0L;
  }

  @Implementation
  protected static long getUidUdpRxPackets(int uid) {
    return 0L;
  }

  @Implementation
  protected static long getUidUdpTxPackets(int uid) {
    return 0L;
  }

  private static boolean isMobileIface(String iface) {
    return iface != null && (iface.startsWith("rmnet") || iface.startsWith("ccmni") || iface.startsWith("wwan"));
  }

  @Implementation
  protected static long getRxBytes(String iface) {
    if ("lo".equals(iface)) return TrafficCounters.loopbackRxBytes.get();
    return isMobileIface(iface) ? TrafficCounters.mobileRxBytes.get() : TrafficCounters.totalRxBytes.get();
  }

  @Implementation
  protected static long getTxBytes(String iface) {
    if ("lo".equals(iface)) return TrafficCounters.loopbackTxBytes.get();
    return isMobileIface(iface) ? TrafficCounters.mobileTxBytes.get() : TrafficCounters.totalTxBytes.get();
  }

  @Implementation
  protected static long getRxPackets(String iface) {
    if ("lo".equals(iface)) return TrafficCounters.loopbackRxPackets.get();
    return isMobileIface(iface) ? TrafficCounters.mobileRxPackets.get() : TrafficCounters.totalRxPackets.get();
  }

  @Implementation
  protected static long getTxPackets(String iface) {
    if ("lo".equals(iface)) return TrafficCounters.loopbackTxPackets.get();
    return isMobileIface(iface) ? TrafficCounters.mobileTxPackets.get() : TrafficCounters.totalTxPackets.get();
  }
}
