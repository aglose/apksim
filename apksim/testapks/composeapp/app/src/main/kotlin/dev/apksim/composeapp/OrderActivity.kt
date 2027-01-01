package dev.apksim.composeapp

import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.util.Log
import android.widget.TextView
import androidx.appcompat.app.AppCompatActivity
import androidx.fragment.app.Fragment

/**
 * apksim://order?order1.resume=next,finish: an AppCompat activity with a fragment that finishes, starts or makes itself again in
 * a lifecycle callback (issue 1845: one destroyed twice ended with "FragmentManager has been destroyed"). Each query
 * parameter is an activity and its callback, and its value what to do there, once ([act]). The activities are order1,
 * order2, ..., next1, ... and other1, ... as they are made. [events] and the log ("Order") have what each one's callbacks were. A
 * "destroy*" is one to be made again, and a "!" follows a callback in which isDestroyed is not what a device says.
 */
open class OrderActivity : AppCompatActivity() {
  private lateinit var label: String

  private fun on(callback: String) {
    var said = callback
    if (callback == "destroy" && isChangingConfigurations) said += "*"
    if (isDestroyed != (callback == "destroy")) said += "!"
    events += label to said
    Log.i("Order", "$label $said")
    steps.remove("$label.$callback")?.let { act(it) }
  }

  /** ACTIONS, separated by commas, in order. */
  fun act(actions: String) {
    for (action in actions.split(',')) when (action) {
      "finish" -> finish()
      "affinity" -> finishAffinity()
      "task" -> finishAndRemoveTask()
      "home" -> moveTaskToBack(true)
      "recreate" -> recreate()
      "next" -> startActivity(Intent(this, OrderNextActivity::class.java))
      "other" -> startActivity(Intent(this, OrderOtherActivity::class.java))
      "result" -> @Suppress("DEPRECATION") startActivityForResult(Intent(this, OrderNextActivity::class.java), 1)
      "otherResult" -> @Suppress("DEPRECATION") startActivityForResult(Intent(this, OrderOtherActivity::class.java), 1)
      "ok" -> setResult(RESULT_OK)
      "child" -> made.values.first().finishActivity(1) // what the first one, or the one made in its place, asked a result of
      "again" -> startActivity(Intent(this, OrderActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP))
      "up" -> startActivity(Intent(this, OrderActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP))
      "parent" -> navigateUpTo(Intent(this, OrderActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP))
      "clear" -> startActivity(Intent(this, OrderNextActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TASK))
      else -> error("no action $action")
    }
  }

  override fun onCreate(savedInstanceState: Bundle?) {
    super.onCreate(savedInstanceState)
    intent.data?.let(::plan)
    val kind = when (this) { is OrderNextActivity -> "next"; is OrderOtherActivity -> "other"; else -> "order" }
    label = kind + (made.keys.count { it.startsWith(kind) } + 1)
    made[label] = this
    if (Build.VERSION.SDK_INT >= 31) splashScreen.setOnExitAnimationListener { it.remove() }
    setContentView(TextView(this).apply { text = label })
    if (savedInstanceState == null) supportFragmentManager.beginTransaction().add(Fragment(), "part").commit()
    on("create")
  }

  override fun onRestart() { super.onRestart(); on("restart") }
  override fun onStart() { super.onStart(); on("start") }
  override fun onPostCreate(savedInstanceState: Bundle?) { super.onPostCreate(savedInstanceState); on("postCreate") }
  override fun onResume() { super.onResume(); on("resume") }
  override fun onPostResume() { super.onPostResume(); on("postResume") }
  override fun onPause() { super.onPause(); on("pause") }
  override fun onStop() { super.onStop(); on("stop") }
  override fun onDestroy() { super.onDestroy(); on("destroy") }
  override fun onNewIntent(intent: Intent) { super.onNewIntent(intent); on("newIntent") }

  @Deprecated("Deprecated in Java")
  override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
    @Suppress("DEPRECATION") super.onActivityResult(requestCode, resultCode, data)
    on(if (resultCode == RESULT_OK) "resultOk" else "result")
  }

  companion object {
    val events = mutableListOf<Pair<String, String>>()
    val made = linkedMapOf<String, OrderActivity>()
    private val steps = mutableMapOf<String, String>()
    private var planned: Uri? = null

    /** One that is made again has the same address, and no saved state if it had finished. */
    fun plan(uri: Uri) {
      if (uri == planned && made.isNotEmpty()) return
      planned = uri
      made.clear()
      steps.clear()
      for (at in uri.queryParameterNames) steps[at] = uri.getQueryParameter(at)!!
    }
  }
}

/** The activity that [OrderActivity] starts. */
class OrderNextActivity : OrderActivity()

/** The same with a task affinity of its own. */
class OrderOtherActivity : OrderActivity()
