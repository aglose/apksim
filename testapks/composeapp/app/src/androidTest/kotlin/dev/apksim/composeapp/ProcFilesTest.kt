package dev.apksim.composeapp

import android.app.ActivityManager
import android.os.Process
import android.os.SystemClock
import android.system.Os
import android.system.OsConstants
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import java.io.File
import java.io.FileInputStream
import java.io.FileNotFoundException
import java.io.FileReader
import java.io.IOException
import java.io.RandomAccessFile
import java.nio.channels.FileChannel
import java.nio.file.Files
import java.nio.file.Paths
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith

/**
 * The files of /proc an app may read about itself, whatever it opens them with. Startup-metrics libraries take the
 * process's start from /proc/self/stat in Application.onCreate; where there is none (a Mac), the app died there
 * (issue 1057), and in the Linux image it was the JVM's, counted from the host's boot.
 */
@RunWith(AndroidJUnit4::class)
class ProcFilesTest {
  private val context = InstrumentationRegistry.getInstrumentation().targetContext
  private val pid = Process.myPid()

  /** The fields from the third on (the state), after the name, which may hold spaces and brackets: field N is [N - 3]. */
  private fun fields(stat: String) = stat.substringAfterLast(") ").trim().split(" ")

  /** The name a process of this app has in the kernel: the last 15 characters of a longer one, as the runtime sets it. */
  private val comm = context.applicationInfo.processName.takeLast(15)

  /**
   * In the Application's static initializer, where libraries note the start too, and in attachBaseContext. A test run's
   * process may have been named by then for another reason; apksim://slot shows a running instance's (slot-check.sh).
   */
  @Test
  fun theFilesAreThereBeforeTheApplicationIsMade() {
    for ((at, stat) in listOf("static initializer" to ComposeApp.statAtClassInit, "attachBaseContext" to ComposeApp.statAtAttach)) {
      assertNotNull("no /proc/self/stat in the $at", stat)
      assertTrue("$at: $stat", stat!!.startsWith("$pid ($comm) "))
    }
    assertEquals(context.applicationInfo.processName, ComposeApp.cmdlineAtClassInit?.trimEnd('\u0000'))
  }

  @Test
  fun everyWayOfOpeningItReadsTheSameProcess() {
    val ways = mapOf<String, (String) -> String>(
        "RandomAccessFile(String)" to { p -> RandomAccessFile(p, "r").use { it.readLine() } },
        "RandomAccessFile(File)" to { p -> RandomAccessFile(File(p), "r").use { it.readLine() } },
        "FileReader" to { p -> FileReader(p).use { it.readText() } },
        "FileInputStream(File(parent, child))" to { p -> FileInputStream(File(File(p).parentFile, "stat")).use { it.readBytes().decodeToString() } },
        "File.readText" to { p -> File(p).readText() },
        "Files.readAllBytes" to { p -> Files.readAllBytes(Paths.get(p)).decodeToString() },
        "FileChannel" to { p ->
          FileChannel.open(Paths.get(p)).use { c -> java.nio.ByteBuffer.allocate(4096).let { b -> c.read(b); String(b.array(), 0, b.position()) } }
        })
    for (path in listOf("/proc/self/stat", "/proc/$pid/stat")) {
      assertTrue(path, File(path).exists() && File(path).isFile && File(path).canRead())
      assertEquals(path, File(path).path)
      for ((way, read) in ways) {
        val stat = read(path)
        assertTrue("$way of $path: $stat", stat.startsWith("$pid ($comm) "))
        assertEquals("$way of $path: $stat", 50, fields(stat).size)
        assertEquals("$way of $path: $stat", "${Process.myPid()}", stat.substringBefore(' '))
      }
    }
  }

  /** What a startup-metrics library works out: field 22, in clock ticks since boot, against the elapsed clock. */
  @Test
  fun theStartTimeIsTheProcesss() {
    val hz = Os.sysconf(OsConstants._SC_CLK_TCK)
    assertEquals(100, hz)
    val started = fields(File("/proc/self/stat").readText())[22 - 3].toLong() * 1000 / hz
    val now = SystemClock.elapsedRealtime()
    assertTrue("started at $started ms, now $now", started in 0..now)
    // The kernel's is the fork, a moment before what the framework notes as the process's start.
    val noted = Process.getStartElapsedRealtime()
    assertTrue("stat says $started ms, Process $noted", started in noted - 10_000..noted + 10)
  }

  /** CPU meters open it again and again: utime and stime grow with work. */
  @Test
  fun theCpuTimeGrowsWithWork() {
    fun ticks() = fields(File("/proc/self/stat").readText()).let { it[14 - 3].toLong() + it[15 - 3].toLong() }
    val before = ticks()
    var x = 0L
    val deadline = System.nanoTime() + 5_000_000_000
    while (ticks() < before + 5 && System.nanoTime() < deadline) for (i in 0 until 1_000_000) x += i xor x.toInt()
    assertTrue("$before to ${ticks()} ($x)", ticks() >= before + 5)
  }

