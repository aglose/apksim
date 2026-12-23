package dev.apksim.composeapp

/** libunwindfixture.so (testapks/loader-fixture/unwindfixture.cpp): C++ exceptions through a library without an unwinder. */
object UnwindFixture {
  init {
    System.loadLibrary("unwindfixture")
  }

  /** "<the sum of the values caught> <cleanups run> <exceptions still uncaught> <exceptions still alive>", or "arm64". */
  external fun exceptions(): String
}
