package dev.apksim.composeapp

import android.app.Activity
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.ServiceConnection
import android.os.IBinder
import android.os.ParcelFileDescriptor
import dev.apksim.peer.IPeerCallback
import dev.apksim.peer.IPeerService
import androidx.activity.compose.setContent
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawingPadding
import androidx.compose.material3.Button
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp

/**
 * apksim://crossapp: another app's activities, when apksim runs several apps (`apksim os`, docs/multi-app.md phase 3,
 * scripts/crossapp-check.py). The peer fixture (testapks/composeapp/peer, dev.apksim.peer) is named in this app's
 * <queries>, so its PackageManager shows it.
 *
 * - "peer installed": whether PackageManager knows dev.apksim.peer.
 * - "Ask the peer": startActivityForResult with the peer's dev.apksim.peer.ANSWER action (an implicit intent); the
 *   "answer" line shows the result code and the peer's answer.
 * - "Ask a hidden activity": an explicit intent for the peer's activity that is not exported, which must be refused
 *   (answer: cancelled).
 * - "Open the peer": a plain startActivity of the peer's launcher activity.
 *
 * Its service, across apps (phase 4): the peer's PeerService answers IPeerService, the AIDL interface both apps
 * compile (peer/src/main/aidl).
 * - "Bind the service": bindService with dev.apksim.peer.BIND; the "service" line says connected, then
 *   disconnected when the peer's app ends (onServiceDisconnected, and onBindingDied after it), and "peer died" says
 *   whether this app's own linkToDeath was told.
 * - "Call the service", on a worker thread as an app would: add (a return value), greet (strings both ways), ping (a
 *   one-way call whose callback, a binder of this app, the peer calls back), echo (this app's binder handed back
 *   must be the same object, not a proxy), then 10,000 calls of add: the "latency" line is the mean per call.
 *   The "files" line: openNote returns a ParcelFileDescriptor of the peer's own file, which this app reads; readFile
 *   hands the peer one of this app's files, opened here and read 4 bytes in, which the peer reads from there on.
 * - "Bind a private one": the peer's PrivateService is not exported, so the bind throws SecurityException.
 * - "Unbind": unbindService; no onServiceDisconnected, as on a device.
 */
class CrossAppActivity : androidx.activity.ComponentActivity() {
  private var answer by mutableStateOf("none yet")
  private var service by mutableStateOf("not bound")
  private var calls by mutableStateOf("none yet")
  private var callback by mutableStateOf("none yet")
  private var latency by mutableStateOf("not measured")
  private var files by mutableStateOf("none yet")
  private var privateBind by mutableStateOf("not tried")
  private var peerDied by mutableStateOf("no")
  @Volatile private var peer: IPeerService? = null
  private var bound = false  // bindService said yes: unbindService is owed, even after the binding died
  private var linked: IBinder? = null
  private val death = IBinder.DeathRecipient { runOnUiThread { peerDied = "yes" } }

  private val connection = object : ServiceConnection {
    override fun onServiceConnected(name: ComponentName, binder: IBinder) {
      peer = IPeerService.Stub.asInterface(binder)
      service = "connected to ${name.shortClassName}"
      linked = binder
      binder.linkToDeath(death, 0)
    }

    override fun onServiceDisconnected(name: ComponentName) {
      peer = null
      service = "disconnected"
    }

    override fun onBindingDied(name: ComponentName) {
      service = "disconnected, binding died"
    }
  }

  private val pong = object : IPeerCallback.Stub() {
    override fun pong(n: Int, from: String) {
      // On one of this app's binder threads, as on a device.
      val where = if (android.os.Looper.myLooper() == android.os.Looper.getMainLooper()) "main thread" else "binder thread"
      runOnUiThread { callback = "$n from $from on a $where" }
    }
  }

  private fun callService() {
    val p = peer ?: run { calls = "not bound"; return }
    calls = "calling"
    Thread({
      val text = try {
        val sum = p.add(6, 7)
        val hello = p.greet("test app")
        p.ping(1, pong)
        val same = p.echo(pong) === pong
        val note = ParcelFileDescriptor.AutoCloseInputStream(p.openNote()).use { String(it.readBytes()) }
        val mine = java.io.File(cacheDir, "for-peer.txt").apply { writeText("skipHello from the test app") }
        val given = ParcelFileDescriptor.open(mine, ParcelFileDescriptor.MODE_READ_ONLY)
        java.io.FileInputStream(given.fileDescriptor).skip(4)  // the offset goes with the descriptor
        val read = given.use { p.readFile(it) }
        runOnUiThread { files = "$note, peer read: $read" }
        val n = 10_000
        val start = System.nanoTime()
        var total = 0L
        for (i in 0 until n) total += p.add(i, 1)
        val each = (System.nanoTime() - start) / 1000.0 / n
        val check = total == n.toLong() * (n - 1) / 2 + n
        runOnUiThread { latency = String.format(java.util.Locale.ROOT, "%d calls, %.1f us each%s", n, each, if (check) "" else ", WRONG SUM") }
        "add 13=${sum == 13}, $hello, echo same=$same"
      } catch (e: Exception) {
        "failed: $e"
      }
      runOnUiThread { calls = text }
    }, "crossapp-calls").start()
  }

