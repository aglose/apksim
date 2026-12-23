package sun.nio;

/**
 * The JDK's own interface (java.base, not exported), declared here because {@code javac --release} hides it. Compiled
 * against only: the launcher exports the package, and dev.apksim.MappedClass does without it where nobody has.
 */
public interface ByteBuffered {
  java.nio.ByteBuffer getByteBuffer() throws java.io.IOException;
}
