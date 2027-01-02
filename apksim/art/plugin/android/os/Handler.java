package android.os;

import java.util.Objects;

public class Handler {
  private final Looper looper;
  public Handler(Looper looper) { this.looper = Objects.requireNonNull(looper); }
  public Looper getLooper() { return looper; }
  public final boolean post(Runnable action) { Looper.host.post(action); return true; }
}
