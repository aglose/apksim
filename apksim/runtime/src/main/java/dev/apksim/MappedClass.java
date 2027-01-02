package dev.apksim;

import java.io.InputStream;
import java.nio.ByteBuffer;

/**
 * A class file read straight from the class cache's mapped pack. The JDK's loader asks a class's stream whether it is
 * {@code sun.nio.ByteBuffered} and then defines the class from its buffer: nothing is copied to the Java heap. Copied (out
 * of the pack, then by the JDK), the classes a launch loads ahead filled a small young generation several times over
 * while the framework started, each time a collection that stops every thread (docs/internals/launch.md).
 */
final class MappedClass {
  /**
   * Whether the JDK's interface can be used: the launcher passes --add-exports=java.base/sun.nio, a JVM started another
   * way may not. -Dapksim.mappedClasses=false copies as before (A/B; read as the JVM starts, a standby's too).
   */
  static final boolean ON = Boolean.parseBoolean(System.getProperty("apksim.mappedClasses", "true")) && usable();

  private MappedClass() {}

  private static boolean usable() {
    try {
      return new Stream(ByteBuffer.allocateDirect(0)).available() == 0;
    } catch (LinkageError e) {
      return false;
    }
  }

  /** The bytes from {@code b}'s position to its limit. */
  static InputStream stream(ByteBuffer b) {
    return new Stream(b);
  }

  static boolean is(InputStream in) {
    return ON && in instanceof Stream;
  }

  /** Read as any stream too: an app may open its own class files as resources. */
  private static final class Stream extends InputStream implements sun.nio.ByteBuffered {
    private final ByteBuffer b;

    Stream(ByteBuffer b) {
      this.b = b;
    }

    @Override
    public ByteBuffer getByteBuffer() {
      return b.slice();
    }

    @Override
    public synchronized int read() {
      return b.hasRemaining() ? b.get() & 0xff : -1;
    }

    @Override
    public synchronized int read(byte[] to, int off, int len) {
      java.util.Objects.checkFromIndexSize(off, len, to.length);
      if (len == 0) return 0;
      int n = Math.min(len, b.remaining());
      if (n == 0) return -1;
      b.get(to, off, n);
      return n;
    }

    @Override
    public synchronized long skip(long n) {
      int k = (int) Math.max(0, Math.min(n, b.remaining()));
      b.position(b.position() + k);
      return k;
    }

    @Override
    public synchronized int available() {
      return b.remaining();
    }
  }
}
