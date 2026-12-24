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

  @JvmStatic external fun plain(a: Long, b: Int): Long

  @JvmStatic @FastNative external fun fast(a: Long, b: Int): Long
}
