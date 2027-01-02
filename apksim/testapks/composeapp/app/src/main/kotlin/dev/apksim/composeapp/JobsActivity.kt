package dev.apksim.composeapp

import android.app.job.JobInfo
import android.app.job.JobParameters
import android.app.job.JobScheduler
import android.app.job.JobService
import android.app.job.JobWorkItem
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.os.PersistableBundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.Button
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.mutableStateListOf
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp

/** What each service was given, as NAME#DELIVERY: item a delivered for the first time is a#1. */
private val byIntentService = mutableStateListOf<String>()
private val byJobService = mutableStateListOf<String>()
private val interrupted = mutableStateListOf<String>()

/** apksim://jobs: work enqueued (JobScheduler.enqueue) for a JobIntentService and for a JobService. */
class JobsActivity : ComponentActivity() {
  override fun onCreate(savedInstanceState: android.os.Bundle?) {
    super.onCreate(savedInstanceState)
    setContent {
      MaterialTheme {
        Surface(Modifier.fillMaxSize()) {
          Column(Modifier.padding(24.dp)) {
            Text("Jobs", style = MaterialTheme.typography.titleLarge)
            Button({ enqueue() }) { Text("Enqueue") }
            Text("intent service: ${byIntentService.joinToString(" ")}")
            Text("job service: ${byJobService.joinToString(" ")}")
            Button({ interrupt() }) { Text("Interrupt") }
            Text("interrupted: ${interrupted.sorted().joinToString(" ")}")
          }
        }
      }
    }
  }

  @Suppress("DEPRECATION")
  private fun enqueue() {
    for (name in listOf("a", "b", "c")) {
      androidx.core.app.JobIntentService.enqueueWork(this, WorkIntentService::class.java, 71, Intent(name))
    }
    val job = JobInfo.Builder(72, ComponentName(this, WorkJobService::class.java)).setOverrideDeadline(0).build()
    val twice = JobWorkItem(Intent("d"))
    for (item in listOf(twice, twice, JobWorkItem(Intent("e")))) getSystemService(JobScheduler::class.java).enqueue(job, item)
  }
}

/** The jobs of InterruptedJobService: one is left unfinished, one cancelled and one replaced while an item of it is out. */
private const val LEFT = 73
private const val CANCELLED = 74
private const val REPLACED = 75

/** Due at the same time, in this order: as the first starts, it schedules another job in place of the second. */
private const val REPLACES = 76
private const val NOT_YET_RUN = 77

private fun interruptedJob(c: Context, id: Int, name: String = "") = JobInfo.Builder(id, ComponentName(c, InterruptedJobService::class.java)).setOverrideDeadline(0)
  .setExtras(PersistableBundle().apply { putString("name", name) }).build()

private fun Context.interrupt() {
  val jobs = getSystemService(JobScheduler::class.java)
  for ((id, name) in listOf(LEFT to "f", LEFT to "never", CANCELLED to "g", REPLACED to "i")) jobs.enqueue(interruptedJob(this, id), JobWorkItem(Intent(name)))
  jobs.schedule(interruptedJob(this, REPLACES))
  jobs.enqueue(interruptedJob(this, NOT_YET_RUN, "-old"), JobWorkItem(Intent("l")))
}

/** What a device does with the work of a job that ends before all of it is completed: apksim://jobs, "Interrupt". */
class InterruptedJobService : JobService() {
  override fun onStartJob(params: JobParameters): Boolean {
    val jobs = getSystemService(JobScheduler::class.java)
    if (params.jobId == REPLACES) {
      jobs.schedule(interruptedJob(this, NOT_YET_RUN, "-new"))  // which gets the work, and is the one that runs
      return false
    }
    Thread {
      while (true) {
        val work = params.dequeueWork() ?: break
        interrupted += "${work.intent.action}${params.extras.getString("name")}#${work.deliveryCount}"
        when {
          work.intent.action == "f" -> {  // its work goes with it, and what comes right after is another job's
            jobFinished(params, false)
            jobs.enqueue(interruptedJob(this, LEFT), JobWorkItem(Intent("k")))
            return@Thread
          }
          work.intent.action == "g" -> {  // so does a cancelled job's; the next job of that id is another
            jobs.cancel(CANCELLED)
            jobs.enqueue(interruptedJob(this, CANCELLED), JobWorkItem(Intent("h")))
          }
          work.intent.action == "i" && work.deliveryCount == 1 -> jobs.schedule(interruptedJob(this, REPLACED))  // which gets it again
        }
        params.completeWork(work)
      }
    }.start()
    return true
  }

  override fun onStopJob(params: JobParameters) = false
}

/** A plain Service whose binder is a JobServiceEngine's, which libraries still ship. */
@Suppress("DEPRECATION")
class WorkIntentService : androidx.core.app.JobIntentService() {
  override fun onHandleWork(intent: Intent) {
    android.util.Log.i("WorkIntentService", "handled " + intent.action)
    byIntentService += "${intent.action}#1"  // (it keeps the JobWorkItem, and its delivery count, to itself)
  }
}

/** Takes its work off the main thread until there is none, which ends the job: it never calls jobFinished. */
class WorkJobService : JobService() {
  override fun onStartJob(params: JobParameters): Boolean {
    Thread {
      while (true) {
        val work = params.dequeueWork() ?: break
        byJobService += "${work.intent.action}#${work.deliveryCount}"
        params.completeWork(work)
      }
    }.start()
    return true
  }

  override fun onStopJob(params: JobParameters) = true
}
