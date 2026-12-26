package dev.apksim.composeapp

import android.app.job.JobInfo
import android.app.job.JobParameters
import android.app.job.JobScheduler
import android.app.job.JobService
import android.app.job.JobWorkItem
import android.content.ComponentName
import android.content.Intent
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
    for (name in listOf("d", "e")) getSystemService(JobScheduler::class.java).enqueue(job, JobWorkItem(Intent(name)))
  }
}

/** A plain Service whose binder is a JobServiceEngine's, which libraries still ship. */
@Suppress("DEPRECATION")
class WorkIntentService : androidx.core.app.JobIntentService() {
  override fun onHandleWork(intent: Intent) {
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
