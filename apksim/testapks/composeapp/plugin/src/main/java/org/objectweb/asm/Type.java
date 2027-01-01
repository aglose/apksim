package org.objectweb.asm;

/**
 * A plugin's own copy of a library: this name is one of ASM's, which apksim's runtime has on its class path and no
 * device has on its own. The loader that looks in its own files first must find this one.
 */
public final class Type {
  private Type() {}

  public static String who() {
    return "plugin";
  }
}
