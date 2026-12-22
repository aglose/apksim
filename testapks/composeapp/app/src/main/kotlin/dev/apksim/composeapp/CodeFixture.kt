package dev.apksim.composeapp

/** libcodefixture.so (testapks/loader-fixture/codefixture.c): code written at run time, and native lines in the log. */
object CodeFixture {
  init {
    System.loadLibrary("codefixture")
  }

  external fun check(name: String, arg: String = ""): String
}