  private val ask = registerForActivityResult(ActivityResultContracts.StartActivityForResult()) { r ->
    answer = if (r.resultCode == Activity.RESULT_OK) {
      "ok, ${r.data?.getStringExtra("answer")} from ${r.data?.getStringExtra("from")}"
    } else {
      "cancelled"
    }
  }

  override fun onCreate(savedInstanceState: android.os.Bundle?) {
    super.onCreate(savedInstanceState)
    val installed = try {
      packageManager.getPackageInfo(PEER, 0)
      "yes"
    } catch (e: Exception) {
      "no"
    }
    setContent {
      MaterialTheme {
        Surface(Modifier.fillMaxSize()) {
          Column(Modifier.safeDrawingPadding().verticalScroll(rememberScrollState()).padding(24.dp)) {
            Text("Another app", style = MaterialTheme.typography.headlineMedium)
            Text("peer installed: $installed", Modifier.padding(top = 16.dp))
            Text("answer: $answer", Modifier.padding(top = 8.dp))
            Button({ answer = "asking"; ask.launch(Intent("$PEER.ANSWER").putExtra("question", "six times seven?")) }, Modifier.fillMaxWidth().padding(top = 24.dp)) {
              Text("Ask the peer")
            }
            OutlinedButton({ answer = "asking"; ask.launch(Intent().setComponent(ComponentName(PEER, "$PEER.SecretActivity"))) }, Modifier.fillMaxWidth().padding(top = 8.dp)) {
              Text("Ask a hidden activity")
            }
            OutlinedButton({ startActivity(Intent().setComponent(ComponentName(PEER, "$PEER.MainActivity"))) }, Modifier.fillMaxWidth().padding(top = 8.dp)) {
              Text("Open the peer")
            }
            Text("Its service", style = MaterialTheme.typography.titleMedium, modifier = Modifier.padding(top = 24.dp))
            Text("service: $service", Modifier.padding(top = 8.dp))
            Text("calls: $calls", Modifier.padding(top = 4.dp))
            Text("callback: $callback", Modifier.padding(top = 4.dp))
            Text("latency: $latency", Modifier.padding(top = 4.dp))
            Text("files: $files", Modifier.padding(top = 4.dp))
            Text("private service: $privateBind", Modifier.padding(top = 4.dp))
            Text("peer died: $peerDied", Modifier.padding(top = 4.dp))
            Row(Modifier.fillMaxWidth().padding(top = 16.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
              Button({
                if (!bound) {
                  bound = bindService(Intent("$PEER.BIND").setPackage(PEER), connection, Context.BIND_AUTO_CREATE)
                  service = if (bound) "binding" else "refused"
                }
              }, Modifier.weight(1f)) {
                Text("Bind the service")
              }
              OutlinedButton({
                if (bound) unbindService(connection)
                bound = false
                linked?.unlinkToDeath(death, 0)  // so "peer died" is about the next binding only
                linked = null
                peerDied = "no"
                peer = null
                service = "unbound"
              }, Modifier.weight(1f)) {
                Text("Unbind")
              }
            }
            Row(Modifier.fillMaxWidth().padding(top = 8.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
              OutlinedButton({ callService() }, Modifier.weight(1f)) {
                Text("Call the service")
              }
              OutlinedButton({
                privateBind = try {
                  val ok = bindService(Intent().setComponent(ComponentName(PEER, "$PEER.PrivateService")), object : ServiceConnection {
                    override fun onServiceConnected(name: ComponentName, binder: IBinder) {}
                    override fun onServiceDisconnected(name: ComponentName) {}
                  }, Context.BIND_AUTO_CREATE)
                  if (ok) "bound, which a device refuses" else "not found"
                } catch (e: SecurityException) {
                  "refused"
                }
              }, Modifier.weight(1f)) {
                Text("Bind a private one")
              }
            }
          }
        }
      }
    }
  }

  private companion object {
    const val PEER = "dev.apksim.peer"
  }
}
