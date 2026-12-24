package dev.apksim.wearapp

import android.app.Activity
import android.os.Bundle
import android.view.Gravity
import android.view.ViewGroup
import android.widget.Button
import android.widget.LinearLayout
import android.widget.TextView
import androidx.health.services.client.ExerciseUpdateCallback
import androidx.health.services.client.HealthServices
import androidx.health.services.client.data.Availability
import androidx.health.services.client.data.ComparisonType
import androidx.health.services.client.data.DataType
import androidx.health.services.client.data.DataTypeCondition
import androidx.health.services.client.data.ExerciseConfig
import androidx.health.services.client.data.ExerciseGoal
import androidx.health.services.client.data.ExerciseLapSummary
import androidx.health.services.client.data.ExerciseType
import androidx.health.services.client.data.ExerciseUpdate
import androidx.health.services.client.data.WarmUpConfig
import com.google.common.util.concurrent.ListenableFuture

/** Health Services' ExerciseClient, as scripts/health-services-check.sh reads it: a walk, and what the client said of it. */
class ExerciseActivity : Activity() {
  private val client by lazy { HealthServices.getClient(this).exerciseClient }
  private val lines = mutableMapOf<String, TextView>()
  private var steps = 0L
  private var reached = mutableListOf<String>()
  private var update: ExerciseUpdate? = null

  private val callback = object : ExerciseUpdateCallback {
    override fun onRegistered() {}
    override fun onRegistrationFailed(throwable: Throwable) = show("state", describe(throwable))
    override fun onAvailabilityChanged(dataType: DataType<*, *>, availability: Availability) =
      show(if (dataType == DataType.LOCATION) "gps" else "heart", "$availability")

    override fun onLapSummaryReceived(lapSummary: ExerciseLapSummary) =
      show("lap", "${lapSummary.lapCount}: ${lapSummary.lapMetrics.getData(DataType.STEPS_TOTAL)?.total} steps")

    override fun onExerciseUpdateReceived(update: ExerciseUpdate) {
      this@ExerciseActivity.update = update
      val m = update.latestMetrics
      steps += m.getData(DataType.STEPS).sumOf { it.value }
      show("state", "${update.exerciseStateInfo.state} ${update.exerciseStateInfo.endReason}")
      show("steps", "$steps of ${m.getData(DataType.STEPS_TOTAL)?.total}")
      show("walked", "%.0f m, %.0f kcal".format(m.getData(DataType.DISTANCE_TOTAL)?.total, m.getData(DataType.CALORIES_TOTAL)?.total))
      show("climbed", "%.0f m, %.0f down, %.0f floors".format(m.getData(DataType.ELEVATION_GAIN_TOTAL)?.total,
        m.getData(DataType.ELEVATION_LOSS_TOTAL)?.total, m.getData(DataType.FLOORS_TOTAL)?.total))
      show("fast", listOf(m.getData(DataType.SPEED).lastOrNull()?.value, m.getData(DataType.PACE).lastOrNull()?.value,
        m.getData(DataType.STEPS_PER_MINUTE).lastOrNull()?.value, m.getData(DataType.ABSOLUTE_ELEVATION).lastOrNull()?.value,
        m.getData(DataType.SPEED_STATS)?.max).joinToString())
      m.getData(DataType.HEART_RATE_BPM_STATS)?.let { show("bpm", "%.0f to %.0f".format(it.min, it.max)) }
      m.getData(DataType.LOCATION).lastOrNull()?.let { show("at", "%.4f %.4f".format(it.value.latitude, it.value.longitude)) }
      for (g in update.latestAchievedGoals) reached += "${g.dataTypeCondition.dataType.name} ${g.dataTypeCondition.threshold}"
      for (s in update.latestMilestoneMarkerSummaries) {
        reached += "milestone ${s.achievedGoal.dataTypeCondition.threshold} after ${s.summaryMetrics.getData(DataType.DISTANCE_TOTAL)?.total} m " +
          "and ${s.summaryMetrics.getData(DataType.STEPS_TOTAL)?.total} steps"
      }
      if (reached.isNotEmpty()) show("reached", reached.joinToString())
    }
  }

