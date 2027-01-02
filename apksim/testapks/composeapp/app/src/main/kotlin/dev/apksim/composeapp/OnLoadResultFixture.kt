package dev.apksim.composeapp

/** testapks/loader-fixture/onloadresultfixture.c: libraries whose JNI_OnLoad fails, or leaves an exception. */
object OnLoadResultFixture {
  /** How often a JNI_OnLoad has run. */
  @JvmField var runs = 0

  @JvmStatic fun ran() {
    runs++
  }

  /** What loading `libonloadresult[name].so` threw, or null. */
  fun load(name: String): Throwable? = runCatching { System.loadLibrary("onloadresult$name") }.exceptionOrNull()
}
