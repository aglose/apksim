package android.os;

import java.io.FileDescriptor;
import java.io.FileInputStream;
import java.io.FileOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.util.concurrent.Executor;

/** Copies whole streams. */
public final class FileUtils {
  private FileUtils() {}
  public interface ProgressListener { void onProgress(long progress); }
  public static long copy(InputStream in, OutputStream out) throws IOException { return copy(in, out, null, null, null); }
  public static long copy(InputStream in, OutputStream out, CancellationSignal signal, Executor executor, ProgressListener listener) throws IOException {
    long done = 0, told = 0;
    byte[] buffer = new byte[8192];
    for (int n; (n = in.read(buffer)) != -1; ) {
      out.write(buffer, 0, n);
      done += n;
      if (done - told < 524288) continue;
      told = done;
      if (signal != null) signal.throwIfCanceled();
      tell(executor, listener, done);
    }
    tell(executor, listener, done);
    return done;
  }
  private static void tell(Executor executor, ProgressListener listener, long done) { if (executor != null && listener != null) executor.execute(() -> listener.onProgress(done)); }
  public static long copy(FileDescriptor in, FileDescriptor out) throws IOException { return copy(in, out, null, null, null); }
  public static long copy(FileDescriptor in, FileDescriptor out, CancellationSignal signal, Executor executor, ProgressListener listener) throws IOException {
    return copy(new FileInputStream(in), new FileOutputStream(out), signal, executor, listener);
  }
  public static void closeQuietly(AutoCloseable closeable) {
    if (closeable != null) try { closeable.close(); } catch (RuntimeException e) { throw e; } catch (Exception e) { /* quietly */ }
  }
  public static void closeQuietly(FileDescriptor fd) { if (fd != null && fd.valid()) closeQuietly(new FileInputStream(fd)); }
}
