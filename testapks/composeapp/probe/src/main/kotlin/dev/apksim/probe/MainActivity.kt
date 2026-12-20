package dev.apksim.probe

import android.app.Activity
import android.os.Bundle
import android.widget.TextView
import java.io.File

/**
 * Reads the device-difference probe from the application context and from this activity once the window is up, writes the
 * values to files/probe.txt (a device: `run-as dev.apksim.probe cat files/probe.txt`) and to stdout (apksim), with a
 * last line `probe.done=COUNT`, and ends the process: the run needs nobody to stop it.
 */
class MainActivity : Activity() {
  private var started = false

  override fun onCreate(savedInstanceState: Bundle?) {
    super.onCreate(savedInstanceState)
    setContentView(TextView(this).apply { text = "Reading the device" })
  }

  override fun onResume() {
    super.onResume()
    if (started) return
    started = true
    // After the first frames: the window has its insets and the focus.
    window.decorView.postDelayed({ Thread(::probe, "probe-run").start() }, 1000)
  }

  private fun probe() {
    val lines = ArrayList<String>()
    // Each context's values as soon as they are read, so that a run that ends early says how far it came.
    for ((name, context) in listOf("app" to applicationContext, "activity" to this)) {
      val values = DeviceProbe.lines(name, DeviceProbe(context).run())
      println(values.joinToString("\n"))
      lines += values
    }
    println("probe.done=${lines.size}")
    val text = (lines + "probe.done=${lines.size}").joinToString("\n", postfix = "\n")
    val part = File(filesDir, "probe.part")
    part.writeText(text)
    part.renameTo(File(filesDir, "probe.txt"))
    System.out.flush()
    runOnUiThread {
      finishAndRemoveTask()
      Runtime.getRuntime().exit(0)
    }
  }
}
