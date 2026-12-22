package dev.apksim.composeapp

/**
 * testapks/loader-fixture/onloadfixture.c: libonloadparent.so needs libonloadchild.so, whose JNI_OnLoad registers
 * [childValue]. Loading the parent loads the child as a dependency (no JNI_OnLoad, on a device too); loading the child
 * afterwards must run it, as ART does. NativeLoaderTest loads them in that order.
 */
object OnLoadFixture {
  @JvmField var probeInitialized = false

  fun loadParentThenChild() {
    System.loadLibrary("onloadparent")
    System.loadLibrary("onloadchild")
  }

  /** Registered by libonloadchild.so's JNI_OnLoad: 42. */
  @JvmStatic external fun childValue(): Int

  /** Exported by libonloadparent.so, through the child: 43. */
  @JvmStatic external fun parentValue(): Int

  /**
   * libonloadparent.so's onload_interposed, which forwards to the child's through dlsym(RTLD_NEXT): 107. -1 when
   * RTLD_NEXT gave the parent's own definition back, -2 when it gave nothing.
   */
  @JvmStatic external fun rtldNext(): Int

  /** libonloadparent.so's onload_deep, through dlsym(RTLD_NEXT) to libonloadgrand.so's (only the child needs it): 213. */
  @JvmStatic external fun rtldNextDeep(): Int

  /** A chain of interposers, parent to child to grandchild, each forwarding with dlsym(RTLD_NEXT): 123 (issue 875). */
  @JvmStatic external fun rtldNextChain(): Int

  /**
   * The parent opens libonloadlater1.so then libonloadlater2.so RTLD_GLOBAL, and its onload_later forwards through
   * dlsym(RTLD_NEXT): to the first loaded after it (301), not the second (302) nor the child's (309). -3 when an open failed.
   */
  @JvmStatic external fun rtldNextLater(): Int
}

class OnLoadProbe {
  companion object {
    init { OnLoadFixture.probeInitialized = true }
  }
}
