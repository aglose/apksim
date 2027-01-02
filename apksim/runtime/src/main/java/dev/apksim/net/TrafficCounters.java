package dev.apksim.net;

import java.util.concurrent.atomic.AtomicLong;

/**
 * Process-wide network byte and packet counters fed by {@link Net#inputStream} and {@link Net#outputStream} and read
 * by {@code ShadowSimTrafficStats}. Pure JDK so it has no Android dependency and zero cost when no sockets are used.
 */
public final class TrafficCounters {
  public static final AtomicLong totalRxBytes = new AtomicLong();
  public static final AtomicLong totalTxBytes = new AtomicLong();
  public static final AtomicLong totalRxPackets = new AtomicLong();
  public static final AtomicLong totalTxPackets = new AtomicLong();

  public static final AtomicLong mobileRxBytes = new AtomicLong();
  public static final AtomicLong mobileTxBytes = new AtomicLong();
  public static final AtomicLong mobileRxPackets = new AtomicLong();
  public static final AtomicLong mobileTxPackets = new AtomicLong();

  public static final AtomicLong loopbackRxBytes = new AtomicLong();
  public static final AtomicLong loopbackTxBytes = new AtomicLong();
  public static final AtomicLong loopbackRxPackets = new AtomicLong();
  public static final AtomicLong loopbackTxPackets = new AtomicLong();

  /** True when the simulated default network is cellular (Wi-Fi off, mobile data on). */
  public static volatile boolean mobile;

  private TrafficCounters() {}

  public static void record(boolean out, long bytes, boolean loopback) {
    if (bytes <= 0) return;
    long packets = (bytes + 1459L) / 1460L;
    if (out) {
      totalTxBytes.addAndGet(bytes);
      totalTxPackets.addAndGet(packets);
      if (loopback) {
        loopbackTxBytes.addAndGet(bytes);
        loopbackTxPackets.addAndGet(packets);
      } else if (mobile) {
        mobileTxBytes.addAndGet(bytes);
        mobileTxPackets.addAndGet(packets);
      }
    } else {
      totalRxBytes.addAndGet(bytes);
      totalRxPackets.addAndGet(packets);
      if (loopback) {
        loopbackRxBytes.addAndGet(bytes);
        loopbackRxPackets.addAndGet(packets);
      } else if (mobile) {
        mobileRxBytes.addAndGet(bytes);
        mobileRxPackets.addAndGet(packets);
      }
    }
  }

  public static void reset() {
    totalRxBytes.set(0);
    totalTxBytes.set(0);
    totalRxPackets.set(0);
    totalTxPackets.set(0);
    mobileRxBytes.set(0);
    mobileTxBytes.set(0);
    mobileRxPackets.set(0);
    mobileTxPackets.set(0);
    loopbackRxBytes.set(0);
    loopbackTxBytes.set(0);
    loopbackRxPackets.set(0);
    loopbackTxPackets.set(0);
    mobile = false;
  }
}
