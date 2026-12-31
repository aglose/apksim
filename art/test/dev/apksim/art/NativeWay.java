package dev.apksim.art;

import java.nio.file.Path;

/** How a test's ARM64 libraries run: interpreted, or by the Mac's processor with -Dapksim.art.test.native=true. */
final class NativeWay {
  static final boolean NATIVE = Boolean.getBoolean("apksim.art.test.native");

  static void enable(Vm vm, Path apk) throws java.io.IOException {
    if (NATIVE) {
      // The Compose sample has a library whose data can be moved and one, unused here, whose data cannot.
      vm.natives.moveSharedData = true;
      vm.natives.skipLibraries(java.util.List.of("pagefixturefar"));
    }
    vm.natives.enable(apk, NATIVE ? GuestNatives.Mode.ARM64 : GuestNatives.Mode.INTERPRET);
    // A fallback would pass every check without having tested anything.
    if ((vm.natives.armRuntime().host != null) != NATIVE) throw new AssertionError("ARM64 libraries do not run the way this test asks for");
  }
}
