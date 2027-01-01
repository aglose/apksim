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

  /** Android's unwinder itself: "walked, cleaned 12, raised 5", what went wrong, or "arm64". */
  external fun unwinder(): String

  /** What uses another unwinder, after [unwinder]: "left 0, caught 42", what went wrong, or "arm64". */
  external fun others(): String

  /** A signal handler that asks the unwinder while its thread's first call of it after a library was loaded goes on, for 20 copies of
   * one in [dir], libcopy0.so on: "handled", "hung" or "arm64". */
  external fun handler(dir: String): String
}
