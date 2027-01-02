package dev.apksim.composeapp

/**
 * testapks/loader-fixture/envfixture.c (libenvfixture.so): native environment calls (getenv, setenv, unsetenv, putenv,
 * environ) shared with android.system.Os (OsEnvTest). A negative result is -errno.
 */
object EnvFixture {
  init {
    System.loadLibrary("envfixture")
  }

  external fun getenv(name: String): String?

  external fun setenv(name: String, value: String, overwrite: Int): Int

  external fun unsetenv(name: String): Int

  external fun putenv(entry: String): Int

  external fun environ(): Array<String>
}
