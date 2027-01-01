package dev.apksim.art;

import jdk.internal.access.SharedSecrets;

/** The JDK's own way to run something after every shutdown hook, and after the files of deleteOnExit are gone. */
final class LastHook {
  private LastHook() {}

  static void register(Runnable last) {
    // 0 is the console's, 1 the program's hooks, 2 deleteOnExit's.
    SharedSecrets.getJavaLangAccess().registerShutdownHook(9, false, last);
  }
}
