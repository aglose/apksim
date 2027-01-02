package dev.apksim.plugin;

/**
 * Experimental API 1. One instance per Application, including a fresh one for each test. Its classes are loaded anew for each test too, unless
 * the descriptor has lasting=true: then statics stay, and {@link #close} has to reset them.
 */
public interface ApksimPlugin extends AutoCloseable {
  /** Register services before the app's providers and Application.onCreate, after attachBaseContext. */
  void onInstall(PluginContext context) throws Exception;

  /**
   * The app or Android is about to call METHOD of CLASSNAME, one that the descriptor's {@code calls} names, with ARGS, on the caller's thread. AT has
   * the stack that leads there, some of apksim's own frames on top. A call from before onInstall (attachBaseContext) comes right after it. What
   * plugins call in onInstall and in here is told to nobody, and what this throws is logged: the call goes on either way, with the
   * same arguments. The array is the plugin's own, what is in it is the caller's: read it only.
   */
  default void onCall(String className, String method, Object[] args, Throwable at) {}

  /** Release resources on test teardown, failed install or normal exit. May run off the main thread. */
  @Override default void close() {}
}
