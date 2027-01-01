package dev.apksim.plugin;

/**
 * Experimental API 1. One instance per Application, including a fresh one for each test. Its classes are loaded anew for each test too, unless
 * the descriptor has lasting=true: then statics stay, and {@link #close} has to reset them.
 */
public interface ApksimPlugin extends AutoCloseable {
  /** Register services before the app's providers and Application.onCreate, after attachBaseContext. */
  void onInstall(PluginContext context) throws Exception;

  /** Release resources on test teardown, failed install or normal exit. May run off the main thread. */
  @Override default void close() {}
}
