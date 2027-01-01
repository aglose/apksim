package dev.apksim.composeapp

/** libgofixture.so (testapks/loader-fixture/gofixture.c): what Go's runtime and gomobile do on x86_64. */
object GoFixture {
  init {
    System.loadLibrary("gofixture")
  }

  /** Runs one check: "ok", or what went wrong. */
  external fun check(name: String): String
}
