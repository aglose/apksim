package dev.apksim.composeapp

/**
 * testapks/loader-fixture/sonamefixture.c: packaged .so files whose DT_SONAME differs from their filename
 * (libsonamedep.so -> libsonamedep.so.1, libsonamedep2.so -> libsonamedep2.so.2, libsonamedep3.so ->
 * libsonamedep3.so.3).
 */
object SonameFixture {
  fun loadDep1ThenUser1() {
    System.loadLibrary("sonamedep")
    System.loadLibrary("sonameuser")
  }

  fun loadUser2Only() {
    System.loadLibrary("sonameuser2")
  }

  fun loadDep2() {
    System.loadLibrary("sonamedep2")
  }

  @JvmStatic external fun user1Value(): Int
  @JvmStatic external fun dlopenLoadedBySoname(): Int
  @JvmStatic external fun dlopenUnloadedBySoname(): Int
  @JvmStatic external fun user2Value(): Int
  @JvmStatic external fun dep2Inits(): Int
  @JvmStatic external fun dlopenDep2BySoname(): Int
}
