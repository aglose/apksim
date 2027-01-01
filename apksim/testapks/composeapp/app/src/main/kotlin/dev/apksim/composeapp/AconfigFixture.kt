package dev.apksim.composeapp

import android.content.res.AssetManager

/**
 * testapks/loader-fixture/aconfigfixture.c (libaconfigfixture.so): exercises libandroid's
 * <android/configuration.h> (AConfiguration_*). NativeConfigurationTest calls it.
 */
object AconfigFixture {
  init {
    System.loadLibrary("aconfigfixture")
  }

  external fun checkRoundTrip(): String
  external fun checkDiff(): String
  external fun checkMatchAndIsBetterThan(): String
  external fun snapshotFromAssetManager(assetManager: AssetManager, onNativeThread: Boolean): IntArray
  external fun diffAssetManagers(am1: AssetManager, am2: AssetManager): Int
  external fun matchAssetManagers(amBase: AssetManager, amReq: AssetManager): Int
  external fun isBetterAssetManagers(amBase: AssetManager, amTest: AssetManager, amReq: AssetManager?): Int
}
