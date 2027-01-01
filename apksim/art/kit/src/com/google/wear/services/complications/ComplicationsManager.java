package com.google.wear.services.complications;

import android.os.OutcomeReceiver;
import java.util.List;
import java.util.concurrent.Executor;

/**
 * The part of wear-sdk through which an app updates its own complications, which androidx's
 * ComplicationDataSourceUpdateRequester uses from Android 16. apksim's `complication` command is the watch face behind it.
 */
public final class ComplicationsManager {
  /** The one the command holds. */
  private static volatile Host host;

  /** Not of the Wear SDK: who shows the complications. */
  public interface Host {
    void active(Executor executor, OutcomeReceiver<List<ActiveComplicationConfig>, Throwable> receiver);
    void update(int id, ComplicationData data, Executor executor, OutcomeReceiver<Void, Throwable> receiver);
  }

  public static final ComplicationsManager INSTANCE = new ComplicationsManager();

  private ComplicationsManager() {}

  /** Not of the Wear SDK. */
  public static void setHost(Host h) {
    host = h;
  }

  public void getActiveComplicationConfigsAsync(
      Executor executor, OutcomeReceiver<List<ActiveComplicationConfig>, Throwable> receiver) {
    Host h = host;
    if (h == null) executor.execute(() -> receiver.onResult(List.of()));
    else h.active(executor, receiver);
  }

  public void updateComplication(int id, ComplicationData data, Executor executor, OutcomeReceiver<Void, Throwable> receiver) {
    Host h = host;
    if (h == null) executor.execute(() -> receiver.onError(notActive(id)));
    else h.update(id, data, executor, receiver);
  }

  /** Not of the Wear SDK. */
  public static Exception notActive(int id) {
    return new IllegalArgumentException("complication " + id + " is not active");
  }
}
