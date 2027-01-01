package dev.apksim;

/**
 * The native methods of the framework's {@code org.apache.harmony.xml.ExpatParser} and {@code ExpatAttributes}, which
 * parse for {@code android.util.Xml.parse} with a SAX handler: {@code native/expatparser.c}, AOSP's own over the
 * system's Expat library. Robolectric does not instrument these classes, so no shadow can answer for them. The library
 * exports the methods under their JNI names, and this class shares the framework's class loader, so loading it is all.
 */
public final class NativeExpat {
  private NativeExpat() {}

  /** Called by ExpatParser's static initializer (FrameworkFlattener adds the call), so only an app that parses pays. */
  public static void load() {
    System.load(HostOs.runtimeLib("libexpatparser").toString());
  }
}
