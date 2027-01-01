package dev.apksim.composeapp

/** librawfixture.so (testapks/loader-fixture/rawfixture.c): system calls and thread data without the C library, as Go's runtime does it. */
object RawFixture {
  init {
    System.loadLibrary("rawfixture")
  }

  /** Runs one check: "ok", or what went wrong. [dir] is a folder it may write in. */
  external fun check(name: String, dir: String): String
}
