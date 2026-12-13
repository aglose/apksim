package dev.apksim.composeapp

import android.content.res.AssetManager

/**
 * The native library testapks/loader-fixture builds (libloaderfixture.so): checks of what apksim's ELF loader and
 * bionic shims must get right for Android code. Each returns "ok" or what went wrong. NativeLoaderTest runs them.
 */
object LoaderFixture {
  init {
    System.loadLibrary("loaderfixture")
  }

  /** One of stackGuard, tls, mutex, cond, threadAttr, barrier, setjmp, zlib, looperThread, looperJava*. */
  external fun check(name: String): String

  /** The app's assets under loader-fixture/ read through libandroid's AAssetManager_* and AAsset_*. */
  external fun assets(am: AssetManager): String
}
