package dev.apksim.composeapp

import android.content.ContentUris
import android.content.ContentValues
import android.content.Context
import android.database.sqlite.SQLiteDatabase
import android.os.Environment
import android.provider.MediaStore
import android.provider.Settings
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.Button
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.unit.dp
import java.io.File
import java.nio.file.Files

/**
 * apksim://slot: what outlives the app's process on a device besides its own data, external storage and the Settings
 * providers (issues 82 and 84). "Write" puts a Settings.Global value and a file in /sdcard, and saves a download through MediaStore; the next launch of the same
 * data slot must see both from Application.onCreate on ("at app start", recorded by ComposeApp), and a --fresh launch
 * neither. `seed` is a value only apksim's `--setting global:apksim_slot_seed=...` sets. scripts/slot-check.sh drives it.
 */
class SlotStateActivity : ComponentActivity() {
  override fun onCreate(savedInstanceState: android.os.Bundle?) {
    super.onCreate(savedInstanceState)
    val fileStatus = fileOps()
    setContent { MaterialTheme { Surface(Modifier.fillMaxSize()) { Screen(fileStatus) } } }
  }

  @Composable
  private fun Screen(fileStatus: String) {
    var now by remember { mutableStateOf(describe(this)) }
    var typed by remember { mutableStateOf(typed(this)) }
    var sysfs by remember { mutableStateOf(sysfs()) }
    var own by remember { mutableStateOf(describeData(this)) }
    var media by remember { mutableStateOf(downloads(this)) }
    Column(Modifier.fillMaxSize().padding(16.dp)) {
      Text("Slot state", style = MaterialTheme.typography.titleLarge)
      Text("at app start: ${ComposeApp.slotAtCreate}")
      Text("own data at app start: ${ComposeApp.dataAtCreate}")
      Text("at attach: ${ComposeApp.attachAtStart} createFile=${ComposeApp.attachFileAtCreate}",
          style = MaterialTheme.typography.bodySmall)
      Text("now: $now")
      Text("typed: $typed")
      Text("storage: ${storage()}")
      // Where the app is told its external storage is, as a device answers (not the host folder that backs it).
      Text("paths: ${Environment.getExternalStorageDirectory().path} ${getExternalFilesDir(null)?.canonicalPath} ${externalCacheDir?.canonicalPath}")
      Text("fileops: $fileStatus")
      Text("media: $media")
      // A hardware state node read straight from /sys, as a camera privacy cover's app does (--sysfs, `sysfs` command).
      Text("sysfs: $sysfs")
      Text("proc: ${proc()}")
      Text("processors: ${processors()}")
      Text("open files: own ${ComposeApp.openFileAtClassInit.takeIf { it != "named" } ?: openFile(filesDir)}, sdcard ${openFile(getExternalFilesDir(null)!!)}")
      Button(onClick = { sysfs = sysfs() }, Modifier.testTag("reread")) { Text("Reread") }
      Text("font scale: ${resources.configuration.fontScale}")
      Button(onClick = {
        // A device refuses an ordinary app WRITE_SECURE_SETTINGS (SecurityException); apksim allows it.
        try {
          Settings.Global.putString(contentResolver, SETTING, "written")
          // Typed values, which the provider keeps as text and its getters parse: they must read back after a relaunch.
          Settings.Global.putInt(contentResolver, INT, 42)
          Settings.Secure.putLong(contentResolver, LONG, 1234567890123L)
          Settings.System.putFloat(contentResolver, FLOAT, 1.25f)
        } catch (e: SecurityException) {
          // left as it was: "now" shows it
        }
        typed = typed(this@SlotStateActivity)
        try {
          File(Environment.getExternalStorageDirectory(), FILE).writeText("written")
          ComposeApp.attachIdSnapshot?.let { File(filesDir, "apksim-attach-id.txt").writeText(it) }
        } catch (e: Exception) {
          // same
        }
        now = describe(this@SlotStateActivity)
        media = saveDownload(this@SlotStateActivity)
      }, Modifier.padding(top = 8.dp).testTag("write")) { Text("Write") }
      // The app changing what --data-file seeded, and leaving the backup an interrupted preferences write would.
      Button(onClick = {
        getSharedPreferences("apksim-seed", MODE_PRIVATE).edit().putString("source", "by-app").commit()
        File(filesDir, "apksim-seed.txt").writeText("by-app")
        File(dataDir, "shared_prefs/apksim-seed.xml.bak").writeText("<map><string name=\"source\">from-bak</string></map>")
        own = describeData(this@SlotStateActivity)
      }, Modifier.testTag("change-own")) { Text("Change own data") }
      Text("own data now: $own")
    }
  }

