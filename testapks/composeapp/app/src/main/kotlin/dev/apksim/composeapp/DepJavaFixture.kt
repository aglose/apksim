package dev.apksim.composeapp

/**
 * testapks/loader-fixture/depjavafixture.c: libdepjavaparent.so needs libdepjavachild.so, which needs
 * libdepjavagrand.so. Only libdepjavaparent.so is passed to System.loadLibrary; exported Java_* natives in its direct
 * and transitive DT_NEEDED dependencies must still be bound, with parent winning over child and without running the
 * dependency's JNI_OnLoad.
 */
object DepJavaFixture {
  @JvmField var childOnLoadRan = false

  fun loadParentOnly() {
    System.loadLibrary("depjavaparent")
  }

  /** Exported by libdepjavaparent.so: 10. */
  @JvmStatic external fun parentValue(): Int

  /** Exported by libdepjavachild.so (direct DT_NEEDED, never loaded via System.loadLibrary): 20. */
  @JvmStatic external fun childValue(): Int

  /** Exported by libdepjavagrand.so (transitive DT_NEEDED, never loaded via System.loadLibrary): 30. */
  @JvmStatic external fun grandValue(): Int

  /** Exported by both parent (1) and child (2): parent wins. */
  @JvmStatic external fun shadowedValue(): Int

  /** dlsym(dlopen("libdepjavaparent.so", RTLD_NOLOAD), "depjava_grand_helper"): 30. */
  @JvmStatic external fun dlsymHandleDep(): Int
}
