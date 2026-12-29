package dev.apksim.art;

import java.io.*;
import java.net.HttpURLConnection;
import java.net.InetAddress;
import java.net.Socket;

/** TrafficStats for a single guest. Measure the streams handed to app code, outside TLS,
 * shaping and replay, so wrapping a socket never records both ciphertext and plaintext. */
final class NetworkUsage {
  private static final class Counts {
    long rx, tx, rxPackets, txPackets;

    void add(boolean send, long n) {
      // Same TCP payload estimate as the default runtime's TrafficCounters.
      long packets = 1 + (n - 1) / 1460;
      if (send) { tx += n; txPackets += packets; }
      else { rx += n; rxPackets += packets; }
    }
  }

  private final Counts total = new Counts(), loopback = new Counts(), mobile = new Counts(), wifi = new Counts();
  private static NetworkUsage of(Vm vm) { return vm.state(NetworkUsage.class, ignored -> new NetworkUsage()); }

  private synchronized void add(Counts link, boolean send, long n) {
    if (n <= 0) return;
    total.add(send, n);
    link.add(send, n);
  }

  private Counts device(String iface) {
    if ("lo".equals(iface)) return loopback;
    if ("wlan0".equals(iface)) return wifi;
    if (iface != null && (iface.startsWith("rmnet") || iface.startsWith("ccmni") || iface.startsWith("wwan"))) return mobile;
    return null;
  }

  static Object query(Vm vm, String name, Object[] args) {
    NetworkUsage state = of(vm);
    Counts c;
    switch (name) {
      case "getMobileRxBytes", "getMobileTxBytes", "getMobileRxPackets", "getMobileTxPackets",
          "getMobileTcpRxPackets", "getMobileTcpTxPackets" -> c = state.mobile;
      case "getLoopbackRxBytes", "getLoopbackTxBytes", "getLoopbackRxPackets", "getLoopbackTxPackets" -> c = state.loopback;
      case "getTotalRxBytes", "getTotalTxBytes", "getTotalRxPackets", "getTotalTxPackets" -> c = state.total;
      case "getUidRxBytes", "getUidTxBytes", "getUidRxPackets", "getUidTxPackets", "getUidTcpRxBytes", "getUidTcpTxBytes",
          "getUidTcpRxSegments", "getUidTcpTxSegments" -> c = (int) args[0] == Processes.uid(vm) ? state.total : null;
      case "getRxBytes", "getTxBytes", "getRxPackets", "getTxPackets" -> c = state.device((String) args[0]);
      default -> { return Platform.MISSING; }
    }
    if (c == null) return 0L; // No other app or interface has traffic in this guest.
    synchronized (state) {
      boolean send = name.contains("Tx");
      if (name.endsWith("Bytes")) return send ? c.tx : c.rx;
      return send ? c.txPackets : c.rxPackets;
    }
  }

  static Object stream(Vm vm, Object endpoint, Object value) {
    if (!(value instanceof InputStream || value instanceof OutputStream)) return value;
    // A custom URL handler can hand back an app-defined connection or an already metered stream.
    if (endpoint instanceof HostPeer || value instanceof Received || value instanceof Sent) return value;
    boolean local;
    if (endpoint instanceof Socket socket) {
      InetAddress peer = socket.getInetAddress();
      local = peer != null && peer.isLoopbackAddress();
    } else if (endpoint instanceof HttpURLConnection http) {
      // Never resolve a host for accounting, even when serving a HAR.
      String host = http.getURL().getHost();
      local = "localhost".equalsIgnoreCase(host) || "[::1]".equals(host) || "[0:0:0:0:0:0:0:1]".equals(host)
          || host != null && host.matches("127(\\.[0-9]{1,3}){3}");
    } else return value;
    NetworkUsage state = of(vm);
    // Switching the default transport disconnects the tracked sockets and URL connections.
    Counts link = local ? state.loopback : Connectivity.radios(vm).transport() == 0 ? state.mobile : state.wifi;
    return value instanceof InputStream in ? state.new Received(in, link) : state.new Sent((OutputStream) value, link);
  }

  private final class Received extends FilterInputStream {
    private final Counts link;
    private long position, mark, furthest;
    Received(InputStream in, Counts link) { super(in); this.link = link; }

    // Replay bodies may be seekable. Rereading a mark costs no additional network traffic.
    @Override public synchronized void mark(int limit) { in.mark(limit); mark = position; }
    @Override public synchronized void reset() throws IOException { in.reset(); position = mark; }
    private synchronized void received(long n) {
      if (n <= 0) return;
      position += n;
      if (position > furthest) {
        add(link, false, position - furthest);
        furthest = position;
      }
    }

    @Override public int read() throws IOException {
      int b = in.read();
      if (b >= 0) received(1);
      return b;
    }
    @Override public int read(byte[] b, int off, int len) throws IOException {
      int n = in.read(b, off, len);
      received(n);
      return n;
    }
    @Override public long skip(long bytes) throws IOException {
      long n = in.skip(bytes);
      received(n);
      return n;
    }
  }

  private final class Sent extends FilterOutputStream {
    private final Counts link;
    Sent(OutputStream out, Counts link) { super(out); this.link = link; }
    @Override public void write(int b) throws IOException {
      out.write(b);
      add(link, true, 1);
    }
    @Override public void write(byte[] b, int off, int len) throws IOException {
      out.write(b, off, len);
      add(link, true, len);
    }
    @Override public void close() throws IOException { out.close(); }
  }
}
