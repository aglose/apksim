package dev.apksim;

import java.io.FileDescriptor;
import java.io.IOException;

/** An open descriptor's file, for code outside this package (the media stand-ins open it again for themselves). */
public final class Descriptors {
  private Descriptors() {}

  /** The path of the file [fd] has open; IOException when it has none (closed, unlinked, a pipe). */
  public static String path(FileDescriptor fd) throws IOException {
    try {
      String p = RemoteFds.pathOf(fd);
      if (!java.nio.file.Files.isRegularFile(java.nio.file.Path.of(p))) throw new IOException("not a file: " + p);
      return p;
    } catch (ReflectiveOperationException e) {
      throw new IOException(e);
    }
  }
}
