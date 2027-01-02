package dev.apksim.plugin;

import android.app.Activity;
import android.content.Intent;

/** Stands in for an activity of another app, as a sign-in or payment screen is. */
@FunctionalInterface
public interface ActivityHandler {
  /**
   * The app started INTENT. On the main thread, once the call that started it is over. FROM is the activity that did, as it is by
   * then if it was recreated, the one it forwards the result to with FLAG_ACTIVITY_FORWARD_RESULT, or null when that isn't known. A dialog of the plugin's can go
   * over it unless it is finishing or destroyed, as one that called finish() after the start is. Anything thrown here is logged and answered as cancelled.
   */
  void onStart(Activity from, Intent intent, Result result);

  /** Where the answer goes. A start without a result has one too, which leads nowhere, and so does one in a new
   * task (FLAG_ACTIVITY_NEW_TASK), whose request is cancelled at once, as on a device. */
  @FunctionalInterface
  interface Result {
    /** Activity.RESULT_OK, RESULT_CANCELED or a code of the activity's, and its data or null. From any thread, now or later. The first call counts. */
    void set(int code, Intent data);
  }
}
