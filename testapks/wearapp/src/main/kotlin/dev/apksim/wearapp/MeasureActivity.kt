package dev.apksim.wearapp

import android.app.Activity
import android.os.Bundle
import android.view.Gravity
import android.widget.Button
import android.widget.LinearLayout
import android.widget.TextView
import androidx.health.services.client.HealthServices
import androidx.health.services.client.MeasureCallback
import androidx.health.services.client.data.Availability
import androidx.health.services.client.data.DataPointContainer
import androidx.health.services.client.data.DataType
import androidx.health.services.client.data.DeltaDataType
import androidx.health.services.client.data.HeartRateAccuracy

/** Health Services' MeasureClient, as scripts/health-services-check.sh reads it: one line per thing the client said. */
class MeasureActivity : Activity() {
  private val client by lazy { HealthServices.getClient(this).measureClient }
  private val lines = mutableMapOf<String, TextView>()
  private var readings = 0

  private val heartRate = object : MeasureCallback {
    override fun onRegistered() = show("registered", "yes")
    override fun onRegistrationFailed(throwable: Throwable) = show("registered", describe(throwable))
    override fun onAvailabilityChanged(dataType: DeltaDataType<*, *>, availability: Availability) =
      show("availability", "${dataType.name} $availability")

    override fun onDataReceived(data: DataPointContainer) {
      for (point in data.getData(DataType.HEART_RATE_BPM)) {
        readings++
        show("reading", "$readings: ${point.value} ${(point.accuracy as? HeartRateAccuracy)?.sensorStatus}")
      }
    }
  }

  private val unsupported = object : MeasureCallback {
    override fun onRegistered() = show("vo2max", "registered")
    override fun onRegistrationFailed(throwable: Throwable) = show("vo2max", describe(throwable))
    override fun onAvailabilityChanged(dataType: DeltaDataType<*, *>, availability: Availability) {}
    override fun onDataReceived(data: DataPointContainer) {}
  }

  override fun onCreate(savedInstanceState: Bundle?) {
    super.onCreate(savedInstanceState)
    val column = LinearLayout(this).apply {
      orientation = LinearLayout.VERTICAL
      gravity = Gravity.CENTER
    }
    for (name in listOf("can measure", "registered", "availability", "reading", "vo2max")) {
      lines[name] = TextView(this).apply { textSize = 10f }.also(column::addView)
    }
    val buttons = LinearLayout(this).apply { gravity = Gravity.CENTER }
    buttons.addView(button("Start") { client.registerMeasureCallback(DataType.HEART_RATE_BPM, heartRate) })
    buttons.addView(button("Stop") {
      val done = client.unregisterMeasureCallbackAsync(DataType.HEART_RATE_BPM, heartRate)
      done.addListener({ show("registered", "no") }, mainExecutor)
    })
    column.addView(buttons)
    setContentView(column)

    val capabilities = client.getCapabilitiesAsync()
    capabilities.addListener({
      show("can measure", runCatching { capabilities.get().supportedDataTypesMeasure.joinToString { it.name } }
        .getOrElse(::describe))
    }, mainExecutor)
    client.registerMeasureCallback(DataType.VO2_MAX, unsupported)
  }

  private fun button(label: String, onClick: () -> Unit) = Button(this).apply {
    text = label
    setOnClickListener { onClick() }
  }

  private fun show(name: String, value: String) {
    lines.getValue(name).text = "$name $value"
  }

  private fun describe(t: Throwable) = "${t.javaClass.simpleName} ${t.message}"
}
