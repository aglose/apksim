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

  /** GL as this thread's context answers native code (glesfixture.c): "major.minor", then its extensions. */
  external fun glQueries(): Array<String?>

  external fun glError(): Int

  /** Draws into the current 64x64 surface, of an ES 3 context, and reads it back: "ok", or what went wrong. */
  external fun glDraw(): String
}
