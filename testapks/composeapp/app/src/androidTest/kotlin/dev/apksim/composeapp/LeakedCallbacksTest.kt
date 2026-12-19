package dev.apksim.composeapp

import android.content.Context
import android.net.ConnectivityManager
import android.net.ConnectivityManager.NetworkCallback
import android.net.Network
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import kotlinx.coroutines.flow.MutableStateFlow
import org.junit.AfterClass
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.FixMethodOrder
import org.junit.Test
import org.junit.runner.RunWith
import org.junit.runners.MethodSorters
import org.junit.runners.Parameterized

/**
 * A suite's tests share one process, so what each of them leaves registered adds up, and a device refuses the 100th
 * network callback in whichever test asks for it. Three tests in order, 40 callbacks each, registered by the tests' own
 * code.
 */
@RunWith(AndroidJUnit4::class)
@FixMethodOrder(MethodSorters.NAME_ASCENDING)
class LeakedCallbacksTest {
  private val context = InstrumentationRegistry.getInstrumentation().targetContext
  private val cm = context.getSystemService(ConnectivityManager::class.java)

  private fun leak() {
    repeat(40) { NetworkCallback().also(cm::registerDefaultNetworkCallback).let(leaked::add) }
  }

  @Test
  fun t1_theFirstTestLeaks40() = leak()

  @Test
  fun t2_theSecondLeaks40More() = leak()

  @Test
  fun t3_theThirdIsRefused() {
    assumeTrue("the tests ran in processes of their own", leaked.size == 80)
    val refused = runCatching { leak() }.exceptionOrNull()
    val had = leaked.size
    leaked.release()  // the earlier tests' too: the registrations are the process's
    assertEquals("TooManyRequestsException", refused?.javaClass?.simpleName)
    assertTrue("refused after $had", had in 80..99)
  }

  companion object {
    private val leaked = ArrayList<NetworkCallback>()

    /** Whichever of the tests ran here (a shard, a shuffled order), the next classes get the room back. */
    @JvmStatic
    @AfterClass
    fun releaseAll() = leaked.release()
  }
}

private fun MutableList<NetworkCallback>.release() {
  val cm = InstrumentationRegistry.getInstrumentation().targetContext.getSystemService(ConnectivityManager::class.java)
  forEach(cm::unregisterNetworkCallback)
  clear()
}

/** Registers 40 callbacks and keeps none, so only the system refers to them; what they capture is the shape's. */
private class AppMonitor(private val context: Context, private val shape: String) {
  private val online = MutableStateFlow(false)

  fun start(registered: MutableList<NetworkCallback>) = repeat(40) {
    val cm = context.getSystemService(ConnectivityManager::class.java)
    val cb = callback(cm)
    cm.registerDefaultNetworkCallback(cb)
    registered += cb
  }

  private fun callback(cm: ConnectivityManager): NetworkCallback = when (shape) {
    "nothing" -> object : NetworkCallback() {
      override fun onLost(network: Network) = Unit
    }
    "a manager" -> object : NetworkCallback() {
      override fun onAvailable(network: Network) {
        cm.getNetworkCapabilities(network)
      }
    }
    "a state of its own" -> {
      val seen = HashSet<Network>()
      object : NetworkCallback() {
        override fun onAvailable(network: Network) {
          seen += network
        }
      }
    }
    "a flow" -> {
      val flow = online
      object : NetworkCallback() {
        override fun onAvailable(network: Network) {
          flow.value = true
        }
      }
    }
    else -> object : NetworkCallback() {
      override fun onAvailable(network: Network) {
        online.value = true
      }
    }
  }
}

/**
 * What the app's one Application registers once does not add up, whatever its callbacks capture: three tests in order
 * share its singleton's 40.
 */
@RunWith(Parameterized::class)
@FixMethodOrder(MethodSorters.NAME_ASCENDING)
class ApplicationCallbacksTest(private val shape: String) {
  private val context = InstrumentationRegistry.getInstrumentation().targetContext
  private val cm = context.getSystemService(ConnectivityManager::class.java)
  private val held = (context.applicationContext as ComposeApp).held

  /** The app's singleton, started when a test first needs it, not as the app starts. */
  private fun monitor() = held.getOrPut(shape) { AppMonitor(context.applicationContext, shape).also { it.start(registered) } }

  @Test
  fun t1_theApplicationsSingletonRegisters40() {
    monitor()
  }

  @Test
  fun t2_itIsTheSameOneInTheNextTest() {
    monitor()
  }

  @Test
  fun t3_andDoesNotAddUp() {
    monitor()
    repeat(40) { NetworkCallback().also(cm::registerDefaultNetworkCallback).let(cm::unregisterNetworkCallback) }
    held.clear()
    registered.release()
  }

  companion object {
    private val registered = ArrayList<NetworkCallback>()

    @JvmStatic
    @AfterClass
    fun releaseAll() = registered.release()

    @JvmStatic
    @Parameterized.Parameters(name = "{0}")
    fun shapes() = listOf("nothing", "a manager", "a state of its own", "a flow", "itself")
  }
}

/** The same where the test class itself has the code: a class the Application holds an instance of is the app's. */
@RunWith(AndroidJUnit4::class)
@FixMethodOrder(MethodSorters.NAME_ASCENDING)
class ApplicationCallbacksInATestTest {
  private val context = InstrumentationRegistry.getInstrumentation().targetContext
  private val held = (context.applicationContext as ComposeApp).held

  class Watch(context: Context) {
    init {
      repeat(40) {
        val cm = context.getSystemService(ConnectivityManager::class.java)
        val cb = object : NetworkCallback() {
          override fun onAvailable(network: Network) {
            cm.getNetworkCapabilities(network)
          }
        }
        cm.registerDefaultNetworkCallback(cb)
        registered += cb
      }
    }
  }

  private fun watch() = held.getOrPut("watch") { Watch(context.applicationContext) } as Watch

  @Test
  fun t1_registers40() {
    watch()
  }

  @Test
  fun t2_itIsTheSameOne() {
    watch()
  }

  @Test
  fun t3_andDoesNotAddUp() {
    watch()
    held.clear()
    registered.release()
  }

  companion object {
    private val registered = ArrayList<NetworkCallback>()

    @JvmStatic
    @AfterClass
    fun releaseAll() = registered.release()
  }
}

/**
 * App code a test leaves running, 40 callbacks a test. A device refuses the third test; apksim cannot tell it from a
 * singleton of the app's, so it refuses it only with systemLimits=strict (`-e limits strict`) and otherwise reports it as
 * the run ends (`-e limits leave`, which leaves them registered).
 */
@RunWith(AndroidJUnit4::class)
@FixMethodOrder(MethodSorters.NAME_ASCENDING)
class LeakedAppCallbacksTest {
  private val context = InstrumentationRegistry.getInstrumentation().targetContext

  private fun leak() {
    assumeTrue(limits != null)
    AppMonitor(context, "itself").start(left)
  }

  @Test
  fun t1_theFirstTestLeaks40() = leak()

  @Test
  fun t2_theSecondLeaks40More() = leak()

  @Test
  fun t3_theThirdIsRefused() {
    assumeTrue("the tests ran in processes of their own", limits == "strict" && left.size == 80)
    assertEquals("TooManyRequestsException", runCatching { leak() }.exceptionOrNull()?.javaClass?.simpleName)
  }

  companion object {
    private val limits = InstrumentationRegistry.getArguments().getString("limits")
    private val left = ArrayList<NetworkCallback>()

    @JvmStatic
    @AfterClass
    fun releaseAll() {
      if (limits == "strict") left.release()
    }
  }
}
