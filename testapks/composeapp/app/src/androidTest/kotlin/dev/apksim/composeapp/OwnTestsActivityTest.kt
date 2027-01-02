package dev.apksim.composeapp

import android.content.Intent
import androidx.test.platform.app.InstrumentationRegistry
import java.io.IOException
import java.net.InetAddress
import java.net.Socket
import org.junit.Assert.assertEquals
import org.junit.Assume.assumeTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.junit.runners.Parameterized

/**
 * An app that lists its tests itself, as Patrol's entry class has it (issue 1886): @Parameters starts the activity, waits
 * until it answers and asks it for the names, and each test has the app run one. Runs with `-e ownTests PORT`, a free port
 * of the host's (InstrumentationTest), and on ART: on the default engine no app runs while the tests are listed, and the
 * class fails with a message that says so (exit-check.py).
 */
@RunWith(Parameterized::class)
class OwnTestsActivityTest(private val name: String) {
  @Test
  fun theAppRunsIt() {
    assumeTrue("needs -e ownTests PORT", port != null)
    assertEquals("1 run $name", ask("run $name"))  // the first one of its process
  }

  companion object {
    private val port = InstrumentationRegistry.getArguments().getString("ownTests")?.toInt()

    private fun ask(question: String): String =
      Socket(InetAddress.getLoopbackAddress(), port!!).use {
        it.getOutputStream().write("$question\n".toByteArray())
        it.getInputStream().bufferedReader().readLine()
      }

    @JvmStatic
    @Parameterized.Parameters(name = "{0}")
    fun tests(): List<String> {
      if (port == null) return listOf("not asked for")
      val target = InstrumentationRegistry.getInstrumentation().targetContext
      target.startActivity(
        Intent(target, OwnTestsActivity::class.java).putExtra("port", port).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
      val end = System.nanoTime() + 30_000_000_000
      while (true) {
        try {
          return ask("list").split(",")
        } catch (e: IOException) {
          if (System.nanoTime() > end) throw e
          Thread.sleep(50)
        }
      }
    }
  }
}
