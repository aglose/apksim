package dev.apksim.composeapp

import android.view.Surface

/** libmissingfixture.so (testapks/loader-fixture/missingfixture.c): calls apksim has no implementation of must fail as they do on a device. */
object MissingFixture {
  init {
    System.loadLibrary("missingfixture")
  }

  /** [surface] is any Surface: what ANativeWindow_fromSurface is asked for. */
  external fun check(surface: Surface): String

  /** "refused" when names the host exports, but not as Android's, are not bound: apksim only, a device has them. */
  external fun refused(): String
}
