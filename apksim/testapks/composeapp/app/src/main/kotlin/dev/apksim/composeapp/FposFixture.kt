package dev.apksim.composeapp

/**
 * testapks/loader-fixture/fposfixture.c (libfposfixture.so): fgetpos, fsetpos, fgetpos64 and fsetpos64 over Android's
 * 8-byte fpos_t/fpos64_t. FposTest calls it.
 */
object FposFixture {
  init {
    System.loadLibrary("fposfixture")
  }

  /** "ok" or what went wrong; [dir] is a folder to write a temporary file in. */
  external fun check(dir: String): String
}