  /**
   * What apps do in their external storage, through java.io, java.nio and SQLite: make a folder, write, rename, list,
   * copy, read canonical and real paths (also above the root), a database, delete (File.delete is libc's remove, which apksim maps separately), remove the folder.
   * "ok", or the first step that failed. On apksim these go through native/devicepaths.c's mapping of the device path.
   */
  private fun fileOps(): String = try {
    val root = Environment.getExternalStorageDirectory()
    // The external root is shared. Only clean up a directory this invocation created.
    val d = Files.createTempDirectory(root.toPath(), "apksim-fileops-").toFile()
    try {
      checkFiles(root, d)
    } catch (e: Throwable) {
      for (name in listOf("a.txt", "b.txt", "c.txt")) File(d, name).delete()
      SQLiteDatabase.deleteDatabase(File(d, "e.db"))
      d.delete()
      throw e
    }
    check(d.delete() && !d.exists()) { "rmdir" }
    "ok"
  } catch (e: Throwable) {
    "failed: ${e.message}"
  }

  private fun checkFiles(root: File, d: File) {
    val a = File(d, "a.txt")
    a.writeText("x")
    val b = File(d, "b.txt")
    check(a.renameTo(b)) { "rename" }
    check(b.readText() == "x") { "read" }
    check(d.list()?.toList() == listOf("b.txt")) { "list" }
    check(b.canonicalPath == File(root.canonicalPath, "${d.name}/b.txt").path) { "canonical ${b.canonicalPath}" }
    val c = File(d, "c.txt")
    Files.copy(b.toPath(), c.toPath())
    check(c.length() == 1L) { "copy" }
    // A device's /storage/emulated/0 has parents, and ".." above it resolves among them, not on the host.
    check(root.parentFile?.isDirectory == true) { "parent ${root.parent}" }
    check(File(root, "..").canonicalPath == root.canonicalFile.parent) { "dotdot ${File(root, "..").canonicalPath}" }
    check(b.toPath().toRealPath(java.nio.file.LinkOption.NOFOLLOW_LINKS).toString() == b.canonicalPath) { "toRealPath" }
    // SQLite (Robolectric's native library) on a database in external storage, as apps with an export feature do.
    val database = File(d, "e.db")
    val seven = SQLiteDatabase.openOrCreateDatabase(database, null).use { db ->
      db.execSQL("create table t(x)")
      db.execSQL("insert into t values (7)")
      db.rawQuery("select x from t", null).use { it.moveToFirst(); it.getInt(0) }
    }
    check(seven == 7) { "sqlite" }
    check(SQLiteDatabase.deleteDatabase(database)) { "sqlite delete" }
    check(b.delete() && c.delete()) { "delete" }
  }

  /** The first line of /sys/devices/apksim-test/state through FileReader, "missing" without it. */
  private fun sysfs(): String = try {
    java.io.FileReader("/sys/devices/apksim-test/state").useLines { it.firstOrNull() ?: "empty" }
  } catch (e: java.io.FileNotFoundException) {
    "missing"
  }

  /** /proc/self/stat as the app start read it (ComposeApp's static initializer and attachBaseContext), one answer if they agree. */
  private fun proc() = listOf(ComposeApp.statAtClassInit, ComposeApp.statAtAttach).map(::proc).distinct().joinToString(" / ")

  /** The kernel's list of possible processors and how many /proc/cpuinfo has, as this process reads them: a Mac has neither file. */
  private fun processors(): String = try {
    "${File("/sys/devices/system/cpu/possible").readText().trim()}, ${File("/proc/cpuinfo").readLines().count { it.startsWith("processor\t") }} in cpuinfo"
  } catch (e: java.io.IOException) {
    "missing (${e.message})"
  }

  /** Whether a file open in [dir] is in /proc/self/fd under its name there: "named", "other" (at another path), or what is wrong. */
  private fun openFile(dir: File): String = try {
    val file = File(dir, "apksim-open-file")
    val said = java.io.RandomAccessFile(file, "rw").use {
      val links = File("/proc/self/fd").listFiles().orEmpty().mapNotNull {
        try { android.system.Os.readlink(it.path) } catch (e: android.system.ErrnoException) { null }  // closed since, or not to be told
      }
      if (file.path in links || file.canonicalPath in links) "named" else if (links.any { it.endsWith("/apksim-open-file") }) "other" else "missing"
    }
    file.delete()
    said
  } catch (e: java.io.IOException) {
    "failed: ${e.message}"
  }

  /** Whose [stat] is, and whether its start is this process's. */
  private fun proc(stat: String?): String {
    if (stat == null) return "missing"
    val ticks = stat.substringAfterLast(") ").split(" ")[22 - 3].toLong()
    val before = android.os.Process.getStartElapsedRealtime() - ticks * 10  // 100 ticks a second
    val pid = if (stat.startsWith("${android.os.Process.myPid()} (")) "own pid" else "another's pid"
    return "$pid, ${if (before in -10..10_000) "started with the process" else "started $before ms before the process"}"
  }

