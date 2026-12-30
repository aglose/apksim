package org.robolectric.shadows;

import android.app.ActivityThread;
import android.content.Intent;
import java.util.ArrayList;
import java.util.List;
import org.robolectric.RuntimeEnvironment;
import org.robolectric.shadow.api.Shadow;
import org.robolectric.util.ReflectionHelpers;

/** The starts an app asks for, as Robolectric notes them. */
public final class ApksimResults {
  private ApksimResults() {}

  /** A start, and the fragment that asked for its result, if one did: a later start of an equal intent takes its place there. */
  public record Start(ShadowActivity.IntentForResult start, String target) {}

  /**
   * Takes the starts asked for since the last call, the first one first: Robolectric's own getter gives the last one first.
   * It keeps each in two lists, one after the other: the intents, then the same with the request code (-1 for a plain
   * start). An app may start from any thread, so this reads the list written last: a start found in the first one alone
   * was taken for a plain one, and the app never heard of its result. Each is taken from the front, as another may be
   * added behind it meanwhile.
   */
  public static List<Start> started() {
    ShadowInstrumentation instrumentation = instrumentation();
    if (instrumentation.peekNextStartedActivityForResult() == null) return List.of();
    List<ShadowActivity.IntentForResult> asked = ReflectionHelpers.getField(instrumentation, "startedActivitiesForResults");
    List<Intent> plain = ReflectionHelpers.getField(instrumentation, "startedActivities");  // which nothing reads
    List<Start> starts = new ArrayList<>();
    while (!asked.isEmpty()) {
      ShadowActivity.IntentForResult s = asked.remove(0);
      plain.remove(0);
      starts.add(new Start(s, s.requestCode < 0 ? null : target(s.intent)));
    }
    return starts;
  }

  /** The fragment that asked, or null, also when the app has changed the intent since: Robolectric finds it by the intent. */
  public static String target(Intent intent) {
    try {
      return instrumentation().getTargetAndRequestCodeForIntent(intent).target;
    } catch (RuntimeException e) {
      return null;
    }
  }

  private static ShadowInstrumentation instrumentation() {
    ActivityThread thread = (ActivityThread) RuntimeEnvironment.getActivityThread();
    return Shadow.extract(thread.getInstrumentation());
  }
}
