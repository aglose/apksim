package android.util;

import java.io.FilterOutputStream;
import java.io.IOException;
import java.io.OutputStream;

/** Encodes what is written to it as Base64. */
public class Base64OutputStream extends FilterOutputStream {
  private final int flags;
  private final byte[] group = new byte[57 * 64]; // 57 bytes make a line of 76 characters, and this holds what does not fill its lines yet
  private int held;
  private boolean closed;

  public Base64OutputStream(OutputStream out, int flags) { super(out); this.flags = flags; }

  @Override public void write(int b) throws IOException { write(new byte[]{(byte) b}, 0, 1); }
  @Override public void write(byte[] b, int off, int len) throws IOException {
    if (len < 0 || off < 0 || off > b.length - len) throw new ArrayIndexOutOfBoundsException();
    while (len > 0) {
      group[held++] = b[off++];
      len--;
      if (held == group.length) pass(false);
    }
  }
  private void pass(boolean last) throws IOException {
    if (held == 0) return;
    out.write(Base64.encode(group, 0, held, last ? flags : flags & ~Base64.NO_PADDING));
    held = 0;
  }

  @Override public void close() throws IOException {
    if (closed) return;
    closed = true;
    IOException thrown = null;
    try { pass(true); } catch (IOException e) { thrown = e; }
    try { if ((flags & Base64.NO_CLOSE) == 0) out.close(); else out.flush(); } catch (IOException e) { if (thrown == null) thrown = e; }
    if (thrown != null) throw thrown;
  }
}
