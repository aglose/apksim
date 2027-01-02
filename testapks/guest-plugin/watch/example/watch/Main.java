package example.watch;

import android.app.Activity;
import android.app.Application;
import android.content.Context;
import android.os.Handler;
import android.os.Looper;
import android.view.View;
import example.vendor.wear.PushManager;

/** Says what the manager answers, or that there is none. */
public final class Main extends Activity {
  /** Has the plugin's class from the start, as a device's shared library. */
  public static final class App extends Application {
    @Override protected void attachBaseContext(Context base) {
      super.attachBaseContext(base);
      if (!PushManager.class.getName().endsWith("PushManager")) throw new AssertionError();
    }
  }

  @Override protected void onResume() {
    super.onResume();
    setContentView(new View(this));
    new Handler(Looper.getMainLooper()).postDelayed(this::ask, 500);
  }

  private void ask() {
    try {
      PushManager manager = (PushManager) Class.forName("com.google.wear.Sdk")
          .getMethod("getWearManager", Context.class, Class.class).invoke(null, this, PushManager.class);
      String said = manager == null ? "no manager" : manager.push("a face");
      try {
        if (manager != null) manager.push("");
      } catch (PushManager.Refused e) {
        said += ", then " + e.getMessage();
      }
      System.err.println("watch: " + said);
    } catch (ReflectiveOperationException | LinkageError e) {
      System.err.println("watch: no class, " + e);
    }
  }
}
