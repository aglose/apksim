package dev.apksim.plugin;

/** Answers a plugin's control command. */
@FunctionalInterface
public interface CommandHandler {
  /**
   * ARGS is what follows the plugin's id. On the main thread, which the app's frames wait for: post work that takes long, and answer at once.
   * The answer is one line, or null for "ok". One that starts with "error: " or "usage: " says that the command failed, and so does an
   * exception, whose text goes to whoever asked and not to the log. (adb shell exits with 1 for those, and for "no ..." and "unknown ..." as with apksim's own.)
   */
  String run(String[] args) throws Exception;
}
