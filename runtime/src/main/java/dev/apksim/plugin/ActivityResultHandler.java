package dev.apksim.plugin;

import android.app.Activity;
import android.content.Intent;

/**
 * Handles external {@code startActivityForResult} / {@code PendingIntent} resolution flows
 * (e.g. sign-in, billing sheet, location settings) when no activity in the app matches.
 */
@FunctionalInterface
public interface ActivityResultHandler {
  /** Callback to deliver the activity result back to the requesting activity. */
  @FunctionalInterface
  interface ResultCallback {
    void deliver(int resultCode, Intent data);
  }

  /**
   * Attempts to handle an external activity-for-result request.
   *
   * @return {@code true} if this handler claimed the request (and will invoke {@code callback}),
   *     {@code false} to pass to the next handler.
   */
  boolean handle(Activity requester, Intent intent, ResultCallback callback);
}
