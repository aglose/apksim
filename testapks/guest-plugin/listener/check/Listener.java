package check;

import android.content.ContentResolver;
import android.provider.Settings;
import dev.apksim.plugin.ApksimPlugin;
import dev.apksim.plugin.PluginContext;
import java.util.Arrays;
import java.util.Map;
import java.util.TreeMap;

/** Hears which of the methods in its descriptor's calls= guest-reader.apk runs, and says it at the end. */
public final class Listener implements ApksimPlugin {
  private final Map<String, Integer> heard = new TreeMap<>();

  private ContentResolver own;

  @Override public void onInstall(PluginContext context) {
    own = context.application().getContentResolver();
    Settings.Secure.getString(own, "listener"); // told to nobody
  }

  @Override public synchronized void onCall(String className, String method, Object[] args, Throwable at) {
    String from = "nobody";
    for (StackTraceElement frame : at.getStackTrace()) {
      if (!frame.getClassName().startsWith("example.reader.")) continue;
      from = frame.getMethodName();
      break;
    }
    String told = className.substring(className.lastIndexOf('.') + 1) + "." + method + " from " + from;
    for (Object arg : args) {
      if (arg instanceof ContentResolver resolver) Settings.Secure.getString(resolver, "listener"); // told to nobody
      else told += " " + (arg instanceof Object[] all ? Arrays.toString(all) : arg);
    }
    heard.merge(told, 1, Integer::sum);
    Arrays.fill(args, null); // the plugin's own array
    if (method.equals("getSystemAvailableFeatures")) throw new IllegalStateException("the plugin's own trouble");
  }

  @Override public synchronized void close() {
    Settings.Secure.getString(own, "closing"); // not for the next test
    heard.forEach((told, times) -> System.err.println("listener: " + told + ", " + times));
  }
}
