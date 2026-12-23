package dev.apksim.composeapp

/**
 * testapks/loader-fixture/fortifyfixture.c (libfortifyfixture.so): the functions _FORTIFY_SOURCE makes of ordinary calls
 * (__pread64_chk, __sendto_chk...), and ppoll. NativeLoaderTest calls it.
 */
object FortifyFixture {
  init {
    System.loadLibrary("fortifyfixture")
  }

  /** "ok" or what went wrong; [dir] is a folder to write in. */
  external fun check(dir: String): String
}
