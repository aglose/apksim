package check;

import android.app.Activity;
import android.app.Application;
import android.content.Intent;
import android.os.Bundle;
import android.os.Looper;
import android.view.MotionEvent;
import android.view.Window;
import dev.apksim.plugin.ApksimPlugin;
import dev.apksim.plugin.PluginContext;
import java.lang.reflect.InvocationTargetException;
import java.lang.reflect.Proxy;

/** A control command that answers in every way there is. */
public final class Commands implements ApksimPlugin {
  private int calls;
  private int lifts;
  private Application app;

  @Override public void onInstall(PluginContext context) {
    app = context.application();
    context.addCommand(this::answer);
    try {
      context.addCommand(args -> null);
      throw new AssertionError("a second one");
    } catch (IllegalStateException expected) {}
    context.application().registerActivityLifecycleCallbacks(new Lifts());
  }

  private String answer(String[] args) {
    if (!Looper.getMainLooper().isCurrentThread()) throw new AssertionError("not on the main thread");
    calls++;
    return switch (args.length == 0 ? "" : args[0]) {
      case "calls" -> "calls " + calls;
      case "lifts" -> "lifts " + lifts;
      case "null" -> null;
      case "fail" -> "error: on purpose";
      case "throw" -> throw new IllegalStateException("on purpose");
      case "number" -> "number " + Integer.parseInt(args[1]);
      case "open" -> {
        app.startActivity(new Intent().setClassName(app, args[1]).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK));
        yield null;
      }
      case "missing" -> throw new NoClassDefFoundError("on purpose");
      default -> "usage: calls|lifts|null|fail|throw|number|open|missing";
    };
  }

  @Override public void close() {
    System.err.println("commands closed");
  }

  /** Counts the fingers that leave the app's windows. */
  private final class Lifts implements Application.ActivityLifecycleCallbacks {
    @Override public void onActivityCreated(Activity activity, Bundle state) {}

    @Override public void onActivityStarted(Activity activity) {
      Window.Callback app = activity.getWindow().getCallback();
      activity.getWindow().setCallback((Window.Callback) Proxy.newProxyInstance(getClass().getClassLoader(),
          new Class<?>[] {Window.Callback.class}, (proxy, method, args) -> {
            if (method.getName().equals("dispatchTouchEvent") && ((MotionEvent) args[0]).getAction() == MotionEvent.ACTION_UP) lifts++;
            try {
              return method.invoke(app, args);
            } catch (InvocationTargetException e) {
              throw e.getCause();
            }
          }));
    }

    @Override public void onActivityResumed(Activity activity) {}

    @Override public void onActivityPaused(Activity activity) {}

    @Override public void onActivityStopped(Activity activity) {}

    @Override public void onActivitySaveInstanceState(Activity activity, Bundle state) {}

    @Override public void onActivityDestroyed(Activity activity) {}
  }
}
