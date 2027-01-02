package android.util;

/** Warns about something that was opened and never closed, when its owner is finalized. */
public final class CloseGuard {
  private Throwable opened;
  public CloseGuard() {}
  public void open(String closeMethodName) {
    if (closeMethodName == null) throw new NullPointerException("closeMethodName == null");
    opened = new Throwable("Explicit termination method '" + closeMethodName + "' not called");
  }
  public void openWithCallSite(String closeMethodName, String callsite) { open(closeMethodName); }
  public void close() { opened = null; }
  // The device reports this to its StrictMode, which writes it to the log.
  public void warnIfOpen() {
    if (opened != null) Log.w("System", "A resource was acquired at attached stack trace but never released. See java.io.Closeable for information on avoiding resource leaks.", opened);
  }
}
