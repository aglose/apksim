package dev.apksim.composeapp

/**
 * testapks/loader-fixture/onloadfixture.c: libonloadparent.so needs libonloadchild.so, whose JNI_OnLoad registers
 * [childValue]. Loading the parent loads the child as a dependency (no JNI_OnLoad, on a device too); loading the child
 * afterwards must run it, as ART does. NativeLoaderTest loads them in that order.
 */
object OnLoadFixture {
  fun loadParentThenChild() {
    System.loadLibrary("onloadparent")
    System.loadLibrary("onloadchild")
  }

  /** Registered by libonloadchild.so's JNI_OnLoad: 42. */
  @JvmStatic external fun childValue(): Int

  /** Exported by libonloadparent.so, through the child: 43. */
  @JvmStatic external fun parentValue(): Int
}
