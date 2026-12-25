package org.robolectric.shadows;

import android.app.ActivityThread;
import android.content.Intent;
import org.robolectric.RuntimeEnvironment;
import org.robolectric.shadow.api.Shadow;

/** Read the fragment target when taking the start, before a nested start can replace it. */
public final class ApksimResults {
  private ApksimResults() {}

  public static String target(Intent intent) {
    ActivityThread thread = (ActivityThread) RuntimeEnvironment.getActivityThread();
    ShadowInstrumentation instrumentation = Shadow.extract(thread.getInstrumentation());
    return instrumentation.getTargetAndRequestCodeForIntent(intent).target;
  }
}
