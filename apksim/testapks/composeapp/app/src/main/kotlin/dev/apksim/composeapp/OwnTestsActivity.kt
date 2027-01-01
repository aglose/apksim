package dev.apksim.composeapp

import android.app.Activity
import android.os.Bundle
import android.widget.TextView
import java.net.InetAddress
import java.net.ServerSocket
import java.util.concurrent.FutureTask
import kotlin.concurrent.thread

/**
 * An app that has its tests itself: it gives their names, and runs the one it is asked for, over a socket on localhost
 * (the extra "port"). Each answer comes from the main thread. Nothing closes the socket but the end of the process
 * (OwnTestsActivityTest).
 */
class OwnTestsActivity : Activity() {
  private lateinit var text: TextView
  private var ran = 0

  override fun onCreate(savedInstanceState: Bundle?) {
    super.onCreate(savedInstanceState)
    text = TextView(this)
    setContentView(text)
    val server = ServerSocket(intent.getIntExtra("port", 0), 50, InetAddress.getLoopbackAddress())
    thread(isDaemon = true) {
      while (true) server.accept().use { client ->
        val question = client.getInputStream().bufferedReader().readLine()
        val answer = FutureTask { answer(question) }
        runOnUiThread(answer)
        client.getOutputStream().write("${answer.get()}\n".toByteArray())
      }
    }
  }

  private fun answer(question: String): String {
    if (question == "list") return "first,second,third"
    ran++
    text.text = question
    return "$ran $question"
  }
}
