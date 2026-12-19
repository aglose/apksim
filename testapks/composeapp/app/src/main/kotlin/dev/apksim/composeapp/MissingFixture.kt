package dev.apksim.composeapp

/** libmissingfixture.so (testapks/loader-fixture/missingfixture.c): calls apksim has no implementation of must fail as they do on a device. */
object MissingFixture {
  init {
    System.loadLibrary("missingfixture")
  }

  external fun check(): String
}
