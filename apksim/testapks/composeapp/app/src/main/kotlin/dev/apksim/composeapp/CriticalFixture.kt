package dev.apksim.composeapp

import dalvik.annotation.optimization.CriticalNative
import dalvik.annotation.optimization.FastNative

/** testapks/loader-fixture/criticalfixture.c: natives that get their arguments alone, without JNIEnv* and the class. */
object CriticalFixture {
  init { System.loadLibrary("criticalfixture") }

  @JvmStatic @CriticalNative external fun two(a: Long, b: Int): Long

  @JvmStatic @CriticalNative external fun eight(a: Long, b: Int, c: Byte, d: Short, e: Char, f: Boolean, g: Int, h: Long): Long

  @JvmStatic @CriticalNative
  external fun twelve(a: Int, b: Long, c: Int, d: Long, e: Int, f: Long, g: Int, h: Long, i: Byte, j: Long, k: Short, l: Int): Long

  @JvmStatic @CriticalNative
  external fun floats(a: Float, b: Double, c: Double, d: Double, e: Int, f: Double, g: Double, h: Double, i: Double, j: Double, k: Float): Double

  /** Whole numbers and floating-point ones on the stack, each after the other. */
  @JvmStatic @CriticalNative
  external fun mixed(a: Long, b: Long, c: Long, d: Long, e: Long, f: Long, g: Double, h: Double, i: Double, j: Double, k: Double,
    l: Double, m: Double, n: Double, o: Float, p: Int, q: Long, r: Double, s: Short): Double

  @JvmStatic @CriticalNative external fun none(): Int

  /** Bound by its exported name. */
  @JvmStatic @CriticalNative external fun exported(a: Long, b: Int): Long

  /** More arguments than apksim passes on a Mac, registered and bound by its name, and one registered beside the first. */
  @JvmStatic @CriticalNative external fun many(
    a0: Int, a1: Int, a2: Int, a3: Int, a4: Int, a5: Int, a6: Int, a7: Int, a8: Int, a9: Int,
    b0: Int, b1: Int, b2: Int, b3: Int, b4: Int, b5: Int, b6: Int, b7: Int, b8: Int, b9: Int,
    c0: Int, c1: Int, c2: Int, c3: Int, c4: Int, c5: Int, c6: Int, c7: Int, c8: Int, c9: Int,
    d0: Int, d1: Int, d2: Int, d3: Int, d4: Int, d5: Int, d6: Int, d7: Int, d8: Int, d9: Int,
    e0: Int, e1: Int, e2: Int, e3: Int, e4: Int, e5: Int, e6: Int, e7: Int, e8: Int, e9: Int,
    f0: Int, f1: Int, f2: Int, f3: Int, f4: Int,
  ): Long

  @JvmStatic @CriticalNative external fun manyExported(
    a0: Int, a1: Int, a2: Int, a3: Int, a4: Int, a5: Int, a6: Int, a7: Int, a8: Int, a9: Int,
    b0: Int, b1: Int, b2: Int, b3: Int, b4: Int, b5: Int, b6: Int, b7: Int, b8: Int, b9: Int,
    c0: Int, c1: Int, c2: Int, c3: Int, c4: Int, c5: Int, c6: Int, c7: Int, c8: Int, c9: Int,
    d0: Int, d1: Int, d2: Int, d3: Int, d4: Int, d5: Int, d6: Int, d7: Int, d8: Int, d9: Int,
    e0: Int, e1: Int, e2: Int, e3: Int, e4: Int, e5: Int, e6: Int, e7: Int, e8: Int, e9: Int,
    f0: Int, f1: Int, f2: Int, f3: Int, f4: Int,
  ): Long

  @JvmStatic @CriticalNative external fun beside(): Int

  /** How often the function of those two was called, and what registering the first returned and threw, or null. */
  @JvmStatic external fun manyCalls(): Int

  @JvmStatic external fun manyRefused(): String?

  @JvmStatic external fun plain(a: Long, b: Int): Long

  @JvmStatic @FastNative external fun fast(a: Long, b: Int): Long
}
