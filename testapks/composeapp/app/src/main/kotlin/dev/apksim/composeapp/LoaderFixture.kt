package dev.apksim.composeapp

import android.content.res.AssetManager
import java.lang.reflect.InvocationHandler

object ClassLoaderFixture {
  init {
    System.loadLibrary("classloaderfixture")
  }

  /** Direct, V and A calls, then the same three nonvirtual calls. */
  external fun loaderOf(type: Class<*>, form: Int): ClassLoader?

  external fun proxy(loader: ClassLoader, interfaces: Array<Class<*>>, handler: InvocationHandler, form: Int): Any
}

/**
 * The native library testapks/loader-fixture builds (libloaderfixture.so): checks of what apksim's ELF loader and
 * bionic shims must get right for Android code. Each returns "ok" or what went wrong. NativeLoaderTest runs them.
 */
object LoaderFixture {
  init {
    System.loadLibrary("loaderfixture")
  }

  external fun glVersion(): String?

  /** One of stackGuard, tls, mutex, cond, threadAttr, barrier, setjmp, zlib, ioctl, rtldNext, assignable, utf, utfInvalid, utfThrow, utfThrowInvalid, looperThread, looperJava*. */
  external fun check(name: String): String

  /**
   * Bionic calls whose structs, constants or calling convention differ from the host's, in [dir] (a writable folder):
   * uname, statfs, times, termios, sigaltstack, rlimits, multibyte, files, signals, variadics, wideText, dlopen, numbers, locale, glob, text,
   * transfers, processors, kernelFiles, ownMemory, walk, fts, ftsDevice, sharedMemory, signalMasks, signalQueue,
   * signalfd, processSignals, forkedSignals; `blockAll` and `unblockAll` change the calling thread's signal mask; `unimplemented`
   * says "none" when dlopen finds none of the system libraries apksim has nothing of.
   */
  external fun checkLibc(name: String, dir: String): String

  /** ASharedMemory_dupFromJava: a descriptor to close, or -1. */
  external fun sharedFromJava(memory: Any?): Int

  /** ASharedMemory_create: a descriptor. */
  external fun sharedCreate(size: Int): Int

  external fun sharedSize(fd: Int): Int

  /** ASharedMemory_setProt: 0 or the errno. */
  external fun sharedProtect(fd: Int, prot: Int): Int

  /** fcntl(F_GET_SEALS): the seals, or minus the errno. */
  external fun sharedSeals(fd: Int): Int

  /** The first byte of a new map of the region, which is then set to [value] unless that is 0; or minus mmap's errno. */
  external fun sharedByte(fd: Int, value: Int): Int

  /** Bionic-only fortified stdio/unistd calls, h_errno and ATrace, on a file in [dir] (a writable folder). */
  external fun bionicExtras(dir: String): String

  /**
   * Recurses in native code until the stack runs out, on the calling thread or ([ownThread]) on one the library
   * starts with pthread_create: ends the process (issue 876).
   */
  external fun overflowStack(ownThread: Boolean): Int

  external fun stackArgs(a: Int, b: Int, c: Int, d: Int, e: Int, f: Int, g: Int, h: Int): Int

  external fun loadA(loader: ClassLoader, name: String): Class<*>
  external fun load(loader: ClassLoader, name: String): Class<*>

  /**
   * `loadClass` through CallObjectMethod ([virtual]) or CallNonvirtualObjectMethod, the protected overload when
   * [resolve]; [form] 0 is the variadic function, 1 the V one, 2 the A one, and 3 to 5 the same with ClassLoader's
   * method id for a virtual call, not that of the loader's class.
   */
  external fun loadBy(loader: ClassLoader, name: String, virtual: Boolean, resolve: Boolean, form: Int): Class<*>

  /** A nested type, so an overload's long JNI name spells its '$' as _00024. */
  interface Callback

  /** Overloads, so each is bound by its long JNI name (the argument types after "__"). */
  external fun overloaded(callback: Callback?): String

  external fun overloaded(n: Int): String

  /** U+1F600 from NewStringUTF, as the native method's last call: a jump, which leaves no return address of the library's. */
  external fun emoji(): String

  /** GetStringUTFLength of [s], as [emoji] calls it. */
  external fun utfLength(s: String): Int

  /** ThrowNew of a [type] with U+1F600 for its message, as [emoji] calls it. */
  external fun throwEmoji(type: Class<out Throwable>): Int

  /** What ThrowNew makes though its constructor is private (utffixture.c finds it by name). */
  class PrivateException private constructor(message: String) : RuntimeException(message)

  /** The app's assets under loader-fixture/ read through libandroid's AAssetManager_* and AAsset_*. */
  external fun assets(am: AssetManager): String
}
