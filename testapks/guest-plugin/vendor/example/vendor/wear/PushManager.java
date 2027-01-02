package example.vendor.wear;

import android.content.Context;
import java.util.function.Function;

/** A manager of a watch's own SDK, as an app calls it: the plugin shares this package, and the app's APK has no such class. */
public final class PushManager {
  /** Thrown to the app, which catches it by name. */
  public static final class Refused extends RuntimeException {
    public Refused(String why) { super(why); }
  }

  private final Context context;
  private final Function<String, String> service;

  public PushManager(Context context, Function<String, String> service) {
    this.context = context;
    this.service = service;
  }

  public String push(String face) {
    if (face.isEmpty()) throw new Refused("no face");
    return context.getPackageName() + ", " + service.apply(face);
  }
}
