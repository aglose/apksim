package dev.apksim.composeapp

import android.os.Bundle
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import dev.apksim.probe.DeviceProbe
import org.junit.Assume.assumeTrue
import org.junit.Test
import org.junit.runner.RunWith

/**
 * The device-difference probe (docs/conformance.md "Device-difference probe") in a test run: [DeviceProbe]'s values from the
 * target context. The same source (testapks/composeapp/probe/src/shared) runs in the `:probe` app, from the
 * application context and from an Activity. Prints one `probe.test.KEY=VALUE` line per value as instrumentation status and on
 * stdout, as `Target28Test#probe` does, and asserts nothing. `scripts/gen-device-probe.py` makes `device-probe-api37.tsv`
 * from an emulator's runs, `scripts/device-probe-check.py` compares apksim's runs with it. Both pass `-e deviceProbe true`; a
 * plain suite run skips it, as it has nothing to say there and would pay the getters' time limits.
 */
@RunWith(AndroidJUnit4::class)
class DeviceProbeTest {
  @Test
  fun probe() {
    assumeTrue("-e deviceProbe true", InstrumentationRegistry.getArguments().getString("deviceProbe") == "true")
    val instrumentation = InstrumentationRegistry.getInstrumentation()
    val lines = DeviceProbe.lines("test", DeviceProbe(instrumentation.targetContext).run())
    // In parts: a status goes through one binder transaction.
    for (part in lines.chunked(500)) {
      instrumentation.sendStatus(0, Bundle().apply { part.forEach { putString(it.substringBefore('='), it.substringAfter('=')) } })
    }
    // A test run on apksim has no watcher for the status bundle: the lines are printed as well (Target28Test#probe does too).
    lines.forEach(::println)
  }
}
