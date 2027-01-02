package dev.apksim.composeapp

import android.os.Binder
import android.view.SurfaceControlViewHost
import android.view.View
import android.widget.Button
import android.widget.FrameLayout
import androidx.test.core.app.ActivityScenario
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith

/** A view in a window of its own for another surface to show (Jetpack XR's panels, a remote process's views). */
@RunWith(AndroidJUnit4::class)
class SurfaceControlViewHostTest {
  @Test fun aHostedViewIsAttachedAndLaidOut() {
    ActivityScenario.launch(MainActivity::class.java).use { scenario ->
      lateinit var host: SurfaceControlViewHost
      lateinit var view: View
      scenario.onActivity { activity ->
        view = FrameLayout(activity).apply { addView(Button(activity).apply { text = "Hosted" }) }
        host = SurfaceControlViewHost(activity, activity.display!!, Binder())
        host.setView(view, 300, 200)
        assertNotNull(host.surfacePackage)
      }
      InstrumentationRegistry.getInstrumentation().waitForIdleSync()
      Thread.sleep(200)
      scenario.onActivity {
        assertTrue("attached", view.isAttachedToWindow)
        assertEquals(300 to 200, view.width to view.height)
        host.relayout(400, 100)
      }
      Thread.sleep(200)
      scenario.onActivity {
        assertEquals(400 to 100, view.width to view.height)
        host.release()
      }
    }
  }
}
