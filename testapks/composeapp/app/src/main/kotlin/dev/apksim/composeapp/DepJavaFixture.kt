package dev.apksim.composeapp

/**
 * testapks/loader-fixture/depjavafixture.c: libdepjavaparent.so needs libdepjavachild.so, which needs
 * libdepjavagrand.so. Only libdepjavaparent.so is passed to System.loadLibrary; exported Java_* natives in its direct
 * and transitive DT_NEEDED dependencies must still be bound, with parent winning over child. The parent has no JNI_OnLoad,
 * so the child's runs.
 */
object DepJavaFixture {
  @JvmField var childOnLoadRan = false
  @JvmField var freshTailInitialized = false

  @JvmStatic external fun mapped(name: String, form: Int): String
  @JvmStatic external fun reload(name: String, path: Boolean)
  @JvmStatic external fun tailLoad(name: String, path: Boolean)
  @JvmStatic external fun tailRuntimeLoad(name: String, path: Boolean)

  fun loadParentOnly() {
    System.loadLibrary("depjavaparent")
  }

  /** Unrelated library exporting a conflicting depjava_grand_helper (999). */
  fun loadOther() {
    System.loadLibrary("depjavaother")
  }

  fun loadReg() {
    System.loadLibrary("depjavareg")
  }

  fun loadRegUser() {
    System.loadLibrary("depjavareguser")
  }

  /** Exported by libdepjavaparent.so: 10. */
  @JvmStatic external fun parentValue(): Int

  /** Exported by libdepjavachild.so (direct DT_NEEDED, never loaded via System.loadLibrary): 20. */
  @JvmStatic external fun childValue(): Int

  /** Exported by libdepjavagrand.so (transitive DT_NEEDED, never loaded via System.loadLibrary): 30. */
  @JvmStatic external fun grandValue(): Int

  /** Exported by both parent (1) and child (2): parent wins. */
  @JvmStatic external fun shadowedValue(): Int

  /** dlsym(dlopen("libdepjavaparent.so", RTLD_NOLOAD), "depjava_grand_helper"): 30 even after depjavaother loads. */
  @JvmStatic external fun dlsymHandleDep(): Int

  /** Exported as Java_* returning 100 in libdepjavareg.so, overridden by RegisterNatives to return 200. */
  @JvmStatic external fun registeredOverride(): Int

  /** Exported by libdepjavareguser.so (DT_NEEDED: libdepjavareg.so): 201. */
  @JvmStatic external fun regUserValue(): Int
}

/**
 * Untouched before libdepjavareg.so's JNI_OnLoad registers tailLoad via RegisterNatives: checks that registration
 * leaves the class uninitialized and that Linux's JNI load hook identifies tail calls from a fresh unprepared class.
 */
object DepJavaFreshTail {
  init {
    DepJavaFixture.freshTailInitialized = true
  }

  @JvmStatic external fun tailLoad(name: String, path: Boolean)
}
