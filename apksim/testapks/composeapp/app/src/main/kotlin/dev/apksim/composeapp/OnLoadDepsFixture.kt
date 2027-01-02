package dev.apksim.composeapp

/** testapks/loader-fixture/onloaddepsfixture.c: five libraries, and whose JNI_OnLoad runs when each is loaded (issue 1135). */
object OnLoadDepsFixture {
  private val log = mutableListOf<String>()

  /** Called by each JNI_OnLoad with its library's name. */
  @JvmStatic fun ran(name: String) {
    log += name
  }

  /** What ran while `libonloaddep[name].so` was loaded. */
  fun load(name: String): List<String> {
    log.clear()
    System.loadLibrary("onloaddep$name")
    return log.toList()
  }
}