  override fun onCreate(savedInstanceState: Bundle?) {
    super.onCreate(savedInstanceState)
    val column = LinearLayout(this).apply {
      orientation = LinearLayout.VERTICAL
      gravity = Gravity.CENTER
    }
    for (name in listOf("can", "said", "state", "heart", "gps", "steps", "walked", "climbed", "fast", "bpm", "at", "lap", "reached")) {
      lines[name] = TextView(this).apply { textSize = 7f }.also(column::addView)
    }
    column.addView(row("Prepare" to {
      client.prepareExerciseAsync(WarmUpConfig(ExerciseType.WALKING, setOf(DataType.HEART_RATE_BPM, DataType.LOCATION)))
    }, "Start" to { client.startExerciseAsync(walk) }, "End" to client::endExerciseAsync))
    column.addView(row("Pause" to client::pauseExerciseAsync, "Resume" to client::resumeExerciseAsync, "Lap" to client::markLapAsync,
      "Auto" to { client.overrideAutoPauseAndResumeForActiveExerciseAsync(true) },
      "Goal" to { client.addGoalToActiveExerciseAsync(ExerciseGoal.createOneTimeGoal(over(DataType.CALORIES_TOTAL, 50.0))) }))
    setContentView(column)

    client.setUpdateCallback(callback)
    val capabilities = client.getCapabilitiesAsync()
    capabilities.addListener({
      show("can", runCatching {
        val walking = capabilities.get().getExerciseTypeCapabilities(ExerciseType.WALKING)
        "${walking.supportedDataTypes.size} types, goals ${walking.supportedGoals.size}, " +
          "exercises ${capabilities.get().supportedExerciseTypes.size}"
      }.getOrElse(::describe))
    }, mainExecutor)
  }

  private val walk = ExerciseConfig(
    ExerciseType.WALKING,
    setOf(DataType.HEART_RATE_BPM, DataType.HEART_RATE_BPM_STATS, DataType.LOCATION, DataType.STEPS, DataType.STEPS_TOTAL,
      DataType.DISTANCE_TOTAL, DataType.CALORIES_TOTAL, DataType.FLOORS_TOTAL, DataType.ELEVATION_GAIN_TOTAL,
      DataType.ELEVATION_LOSS_TOTAL, DataType.SPEED, DataType.SPEED_STATS, DataType.PACE, DataType.STEPS_PER_MINUTE, DataType.ABSOLUTE_ELEVATION),
    isAutoPauseAndResumeEnabled = false,
    isGpsEnabled = true,
    exerciseGoals = listOf(
      ExerciseGoal.createOneTimeGoal(over(DataType.STEPS_TOTAL, 100L)),
      ExerciseGoal.createMilestone(over(DataType.DISTANCE_TOTAL, 1000.0), 1000.0),
    ),
  )

  private fun <T : Number> over(type: androidx.health.services.client.data.AggregateDataType<T, *>, threshold: T) =
    DataTypeCondition(type, threshold, ComparisonType.GREATER_THAN_OR_EQUAL)

  /** Buttons that each make one call and show whether it succeeded. */
  private fun row(vararg calls: Pair<String, () -> ListenableFuture<Void>>) = LinearLayout(this).apply {
    gravity = Gravity.CENTER
    for ((label, call) in calls) {
      addView(Button(context).apply {
        text = label
        textSize = 8f
        minWidth = 0
        minimumWidth = 0
        minHeight = 0
        minimumHeight = 0
        setOnClickListener {
          val done = call()
          done.addListener({ show("said", "$label " + runCatching { done.get(); "ok" }.getOrElse(::describe)) }, mainExecutor)
        }
      }, LinearLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT))
    }
  }

  private fun show(name: String, value: String) {
    lines.getValue(name).text = "$name $value"
  }

  private fun describe(t: Throwable): String = (t.cause ?: t).let { "${it.javaClass.simpleName} ${it.message}" }
}
