package android.os;

import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.util.Objects;

/** Bytes in memory that are used like a file. */
public class MemoryFile {
  private byte[] bytes;
  private final int length;
  private boolean purging;

  public MemoryFile(String name, int length) throws IOException { bytes = new byte[length]; this.length = length; }
  private byte[] open() throws IOException { if (bytes == null) throw new IOException("Can't read or write a closed file"); return bytes; }
  public void close() { bytes = null; }
  public int length() { return length; }
  public boolean isPurgingAllowed() { return purging; }
  public synchronized boolean allowPurging(boolean allowPurging) throws IOException { boolean before = purging; purging = allowPurging; return before; }
  public int readBytes(byte[] buffer, int srcOffset, int destOffset, int count) throws IOException {
    Objects.checkFromIndexSize(srcOffset, count, length);
    System.arraycopy(open(), srcOffset, buffer, destOffset, count);
    return count;
  }
  public void writeBytes(byte[] buffer, int srcOffset, int destOffset, int count) throws IOException {
    Objects.checkFromIndexSize(destOffset, count, length);
    System.arraycopy(buffer, srcOffset, open(), destOffset, count);
  }
  public InputStream getInputStream() {
    return new InputStream() {
      int at, mark;
      @Override public int available() { return at >= length ? 0 : length - at; }
      @Override public boolean markSupported() { return true; }
      @Override public void mark(int readlimit) { mark = at; }
      @Override public void reset() { at = mark; }
      @Override public int read() throws IOException { return at >= length ? -1 : open()[at++] & 255; }
      @Override public int read(byte[] b, int off, int len) throws IOException {
        int n = Math.min(len, available());
        if (n < 1) return -1;
        readBytes(b, at, off, n);
        at += n;
        return n;
      }
      @Override public long skip(long n) { int step = (int) Math.max(0, Math.min(n, available())); at += step; return step; }
    };
  }
  public OutputStream getOutputStream() {
    return new OutputStream() {
      int at;
      @Override public void write(int b) throws IOException { write(new byte[]{(byte) b}, 0, 1); }
      @Override public void write(byte[] b, int off, int len) throws IOException { writeBytes(b, off, at, len); at += len; }
    };
  }
}
