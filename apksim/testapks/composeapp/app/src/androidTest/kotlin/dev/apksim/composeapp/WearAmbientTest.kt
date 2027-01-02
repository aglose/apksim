package dev.apksim.composeapp

import android.app.Activity
import android.content.Context
import android.os.Build
import android.os.Handler
import android.os.Looper
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import java.lang.reflect.Proxy
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicReference
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.BeforeClass
import org.junit.Test
import org.junit.runner.RunWith

/** Exercises com.google.wear.Sdk, AmbientManager, and WearableActivityController lifecycle/destroy/reset. */
@RunWith(AndroidJUnit4::class)
class WearAmbientTest {

  companion object {
    @JvmStatic
    @BeforeClass
    fun onApksim() = assumeTrue(
      "apksim's wear-sdk stand-in",
      Build.FINGERPRINT == "robolectric" || Build.FINGERPRINT.startsWith("apksim/standalone/"),
    )
  }

  private fun runOnMain(block: () -> Unit) {
    if (Looper.myLooper() == Looper.getMainLooper()) {
      block()
      return
    }
    val err = AtomicReference<Throwable>()
    val latch = CountDownLatch(1)
    Handler(Looper.getMainLooper()).post {
      try {
        block()
      } catch (t: Throwable) {
        err.set(t)
      } finally {
        latch.countDown()
      }
    }
    assertTrue("main thread timed out", latch.await(5, TimeUnit.SECONDS))
    err.get()?.let { throw it }
  }

  private fun wacClass() = Class.forName("com.google.android.wearable.compat.WearableActivityController")

  private fun setAmbient(on: Boolean): Boolean =
    wacClass().getMethod("setAmbient", Boolean::class.javaPrimitiveType).invoke(null, on) as Boolean

  private fun isSystemAmbient(): Boolean =
    wacClass().getMethod("ambient").invoke(null) as Boolean

  @After
  fun tearDown() {
    runOnMain {
      wacClass().getMethod("reset").invoke(null)
    }
  }

  @Test
  fun sdkVersionAndPhoneFeatureGuard() {
    val sdk = Class.forName("com.google.wear.Sdk")
    val version = Class.forName("com.google.wear.Sdk\$VERSION")
    val versionCodes = Class.forName("com.google.wear.Sdk\$VERSION_CODES")
    val wearApiVersion = Class.forName("com.google.wear.WearApiVersion")
    val ambientManager = Class.forName("com.google.wear.services.ambient.AmbientManager")

    assertEquals(0, version.getField("WEAR_SDK_INT").getInt(null))
    assertEquals(0, version.getField("RELEASE").getInt(null))
    assertFalse(version.getMethod("isIncrementalRelease").invoke(null) as Boolean)
    assertFalse(sdk.getMethod("hasApiFeature", String::class.java).invoke(null, "wear.material3") as Boolean)
    assertNull(versionCodes.getMethod("lookup", String::class.java).invoke(null, "WEAR_VIC_1"))
    val isApiVersionAtLeast = sdk.getMethod("isApiVersionAtLeast", wearApiVersion)
    assertFalse(isApiVersionAtLeast.invoke(null, null) as Boolean)
    // An app reads these to ask for a version. A constant that is missing is a NoSuchFieldError there.
    for (name in listOf(
      "WEAR_TIRAMISU_1", "WEAR_TIRAMISU_2", "WEAR_TIRAMISU_3", "WEAR_TIRAMISU_4", "WEAR_UDC_1", "WEAR_VIC_1",
      "WEAR_BAKLAVA_0", "WEAR_BAKLAVA_1", "WEAR_CINNAMON_BUN_0", "WEAR_CINNAMON_BUN_1", "WEAR_CINNAMON_BUN_2",
    )) {
      val code = versionCodes.getField(name).get(null)
      assertNotNull(name, code)
      assertFalse(name, isApiVersionAtLeast.invoke(null, code) as Boolean)
    }

    val ctx = ApplicationProvider.getApplicationContext<Context>()
    val getWearManager = sdk.getMethod("getWearManager", Context::class.java, Class::class.java)
    // On a non-watch device, AmbientManager is not advertised; unknown managers always return null.
    assertNull(getWearManager.invoke(null, ctx, String::class.java))
    if (!ctx.packageManager.hasSystemFeature("android.hardware.type.watch")) {
      assertNull(getWearManager.invoke(null, ctx, ambientManager))
    } else {
      assertNotNull(getWearManager.invoke(null, ctx, ambientManager))
    }
  }

