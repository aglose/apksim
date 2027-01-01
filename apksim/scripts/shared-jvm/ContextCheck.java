package check;

import android.app.Activity;
import android.app.Application;
import android.content.Context;
import android.content.res.Configuration;
import android.widget.TextView;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.util.List;
import java.util.Locale;
import java.util.Objects;

/** Use both live contexts in the same callback, including the stopped screen. */
final class ContextCheck {
  private static void equal(Object expected, Object actual) {
    if (!Objects.equals(expected, actual)) throw new AssertionError("expected " + expected + ", got " + actual);
  }

  private static void write(Context c, String name) throws Exception {
    try (var stream = c.openFileOutput("marker", Context.MODE_PRIVATE)) {
      stream.write(name.getBytes(StandardCharsets.UTF_8));
    }
    if (!c.getSharedPreferences("pair", 0).edit().putString("marker", name).commit()) {
      throw new AssertionError("preference write failed");
    }
  }

  private static int verify(Activity a, Application app, String name) throws Exception {
    String pkg = "dev.apksim." + name + "fixture";
    equal(app, a.getApplication());
    equal(pkg, a.getComponentName().getPackageName());
    int id = app.getResources().getIdentifier("pair_marker", "string", pkg);
    for (Context c : List.of(app, app.getBaseContext(), a, a.getBaseContext(), a.getWindow().getDecorView().getContext())) {
      equal(pkg, c.getPackageName());
      equal(pkg, c.getOpPackageName());
      equal(pkg, c.getApplicationInfo().packageName);
      equal(app, c.getApplicationContext());
      equal(app.getClassLoader(), c.getClassLoader());
      equal(a.getClass(), c.getClassLoader().loadClass(a.getClass().getName()));
      equal(pkg, c.getResources().getResourcePackageName(id));
      equal(name, c.getString(id));
      try (var in = c.getAssets().open("marker.txt")) {
        equal(name, new String(in.readAllBytes(), StandardCharsets.UTF_8));
      }
      try (var in = c.openFileInput("marker")) {
        equal(name, new String(in.readAllBytes(), StandardCharsets.UTF_8));
      }
      equal(name, c.getSharedPreferences("pair", 0).getString("marker", null));
    }
    Configuration french = new Configuration();
    french.setLocale(Locale.FRENCH);
    Context translated = a.createConfigurationContext(french);
    equal(pkg, translated.getPackageName());
    equal(app, translated.getApplicationContext());
    equal(app.getClassLoader(), translated.getClassLoader());
    equal(name + "-fr", translated.getString(id));
    equal(name, a.getString(id));
    int layout = a.getResources().getIdentifier("pair_label", "layout", pkg);
    TextView label = (TextView) a.getLayoutInflater().inflate(layout, null);
    equal(name, label.getText().toString());
    equal(pkg, label.getContext().getPackageName());
    return id;
  }

  private static void checkLabel(Activity a, Application app, String pkg) {
    equal(app, a.getApplication());
    equal(app, a.getApplicationContext());
    equal(pkg, a.getPackageName());
    int label = app.getApplicationInfo().labelRes;
    equal(pkg, a.getResources().getResourcePackageName(label));
    equal(app.getString(label), a.getString(label));
  }

  // A redundant cached control must be gone by the time the other screen has drawn.
  private static void checkSurface(Activity stopped) throws Exception {
    var root = stopped.getWindow().getDecorView().getViewRootImpl();
    if (root != null && root.getSurfaceControl().isValid()
        && FixturePair.field(android.view.ViewRootImpl.class, "mCachedSurfaceControl", root) != null) {
      throw new AssertionError("hidden root kept a redundant surface control");
    }
  }

  static void check(Activity keyboard, Application primary, Activity focus, Application guest, boolean initialize)
      throws Exception {
    if (primary == guest || primary.getResources() == guest.getResources() || primary.getAssets() == guest.getAssets()
        || primary.getClassLoader() == guest.getClassLoader()
        || Files.isSameFile(primary.getFilesDir().toPath(), guest.getFilesDir().toPath())
        || Files.isSameFile(primary.getCacheDir().toPath(), guest.getCacheDir().toPath())) {
      throw new AssertionError("shared package state");
    }
    checkSurface(keyboard.isResumed() ? focus : keyboard);
    if (primary.getPackageName().equals("dev.apksim.composeapp")) {
      checkLabel(keyboard, primary, "dev.apksim.composeapp");
      checkLabel(focus, guest, "com.google.android.deskclock");
      System.err.println("[pair] independent labels active=" + (keyboard.isResumed() ? primary : guest).getPackageName());
      return;
    }
    if (initialize) {
      write(keyboard, "keyboard");
      write(focus, "focus");
    }
    int id = verify(keyboard, primary, "keyboard");
    equal(id, verify(focus, guest, "focus"));
    System.err.printf("[pair] independent contexts id=0x%08x active=%s%n", id,
        keyboard.isResumed() ? keyboard.getPackageName() : focus.getPackageName());
  }
}
