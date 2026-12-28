package dev.apksim.composeapp

/** testapks/loader-fixture/propfixture.c: a system property as native code reads it. */
object PropertyFixture {
  init {
    System.loadLibrary("propfixture")
  }

  /** `__system_property_get`'s value and length, and "NAME=VALUE" from the callback; null when there is no such property. */
  @JvmStatic external fun read(name: String): Array<String>?

}

/** The same property as Java reads it. Outside the object, whose use loads the library. */
fun systemProperty(name: String): String =
  Class.forName("android.os.SystemProperties").getMethod("get", String::class.java).invoke(null, name) as String
