package dev.apksim.composeapp

/**
 * testapks/loader-fixture/inotifyfixture.c (libinotifyfixture.so): Linux's inotify, which dart:io's Directory.watch and
 * other file watchers are made of. Each check takes an empty folder and returns "ok" or what went wrong. InotifyTest
 * calls them.
 */
object InotifyFixture {
  init {
    System.loadLibrary("inotifyfixture")
  }

  /** [name]: "files", "watches", "descriptor" or "many". */
  external fun check(name: String, dir: String): String
}
