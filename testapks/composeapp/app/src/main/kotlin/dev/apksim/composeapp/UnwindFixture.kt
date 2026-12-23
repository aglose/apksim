package dev.apksim.composeapp

/** libunwindfixture.so (testapks/loader-fixture/unwindfixture.cpp): C++ exceptions through a library without an unwinder. */
object UnwindFixture {
  init {
    System.loadLibrary("unwindfixture")
  }

  /** "<the sum of the values caught> <cleanups run> <exceptions still uncaught> <exceptions still alive>", or "arm64". */
  external fun exceptions(): String

  /** "<an exception's value> <that of one in the destructor of the exception before it> <1 if the first was gone too early>", or "arm64". */
  external fun nested(): String
}
