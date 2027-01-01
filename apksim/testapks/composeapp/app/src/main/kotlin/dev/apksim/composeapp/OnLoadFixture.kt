package dev.apksim.composeapp

/**
 * testapks/loader-fixture/onloadfixture.c: libonloadparent.so needs libonloadchild.so, whose JNI_OnLoad registers
 * [childValue]. Loading the parent, which has a JNI_OnLoad of its own, runs only that; loading the child afterwards
 * must run the child's, as ART does. NativeLoaderTest loads them in that order.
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

  /** libonloadchild.so's: JNI FindClass, called while no JNI_OnLoad runs. */
  @JvmStatic external fun findClass(name: String): Class<*>

  /** The same on a thread the library starts, where no Java method runs: whether it was found. */
  @JvmStatic external fun findClassOnNativeThread(name: String): Boolean

  /** JNI NewObjectArray: [n] elements of [of], each [initial]. */
  @JvmStatic external fun newArray(of: Class<*>, n: Int, initial: Any?): Array<Any?>

  /** Calls FindClass, NewObjectArray, RegisterNatives and ATrace_* through a forwarding JNI table; returns obj*100+void *A counts or < 0. */
  @JvmStatic external fun forwardedJniCalls(initial: Any): Int

  /** Finds [LateMiddle], calls [betweenLookups], then finds [LateLeaf] and registers its natives. */
  @JvmStatic external fun registerLate()

  @JvmField var onBetweenLookups: Runnable? = null

  @JvmStatic fun betweenLookups() {
    onBetweenLookups?.run()
  }

  @JvmField var laterProbeInitialized = false
  @JvmField var elementInitialized = false
  @JvmField var onColdInitializer: Runnable? = null
}

/** Looked up by a native method after JNI_OnLoad, which must not initialize it (issue 1131). */
class LaterProbe {
  companion object {
    init { OnLoadFixture.laterProbeInitialized = true }
  }
}

/** The class of an array a native method makes, which must not initialize it. */
class ElementProbe {
  companion object {
    init { OnLoadFixture.elementInitialized = true }
  }
}

/** Its initializer waits for whatever the test gives it. */
class ColdClass {
  companion object {
    init { OnLoadFixture.onColdInitializer?.run() }
  }
}

/** React Native's NativeMap, ReadableNativeMap and WritableNativeMap: the first one's initializer registers all their natives. */
open class LateBase {
  companion object {
    init { OnLoadFixture.registerLate() }
  }
}

open class LateMiddle : LateBase()

class LateLeaf : LateMiddle() {
  external fun value(): Int
}

class OnLoadProbe {
  companion object {
    init { OnLoadFixture.probeInitialized = true }
  }
}
