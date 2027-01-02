package dev.apksim.art;

import dev.apksim.net.TrafficProfile;
import java.io.*;
import java.net.*;
import java.util.Objects;

/** Per-connection delay and pacing on the caller's network thread. A write followed by a
 * read costs a round trip, even if the application reads that reply one byte at a time. */
final class Traffic {
  interface Delay { void sleep(long ms) throws InterruptedException; }
  private final Vm vm;
  private final Delay delay;
  private boolean connected;
  private volatile boolean pending = true;
  private final Meter down = new Meter(), up = new Meter();

  Traffic(Vm vm) {
    this.vm = vm;
    delay = vm.state(Delay.class, ignored -> Thread::sleep);
  }

  private void waitFor(long ms, int timeout) throws IOException {
    boolean expires = timeout > 0 && ms >= timeout;
    try {
      if (ms > 0) delay.sleep(expires ? timeout : ms);
    } catch (InterruptedException e) {
      Thread.currentThread().interrupt();
      throw new InterruptedIOException("network delay interrupted");
    }
    if (!Connectivity.online(vm)) throw new SocketException("network unavailable");
    if (expires) throw new SocketTimeoutException("timed out after " + timeout + "ms");
  }

  synchronized int connect(int timeout) throws IOException {
    if (connected) return timeout;
    TrafficProfile p = Connectivity.profile(vm);
    if (p.refuse()) {
      waitFor(timeout > 0 ? Math.min(timeout, 10000) : 10000, 0);
      throw new SocketTimeoutException("failed to connect");
    }
    int ms = p.rtt();
    waitFor(ms, timeout);
    connected = true;
    return timeout == 0 ? 0 : timeout - ms;
  }

  synchronized void reply(int timeout) throws IOException {
    if (!pending) return;
    TrafficProfile p = Connectivity.profile(vm);
    waitFor(p.rtt(), timeout);
    if (p.reset()) throw new SocketException("Connection reset");
    pending = false;
  }

  /** Carry fractions forward. A sequence of single-byte writes must pay for every byte. */
  private final class Meter {
    private int rate;
    private long fraction;
    void pace(int count, boolean download, int timeout) throws IOException {
      int kbps = Connectivity.profile(vm).rate(download);
      if (rate != kbps) { fraction = 0; rate = kbps; }
      if (rate == 0 || count <= 0) return;
      long bits = count * 8L + fraction;
      fraction = bits % rate;
      waitFor(bits / rate, timeout);
    }
  }

  // Limit one chunk to about 50 ms. Recheck the rate and radio state throughout a long transfer.
  private int slice(int n, boolean download) {
    int kbps = Connectivity.profile(vm).rate(download);
    return kbps == 0 ? n : (int) Math.min(n, Math.min(8192, kbps * 50L / 8));
  }

  InputStream input(InputStream in, int timeout) {
    return new InputStream() {
      @Override public int read() throws IOException {
        reply(timeout);
        int b = in.read();
        if (b != -1) down.pace(1, true, timeout);
        return b;
      }
      @Override public int read(byte[] data, int off, int len) throws IOException {
        Objects.checkFromIndexSize(off, len, data.length);
        if (len == 0) return 0;
        reply(timeout);
        int count = in.read(data, off, slice(len, true));
        down.pace(count, true, timeout);
        return count;
      }
      @Override public int available() throws IOException { return in.available(); }
      @Override public void close() throws IOException { in.close(); }
    };
  }

  OutputStream output(OutputStream out) {
    return new OutputStream() {
      @Override public void write(int value) throws IOException {
        up.pace(1, false, 0);
        pending = true;
        out.write(value);
      }
      @Override public void write(byte[] data, int off, int len) throws IOException {
        Objects.checkFromIndexSize(off, len, data.length);
        while (len > 0) {
          int n = slice(len, false);
          up.pace(n, false, 0);
          pending = true;
          out.write(data, off, n);
          off += n;
          len -= n;
        }
      }
      @Override public void flush() throws IOException { out.flush(); }
      @Override public void close() throws IOException { out.close(); }
    };
  }
}