  /**
   * External storage as a device shows it: mounted, its public folders inside /sdcard, and the app's own external
   * folder mounted and emulated too (the File overloads, which an app checks before writing there).
   */
  private fun storage(): String {
    val root = Environment.getExternalStorageDirectory()
    val download = Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOWNLOADS)
    val inside = download.path == File(root, Environment.DIRECTORY_DOWNLOADS).path
    val own = getExternalFilesDir(null)
    val ownState = own?.let {
      Environment.getExternalStorageState(it) + if (Environment.isExternalStorageEmulated(it) && externalCacheDir!!.let { c -> c.isDirectory && Environment.isExternalStorageEmulated(c) }) " emulated" else ""
    }
    // All-files access (API 30+): false for an app nobody granted it, as on a device; reading it threw
    // ArrayIndexOutOfBoundsException while the framework's list of external storage folders was empty.
    val manager = try {
      if (android.os.Build.VERSION.SDK_INT >= 30) Environment.isExternalStorageManager().toString() else "n/a"
    } catch (e: RuntimeException) {
      e.javaClass.simpleName
    }
    return "${Environment.getExternalStorageState()}, Download ${if (inside) "inside" else "outside"} /sdcard, " +
        "app folder $ownState, manager $manager"
  }

  companion object {
    const val SETTING = "apksim_slot_check"
    const val SEED = "apksim_slot_seed"
    const val FILE = "apksim-slot-check.txt"
    const val DOWNLOAD = "apksim-slot-saved.txt"
    const val INT = "apksim_slot_int"
    const val LONG = "apksim_slot_long"
    const val FLOAT = "apksim_slot_float"

    /** The typed values "Write" sets, read with the typed getters (-1 for one not set), and the float as text. */
    fun typed(context: Context): String {
      val cr = context.contentResolver
      return "int=${Settings.Global.getInt(cr, INT, -1)} long=${Settings.Secure.getLong(cr, LONG, -1L)} " +
          "float=${Settings.System.getFloat(cr, FLOAT, -1f)} text=${Settings.System.getString(cr, FLOAT)}"
    }

    /**
     * The downloads MediaStore lists for this app, "name=text" each: what it saved, at any launch, and not what another
     * app or adb put there.
     */
    fun downloads(context: Context): String = try {
      val uri = MediaStore.Downloads.EXTERNAL_CONTENT_URI
      val found = context.contentResolver.query(uri, arrayOf(MediaStore.MediaColumns._ID, MediaStore.MediaColumns.DISPLAY_NAME),
        null, null, MediaStore.MediaColumns.DISPLAY_NAME)!!.use { c ->
        buildList {
          while (c.moveToNext()) {
            val text = context.contentResolver.openInputStream(ContentUris.withAppendedId(uri, c.getLong(0)))!!.use { it.readBytes() }
            add("${c.getString(1)}=${text.decodeToString()}")
          }
        }
      }
      if (found.isEmpty()) "none" else found.joinToString(" ")
    } catch (e: Exception) {
      "failed: $e"
    }

    /** Saves a download as apps do: pending, written, published. The list after it, or why it failed. */
    fun saveDownload(context: Context): String = try {
      val values = ContentValues().apply {
        put(MediaStore.MediaColumns.DISPLAY_NAME, DOWNLOAD)
        put(MediaStore.MediaColumns.MIME_TYPE, "text/plain")
        put(MediaStore.MediaColumns.IS_PENDING, 1)
      }
      val uri = context.contentResolver.insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI, values)!!
      context.contentResolver.openOutputStream(uri)!!.use { it.write("saved".toByteArray()) }
      context.contentResolver.update(uri, ContentValues().apply { put(MediaStore.MediaColumns.IS_PENDING, 0) }, null, null)
      downloads(context)
    } catch (e: Exception) {
      "failed: $e"
    }

    /** The `source` of the apksim-seed preferences and files/apksim-seed.txt, as "pref=... file=...". */
    fun describeData(context: Context): String {
      val pref = context.getSharedPreferences("apksim-seed", Context.MODE_PRIVATE).getString("source", null)
      val file = File(context.filesDir, "apksim-seed.txt").takeIf { it.exists() }?.readText() ?: "missing"
      return "pref=$pref file=$file"
    }

    /** The slot's Settings.Global values and the /sdcard file, as "setting=... seed=... sdcard=...". */
    fun describe(context: Context): String {
      val cr = context.contentResolver
      val sdcard = try {
        File(Environment.getExternalStorageDirectory(), FILE).takeIf { it.exists() }?.readText() ?: "missing"
      } catch (e: Exception) {
        "unreadable"
      }
      return "setting=${Settings.Global.getString(cr, SETTING)} seed=${Settings.Global.getString(cr, SEED)} sdcard=$sdcard"
    }
  }
}
