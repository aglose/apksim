package dev.apksim.webviewhelper;

/** System.load must run from the same DEX loader as the provider's JNI classes. */
public final class NativeLoad {
  private NativeLoad() {}

  public static void load(String path) {
    System.load(path);
  }
}
