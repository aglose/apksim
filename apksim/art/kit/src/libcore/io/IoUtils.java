package libcore.io;

import android.system.ErrnoException;
import android.system.Os;
import java.io.Closeable;
import java.io.FileDescriptor;
import java.io.IOException;
import java.net.Socket;

/** Minimal libcore.io.IoUtils matching Android's quiet descriptor and stream closers. */
public final class IoUtils {
  private IoUtils() {}

  public static void closeQuietly(AutoCloseable closeable) {
    if (closeable != null) {
      try { closeable.close(); }
      catch (RuntimeException rethrown) { throw rethrown; }
      catch (Exception ignored) {}
    }
  }

  public static void closeQuietly(FileDescriptor fd) {
    if (fd != null) {
      try { Os.close(fd); }
      catch (ErrnoException ignored) {}
    }
  }

  public static void closeQuietly(Socket socket) {
    if (socket != null) {
      try { socket.close(); }
      catch (Exception ignored) {}
    }
  }

  public static void close(FileDescriptor fd) throws IOException {
    if (fd != null && fd.valid()) {
      try { Os.close(fd); }
      catch (ErrnoException e) { throw e.rethrowAsIOException(); }
    }
  }
}
