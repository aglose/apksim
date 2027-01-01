package dev.apksim.wearapp

import android.app.Activity
import android.hardware.Sensor
import android.hardware.SensorEvent
import android.hardware.SensorEventListener
import android.hardware.SensorManager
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

/**
 * Health Services' MeasureClient beside the watch's own heart rate and off-body sensors, as scripts/health-services-check.sh
 * reads them: one line per thing they said.
 */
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

  private val sensors = object : SensorEventListener {
    override fun onSensorChanged(event: SensorEvent) {
      if (event.sensor.type == Sensor.TYPE_HEART_RATE) show("sensor", "${event.values[0]} accuracy ${event.accuracy}")
      else show("worn", "${event.values[0]}")
    }

    override fun onAccuracyChanged(sensor: Sensor, accuracy: Int) {}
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
    for (name in listOf("can measure", "registered", "availability", "reading", "sensor", "worn", "vo2max")) {
      lines[name] = TextView(this).apply { textSize = 10f }.also(column::addView)
    }
    val buttons = LinearLayout(this).apply { gravity = Gravity.CENTER }
    buttons.addView(button("Start") {
      client.registerMeasureCallback(DataType.HEART_RATE_BPM, heartRate)
      listen(Sensor.TYPE_HEART_RATE)  // null without the permission
    })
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
    listen(Sensor.TYPE_LOW_LATENCY_OFFBODY_DETECT)
  }

  private fun listen(type: Int) {
    val manager = getSystemService(SensorManager::class.java)
    manager.getDefaultSensor(type)?.let { manager.registerListener(sensors, it, SensorManager.SENSOR_DELAY_NORMAL) }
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
