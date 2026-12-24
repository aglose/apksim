package dev.apksim.plugin;

/** Experimental API 1. One instance per Application, including a fresh one for each test. */
public interface ApksimPlugin extends AutoCloseable {
  /** Register services before the app's providers and Application.onCreate, after attachBaseContext. */
  void onInstall(PluginContext context) throws Exception;

  /** Release resources on test teardown, failed install or normal exit. May run off the main thread. */
  @Override default void close() {}
}
