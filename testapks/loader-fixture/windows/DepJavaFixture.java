package dev.apksim.composeapp;

public final class DepJavaFixture {
  static boolean childOnLoadRan;
  static native int childValue();
  static native int grandValue();
  static native int shadowedValue();
  static native int registeredOverride();

  public static void check() {
    System.loadLibrary("depjavachild");
    System.loadLibrary("depjavareg");
    if (!childOnLoadRan || childValue() != 20 || grandValue() != 30 || registeredOverride() != 200)
      throw new AssertionError("Android JNI bridge failed");
  }
}

class DepJavaFreshTail {
  static native void tailLoad(String name, boolean path);
}
