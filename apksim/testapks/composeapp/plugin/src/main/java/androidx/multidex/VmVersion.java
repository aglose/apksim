package androidx.multidex;

/** In the MultiDex library's package, asking what it asks: whether the VM loads an APK's further DEX files itself. */
public final class VmVersion {
  private VmVersion() {}

  public static String get() {
    return System.getProperty("java.vm.version");
  }
}