  @Test
  fun ambientManagerLifecycleNoDupDestroyAndReset() {
    val ambientManagerClass = Class.forName("com.google.wear.services.ambient.AmbientManager")
    val manager = ambientManagerClass.getField("INSTANCE").get(null)
    val listenerClass = Class.forName("com.google.wear.services.ambient.AmbientManager\$AmbientComponentListener")
    val transitionClass = Class.forName("com.google.wear.services.ambient.AmbientManager\$AmbientTransitionListener")
    val stateClass = Class.forName("com.google.wear.services.ambient.AmbientComponentState")
    val registryClass = Class.forName("com.google.wear.services.ambient.AmbientComponentState\$ActivityStateRegistry")
    val optionsClass = Class.forName("com.google.wear.services.ambient.AmbientOptions")
    val controllerClass = Class.forName("com.google.wear.services.ambient.AmbientManager\$Controller")

    val events = CopyOnWriteArrayList<String>()
    val destroyOnEnter = AtomicReference<Any?>()
    val listener = Proxy.newProxyInstance(listenerClass.classLoader, arrayOf(listenerClass)) { _, method, args ->
      when (method.name) {
        "onEnterAmbient" -> {
          val complete = args[1] as Boolean
          events.add("enter:$complete")
          destroyOnEnter.getAndSet(null)?.let { c ->
            controllerClass.getMethod("destroy").invoke(c)
          }
        }
        "onExitAmbient" -> events.add("exit")
        "onUpdateAmbient" -> events.add("update")
      }
      null
    }

    val ctx = ApplicationProvider.getApplicationContext<Context>()
    val registry = stateClass.getMethod("makeActivityStateRegistry").invoke(null)
    val options = optionsClass.getMethod(
      "makeActivityOptions",
      Activity::class.java,
      registryClass,
      listenerClass,
      transitionClass,
    ).invoke(null, null, registry, listener, null)

    val createController = ambientManagerClass.getMethod("createController", Context::class.java, optionsClass)
    val isComponentInAmbient = controllerClass.getMethod("isComponentInAmbient")
    val isSystemInAmbient = controllerClass.getMethod("isSystemInAmbient")
    val destroy = controllerClass.getMethod("destroy")
    val onResume = registryClass.getMethod("onResume")
    val onPause = registryClass.getMethod("onPause")

    runOnMain {
      val controller = createController.invoke(manager, ctx, options)
      onResume.invoke(registry)

      assertTrue(setAmbient(true))
      assertEquals(listOf("enter:true"), events)
      assertTrue(isComponentInAmbient.invoke(controller) as Boolean)
      assertTrue(isSystemInAmbient.invoke(controller) as Boolean)

      // Repeated ambient on must not duplicate onEnterAmbient.
      assertFalse(setAmbient(true))
      assertEquals(listOf("enter:true"), events)

      assertTrue(setAmbient(false))
      assertEquals(listOf("enter:true", "exit"), events)
      assertFalse(isComponentInAmbient.invoke(controller) as Boolean)

      // Paused activity defers ambient delivery until resumed.
      onPause.invoke(registry)
      assertFalse(setAmbient(true))
      assertEquals(listOf("enter:true", "exit"), events)
      onResume.invoke(registry)
      assertEquals(listOf("enter:true", "exit", "enter:true"), events)

      // Destroy removes controller from registry and suppresses further callbacks.
      destroy.invoke(controller)
      assertFalse(isComponentInAmbient.invoke(controller) as Boolean)
      setAmbient(false)
      onPause.invoke(registry)
      onResume.invoke(registry)
      assertEquals(listOf("enter:true", "exit", "enter:true"), events)

      // Destroy from inside onEnterAmbient leaves controller inactive and cleared.
      val controller2 = createController.invoke(manager, ctx, options)
      destroyOnEnter.set(controller2)
      assertTrue(setAmbient(true))
      assertFalse(isComponentInAmbient.invoke(controller2) as Boolean)
      assertFalse(setAmbient(false))

      // Reset clears global ambient state.
      setAmbient(true)
      assertTrue(isSystemAmbient())
      wacClass().getMethod("reset").invoke(null)
      assertFalse(isSystemAmbient())
    }
  }
}