  @Test
  fun statusStatmAndCommAgreeWithTheFramework() {
    val status = File("/proc/self/status").readLines().filter { ':' in it }.associate { it.substringBefore(':') to it.substringAfter(':').trim() }
    assertEquals(comm, status["Name"])
    assertEquals("$pid", status["Pid"])
    assertEquals("$pid", status["Tgid"])
    assertEquals("0", status["TracerPid"])
    assertEquals(List(4) { "${Process.myUid()}" }, status["Uid"]!!.split(Regex("\\s+")))
    assertTrue("$status", status["Threads"]!!.toInt() > 1)
    val rssKb = status["VmRSS"]!!.removeSuffix(" kB").toLong()
    assertTrue("$status", rssKb > 1024 && status["VmSize"]!!.removeSuffix(" kB").toLong() > rssKb)
    assertEquals(comm, File("/proc/self/comm").readText().trim())

    val page = Os.sysconf(OsConstants._SC_PAGESIZE)
    assertTrue("page size $page", page == 4096L || page == 16384L)
    val statm = File("/proc/self/statm").readText().trim().split(" ").map { it.toLong() }
    assertEquals(7, statm.size)
    assertTrue("$statm of $page bytes, VmRSS $rssKb kB", statm[1] * page / 1024 in rssKb / 2..rssKb * 2)
  }

  @Test
  fun procSelfIsThisProcesssFolder() {
    assertEquals("/proc/$pid", File("/proc/self").canonicalPath)
    assertTrue(File("/proc/self/stat").canonicalPath, File("/proc/self/stat").canonicalPath == "/proc/$pid/stat")
    assertTrue(File("/proc/self").list()!!.toList().containsAll(listOf("stat", "status", "cmdline")))
  }

  @Test
  fun theMachinesMemoryAndProcessorsCanBeRead() {
    val mem = File("/proc/meminfo").readLines().associate { it.substringBefore(':') to it.substringAfter(':').trim() }
    val total = mem["MemTotal"]!!.removeSuffix(" kB").toLong()
    assertTrue("$mem", mem["MemAvailable"]!!.removeSuffix(" kB").toLong() in 1..total)
    val processors = File("/proc/cpuinfo").readLines().count { it.startsWith("processor") }
    assertTrue("$processors processors", processors > 0)
    if (!File("/proc/version").canRead()) {  // a device refuses it to apps; the Linux image has its host's /proc
      val info = ActivityManager.MemoryInfo().also { context.getSystemService(ActivityManager::class.java).getMemoryInfo(it) }
      assertEquals(info.totalMem, total * 1024)
      assertEquals(Runtime.getRuntime().availableProcessors(), processors)
    }
  }

  /** Nothing in /proc is the app's to change: root and tamper checks try. */
  @Test
  fun nothingThereCanBeWritten() {
    val stat = File("/proc/self/stat")
    for (path in listOf("/proc/apksim-probe", "/proc/self/apksim-probe")) {
      assertThrows(path, IOException::class.java) { File(path).createNewFile() }
      assertFalse(path, File(path).mkdir() || File(path).exists())
      assertThrows(path, IOException::class.java) { File(path).writeText("x") }
    }
    assertThrows(FileNotFoundException::class.java) { RandomAccessFile("/proc/$pid/apksim-probe", "rw").close() }
    assertThrows(IOException::class.java) { Files.delete(stat.toPath()) }
    val mine = File(context.cacheDir, "stat")
    assertFalse(stat.delete() || stat.renameTo(mine) || File("/proc/self").delete())
    assertTrue(stat.exists() && stat.readText().startsWith("$pid "))
    if (!File("/proc/version").canRead()) {  // the Linux image's user may be root
      for (f in listOf(File("/proc"), File("/proc/self"), stat)) assertFalse("$f", f.canWrite())
      assertThrows(FileNotFoundException::class.java) { RandomAccessFile(stat, "rw").close() }
    }
  }

  @Test
  fun aCopyHoldsWhatAReadDoes() {
    val copy = File(context.cacheDir, "stat-copy").also { it.delete() }
    Files.copy(Paths.get("/proc/self/stat"), copy.toPath())
    assertTrue(copy.readText(), copy.readText().startsWith("$pid ($comm) "))
    copy.delete()
  }

  /** Caches are sized by _SC_PHYS_PAGES * _SC_PAGESIZE. */
  @Test
  fun sysconfTellsOfTheSameMemory() {
    val info = ActivityManager.MemoryInfo().also { context.getSystemService(ActivityManager::class.java).getMemoryInfo(it) }
    val page = Os.sysconf(OsConstants._SC_PAGESIZE)
    assertEquals(info.totalMem / page, Os.sysconf(OsConstants._SC_PHYS_PAGES))
    assertTrue(Os.sysconf(OsConstants._SC_AVPHYS_PAGES) in 1..info.totalMem / page)
  }

  @Test
  fun aFileThatNoDeviceHasIsNotFound() {
    for (path in listOf("/proc/self/no-such-file", "/proc/$pid/no/such")) {
      assertThrows(path, FileNotFoundException::class.java) { FileReader(path).close() }
    }
  }
}
