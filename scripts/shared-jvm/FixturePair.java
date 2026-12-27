package check;

import android.app.Activity;
import android.app.Application;
import android.content.ComponentCallbacks2;
import android.content.res.Configuration;
import android.os.Handler;
import android.os.Looper;
import dev.apksim.plugin.ApksimPlugin;
import dev.apksim.plugin.PluginContext;
import java.lang.reflect.Field;
import java.lang.reflect.Method;
import java.util.Deque;
import java.util.List;

/**
 * Test-only two-screen experiment. Two Applications share a UID, main looper and renderer.
 * Never install this plugin for arbitrary APKs.
 * Keep access to Host internals here, out of the public service plugin API and normal launch path.
 */
@SuppressWarnings("deprecation")
public final class FixturePair implements ApksimPlugin, ComponentCallbacks2 {
  private String guestName;
  private Application app;
  private GuestPackage guestPackage;
  private Object parked;
  private boolean initialized;
  private Deque<Object> stack;
  private Method get;
  private Method state;
  private Handler main;
  private Object hostInstance;
  private Method command;
  private Field frames;

  @Override public void onInstall(PluginContext context) {
    app = context.application();
    guestName = switch (app.getPackageName()) {
      case "dev.apksim.keyboardfixture" -> "dev.apksim.focusfixture";
      case "dev.apksim.composeapp" -> "com.google.android.deskclock";
      default -> throw new IllegalArgumentException("unexpected primary APK");
    };
    app.registerComponentCallbacks(this);
  }

  static Class<?> runtime(String name) throws ClassNotFoundException {
    return ApksimPlugin.class.getClassLoader().loadClass(name);
  }

  static Method method(Class<?> type, String name, Class<?>... args) throws Exception {
    Method m = type.getDeclaredMethod(name, args);
    m.setAccessible(true);
    return m;
  }

  static Object field(Class<?> type, String name, Object receiver) throws Exception {
    Field f = type.getDeclaredField(name);
    f.setAccessible(true);
    return f.get(receiver);
  }

  @SuppressWarnings("unchecked")
  private void firstSwitch() throws Exception {
    Class<?> host = runtime("dev.apksim.Host");
    hostInstance = field(host, "current", null);
    stack = (Deque<Object>) field(host, "stack", hostInstance);
    if (Boolean.getBoolean("check.direct")) {
      main = Handler.createAsync(Looper.getMainLooper());
      command = method(host, "runOnMain", String[].class);
      frames = host.getDeclaredField("frames");
      frames.setAccessible(true);
    }
    state = method(host, "state", Activity.class);
    get = runtime("org.robolectric.android.controller.ActivityController").getMethod("get");
    checkStopped(stack.element());

    guestPackage = GuestPackage.open(app, guestName);
    Object guest = guestPackage.activity();
    method(host, "arrange", List.class, boolean.class).invoke(null, List.of(guest), true);
    Activity activity = (Activity) get.invoke(guest);
    if (activity.getApplication() != guestPackage.app) throw new AssertionError("unexpected Application");
    System.err.println("[pair] guest=" + activity.getClass().getName() + " context=" + activity.getPackageName());
    parked = guest;
  }

  private void checkStopped(Object controller) throws Exception {
    Activity a = (Activity) get.invoke(controller);
    if (a.isFinishing() || a.isDestroyed() || (int) state.invoke(null, a) != 0
        || a.getWindow().getDecorView().isShown()) throw new AssertionError("not stopped and hidden: " + a);
  }

  // Home only sets hiddenBy after onTrimMemory returns. Finish on the same looper, after
  // that transition, without waiting for the driver to poll stats and send Resume.
  private void resume(Object expected) {
    try {
      if (stack.size() != 1 || stack.peek() != expected) throw new AssertionError("root changed");
      long before = frames.getLong(hostInstance);
      Object result = command.invoke(null, (Object) new String[]{"resume"});
      if (!"ok".equals(result)) throw new AssertionError("resume failed: " + result);
      System.err.println("[pair] resume from " + before);
    } catch (Exception e) {
      throw new AssertionError("fixture resume failed", e);
    }
  }

  // DeviceControls.home delivers this synchronously after Host.arrange has stopped and hidden
  // the current root. Swap the two single-activity tasks before the next ordinary resume.
  @Override public void onTrimMemory(int level) {
    try {
      // The harness sends memory moderate outside the timed loop to inspect both contexts.
      if (level == TRIM_MEMORY_RUNNING_MODERATE && parked != null) {
        Activity top = (Activity) get.invoke(stack.element());
        Activity other = (Activity) get.invoke(parked);
        if (!top.isResumed()) throw new AssertionError("expected resumed activity");
        checkStopped(parked);
        boolean primary = top.getApplication() == app;
        ContextCheck.check(primary ? top : other, app, primary ? other : top, guestPackage.app, !initialized);
        initialized = true;
      }
      if (level != TRIM_MEMORY_UI_HIDDEN) return;
      boolean warm = parked != null;
      if (!warm) firstSwitch();
      if (stack.size() != 1) throw new AssertionError("expected one root per task");
      checkStopped(stack.element());
      checkStopped(parked);
      Object outgoing = stack.pop();
      stack.push(parked);
      parked = outgoing;
      if (warm && main != null) {
        Object expected = stack.element();
        if (!main.postAtFrontOfQueue(() -> resume(expected))) throw new AssertionError("looper exiting");
      }
    } catch (Exception | AssertionError e) {
      e.printStackTrace();
      throw new AssertionError("fixture switch failed", e);
    }
  }

  @Override public void onLowMemory() {}
  @Override public void onConfigurationChanged(Configuration config) {}
  @Override public void close() {
    if (app != null) app.unregisterComponentCallbacks(this);
  }
}
