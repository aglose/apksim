package android.os;

/** A gate that threads wait at until it is opened. */
public class ConditionVariable {
  private volatile boolean open;
  public ConditionVariable() {}
  public ConditionVariable(boolean state) { open = state; }
  public synchronized void open() { open = true; notifyAll(); }
  public synchronized void close() { open = false; }
  public synchronized void block() {
    while (!open) try { wait(); } catch (InterruptedException e) { /* waits on, as documented */ }
  }
  public synchronized boolean block(long timeoutMs) {
    if (timeoutMs == 0) { block(); return true; }
    long end = SystemClock.elapsedRealtime() + timeoutMs;
    for (long left = timeoutMs; !open && left > 0; left = end - SystemClock.elapsedRealtime()) try { wait(left); } catch (InterruptedException e) { /* waits on */ }
    return open;
  }
}
