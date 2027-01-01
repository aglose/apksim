package android.util;

import java.io.FilterInputStream;
import java.io.IOException;
import java.io.InputStream;

/** Decodes the Base64 it reads. */
public class Base64InputStream extends FilterInputStream {
  private final int flags;
  private byte[] ready = new byte[0];
  private int at;
  private boolean end;

  public Base64InputStream(InputStream in, int flags) { super(in); this.flags = flags; }

  private boolean fill() throws IOException {
    while (at == ready.length) {
      if (end) return false;
      byte[] raw = new byte[2048];
      int n = 0;
      while (n < raw.length) {
        int b = in.read();
        if (b < 0) { end = true; break; }
        if (b != '\n' && b != '\r' && b != ' ' && b != '\t') raw[n++] = (byte) b;
      }
      try { ready = Base64.decode(raw, 0, n, flags); }
      catch (IllegalArgumentException e) { throw new Base64DataException("bad base-64"); }
      at = 0;
    }
    return true;
  }
  @Override public int read() throws IOException { return fill() ? ready[at++] & 255 : -1; }
  @Override public int read(byte[] b, int off, int len) throws IOException {
    if (len == 0) return 0;
    if (!fill()) return -1;
    int n = Math.min(len, ready.length - at);
    System.arraycopy(ready, at, b, off, n);
    at += n;
    return n;
  }
  @Override public long skip(long n) throws IOException {
    long done = 0;
    while (done < n && fill()) { int step = (int) Math.min(n - done, ready.length - at); at += step; done += step; }
    return done;
  }
  @Override public int available() { return ready.length - at; }
  @Override public boolean markSupported() { return false; }
  @Override public void mark(int limit) { throw new UnsupportedOperationException(); }
  @Override public void reset() { throw new UnsupportedOperationException(); }
  @Override public void close() throws IOException { if ((flags & Base64.NO_CLOSE) == 0) in.close(); ready = new byte[0]; at = 0; end = true; }
}
