package android.os;

/**
 * Not part of the SDK, but on every phone, and libraries look it up by name to talk to services without their managers.
 * No service of this engine's runs behind a binder, so it knows only the names that a plugin gave one.
 */
public final class ServiceManager {
  private ServiceManager() {}

  public static native IBinder getService(String name);
  public static IBinder checkService(String name) { return getService(name); }
  public static String[] listServices() { return new String[0]; }
}
