package check;

import android.content.Context;
import dev.apksim.plugin.ApksimPlugin;
import dev.apksim.plugin.PluginContext;
import java.util.List;

/** Whose classes a plugin gets. Not in Probe, which the standalone interpreter runs too: its few Android classes are its own. */
public final class Sharing implements ApksimPlugin {
  @Override public void onInstall(PluginContext context) throws Exception {
    // Android's classes are the runtime's; what a library has under the same names' packages is this JAR's.
    for (String name : List.of("android.view.View", "dalvik.system.PathClassLoader", "javax.microedition.khronos.egl.EGL10", "org.json.JSONObject", "org.xmlpull.v1.XmlPullParser")) {
      if (Class.forName(name).getClassLoader() != Context.class.getClassLoader()) throw new AssertionError(name + " is not the runtime's");
    }
    for (String name : List.of("org.json.XML", "android.support.Bundled")) {
      if (Class.forName(name).getClassLoader() != Sharing.class.getClassLoader()) throw new AssertionError(name + " is not the plugin's");
    }
    System.err.println("sharing checked");
  }
}
