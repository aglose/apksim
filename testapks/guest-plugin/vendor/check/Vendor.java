package check;

import dev.apksim.plugin.ApksimPlugin;
import dev.apksim.plugin.PluginContext;
import example.vendor.wear.PushManager;

/** A Wear SDK manager that apksim lacks, for guest-watch.apk. */
public final class Vendor implements ApksimPlugin {
  @Override public void onInstall(PluginContext context) throws Exception {
    if (context.application().getClassLoader().loadClass(PushManager.class.getName()) != PushManager.class) throw new AssertionError("two classes");
    try {
      context.addWearManager(Vendor.class, app -> this);
      throw new AssertionError("a manager that the app cannot name");
    } catch (IllegalArgumentException expected) {}
    context.addWearManager(PushManager.class, app -> new PushManager(app, face -> {
      try {
        context.command("no-such-command");
        throw new AssertionError("a command that there is not");
      } catch (IllegalStateException expected) {}
      return face + " beside " + context.command("watchface");
    }));
  }

  @Override public void close() {}
}
