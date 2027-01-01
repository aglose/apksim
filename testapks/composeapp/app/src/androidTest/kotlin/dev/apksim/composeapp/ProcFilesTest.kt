package dev.apksim.composeapp

import android.app.ActivityManager
import android.os.Handler
import android.os.HandlerThread
import android.os.ParcelFileDescriptor
import android.os.Process
import android.os.SystemClock
import android.system.ErrnoException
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
import java.util.concurrent.CountDownLatch
import java.util.concurrent.LinkedBlockingQueue
import java.util.concurrent.TimeUnit
import kotlin.concurrent.thread
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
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
  private val apksim = System.getProperties().stringPropertyNames().any { it.startsWith("apksim.") }
  private val mac = apksim && System.getProperty("os.name").orEmpty().startsWith("Mac")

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

  /** The program every app process runs, by the link to it (issue 1135). In the Linux image it is the JVM's. */
  @Test
  fun exeLeadsToAppProcess() {
    assumeTrue(mac || !apksim)
    val program = Files.readSymbolicLink(Paths.get("/proc/self/exe")).toString()
    assertTrue(program, program.startsWith("/system/bin/app_process"))
    assertEquals(program, Os.readlink("/proc/$pid/exe"))
    assertEquals(program, File("/proc/self/exe").canonicalPath)
    for (path in listOf(program, "/proc/self/exe")) {
      assertTrue(path, File(path).isFile && File(path).canRead() && !File(path).canWrite())
      assertEquals(path, "\u007fELF", FileInputStream(path).use { f -> ByteArray(4).also { f.read(it) } }.decodeToString())
    }
    assertTrue(File("/system/bin").isDirectory)
    assertFalse(File("/system/bin/apksim-none").exists())
    assertThrows(IOException::class.java) { File("/system/bin/apksim-none").createNewFile() }
  }

  /** A link an app makes to one of a device's programs says what the app gave, whether or not the program is there. */
  @Test
  fun aLinkToAProgramSaysWhatItWasGiven() {
    assertTrue(File("/proc/self").isDirectory)  // so /proc and /system/bin have been looked at
    val link = File(context.filesDir, "program")
    for (program in listOf("/system/bin/sh", "/system/bin/app_process64")) {
      link.delete()
      Os.symlink(program, link.path)
      assertEquals(program, Os.readlink(link.path))
      link.delete()
      Files.createSymbolicLink(link.toPath(), Paths.get(program))
      assertEquals(program, Files.readSymbolicLink(link.toPath()).toString())
    }
    link.delete()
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

  /** As Linux prints them, column by column: readers cut the lines there. */
  @Test
  fun theLimitsAreATable() {
    val lines = File("/proc/self/limits").readLines()
    assertEquals("Limit                     Soft Limit           Hard Limit           Units     ", lines[0])
    val units = listOf("Max cpu time" to "seconds", "Max file size" to "bytes", "Max data size" to "bytes", "Max stack size" to "bytes",
        "Max core file size" to "bytes", "Max resident set" to "bytes", "Max processes" to "processes", "Max open files" to "files",
        "Max locked memory" to "bytes", "Max address space" to "bytes", "Max file locks" to "locks", "Max pending signals" to "signals",
        "Max msgqueue size" to "bytes", "Max nice priority" to "", "Max realtime priority" to "", "Max realtime timeout" to "us")
    assertEquals(units, lines.drop(1).map { it.take(26).trim() to it.drop(68).trim() })
    for (line in lines.drop(1)) for (at in listOf(26, 47)) {
      val value = line.substring(at, at + 20).trim()
      assertTrue(line, value == "unlimited" || value.toLong() >= 0)
    }
    assertEquals(File("/proc/$pid/limits").readText(), File("/proc/self/limits").readText())
  }

  @Test
  fun theBytesReadAndWrittenAreCounted() {
    val io = File("/proc/self/io").readLines().associate { it.substringBefore(": ") to it.substringAfter(": ").toLong() }
    assertEquals(listOf("rchar", "wchar", "syscr", "syscw", "read_bytes", "write_bytes", "cancelled_write_bytes"), io.keys.toList())
    assertTrue("$io", io.values.all { it >= 0 })
  }

  private fun openFiles() = File("/proc/self/fd").list()!!.map { it.toInt() }

  /** The descriptor's number as a path, in the app's own data and in external storage: listed, read back, opened again. */
  @Test
  fun anOpenFileIsListedWithItsPath() {
    for (dir in listOf(context.cacheDir, context.getExternalFilesDir(null)!!)) {
      val file = File(dir, "proc-open").also { it.writeText("0123456789") }
      val link: File
      ParcelFileDescriptor.open(file, ParcelFileDescriptor.MODE_READ_WRITE).use { pfd ->
        link = File("/proc/self/fd/${pfd.fd}")
        assertTrue("${pfd.fd} is not in ${openFiles()}", pfd.fd in openFiles())
        assertTrue(File("/proc/$pid/fd").list()!!.toList().contains("${pfd.fd}"))
        val target = Files.readSymbolicLink(link.toPath()).toString()
        assertEquals(target, Os.readlink(link.path))
        assertEquals("$target is not $file", file.canonicalPath, File(target).canonicalPath)
        if (mac) assertEquals(file.path, target)
        assertEquals(file.canonicalPath, link.canonicalPath)
        assertTrue(Files.isSymbolicLink(link.toPath()) && link.exists() && link.isFile && link.length() == 10L)
        // Opened again, from the start: what a library is given when all there is is a descriptor.
        FileInputStream(pfd.fileDescriptor).read(ByteArray(4))
        assertEquals("0123456789", link.readText())
        RandomAccessFile(link, "rw").use { it.write('A'.code) }
        assertEquals("A123456789", file.readText())
        assertFalse(link.delete() || link.renameTo(File(dir, "proc-moved")))
        assertTrue(file.exists())
      }
      assertFalse("$link is still there", link.exists() && Files.readSymbolicLink(link.toPath()).toString().endsWith("/proc-open"))
      file.delete()
    }
  }

  /**
   * Leak monitors look again and again, and close what they find: looking opens nothing that stays, and on a Mac, where
   * the process has files of apksim's own, none of those is told of, nor the folder of the machine it is in.
   */
  @Test
  fun lookingAtTheOpenFilesChangesNothing() {
    val file = File(context.cacheDir, "proc-look").also { it.writeText("x") }
    fun next() = ParcelFileDescriptor.open(file, ParcelFileDescriptor.MODE_READ_ONLY).use { it.fd }
    val before = next()
    repeat(100) { openFiles() }
    assertTrue("$before, then ${next()}", next() < before + 20)
    if (mac) {
      val own = listOf(context.dataDir.parentFile!!.path, System.getProperty("java.io.tmpdir")!!, "/storage/emulated/0/")
      for (n in openFiles()) {
        val target = try { Os.readlink("/proc/self/fd/$n") } catch (e: ErrnoException) { continue }  // closed since
        assertTrue("$n is $target", own.any { target.startsWith(it) } && !target.endsWith("/.lock"))
      }
      for (n in 0..2048) {  // nor by asking for each number
        val target = try { Os.readlink("/proc/self/fd/$n") } catch (e: ErrnoException) { continue }
        assertTrue("$n is $target", own.any { target.startsWith(it) } || target == context.packageCodePath || target.startsWith("/dev/") ||
            Regex("(pipe|socket|anon_inode):\\[\\w+]").matches(target))
      }
    }
    file.delete()
  }

  /** A file of the Mac's that a descriptor was handed to the app for: read again by its number, neither named nor opened to be written. */
  @Test
  fun aFileThatIsNotTheAppsIsNotNamed() {
    assumeTrue(mac)
    ParcelFileDescriptor.open(File("/etc/hosts"), ParcelFileDescriptor.MODE_READ_ONLY).use { pfd ->
      val link = "/proc/self/fd/${pfd.fd}"
      assertEquals(File("/etc/hosts").readText(), File(link).readText())
      assertEquals(OsConstants.EACCES, assertThrows(ErrnoException::class.java) { Os.readlink(link) }.errno)
      assertEquals("/proc/$pid/fd/${pfd.fd}", File(link).canonicalPath)
      assertFalse(File(link).canWrite() || pfd.fd in openFiles())
      assertThrows(FileNotFoundException::class.java) { RandomAccessFile(link, "rw").close() }
    }
  }

  /**
   * Linux numbers no thread past PID_MAX_LIMIT, and obfuscated code writes a zero as myTid() >> 22. macOS counts the
   * threads it has started since it booted, so only a Mac that has been up for days has threads past it.
   */
  @Test fun threadNumbersAreWithinLinuxsRange() {
    fun look(): Int {
      val tid = Process.myTid()
      assertEquals(tid, Os.gettid())
      assertEquals("$tid >> 22", 0, tid shr 22)
      assertTrue("$tid", tid > 0)
      val stat = File("/proc/self/task/$tid/stat").readText()
      assertTrue("$tid: $stat", stat.startsWith("$tid ("))
      return tid
    }
    look()
    InstrumentationRegistry.getInstrumentation().runOnMainSync { look() }
    val all = java.util.concurrent.CyclicBarrier(8)  // none ends before each has its number
    val pool = java.util.concurrent.Executors.newFixedThreadPool(8)
    try {
      val tids = List(8) { pool.submit<Int> { look().also { all.await(10, java.util.concurrent.TimeUnit.SECONDS) } } }.map { it.get() }
      assertEquals("$tids", 8, tids.distinct().size)
    } finally {
      pool.shutdown()
    }
  }

  /** Thread monitors list the threads and read each one's name and CPU time, by the number Process.myTid gives. */
  @Test
  fun theThreadsAreListedByTheirIds() {
    val tid = LinkedBlockingQueue<Int>()
    val done = CountDownLatch(1)
    var x = 0L
    val worker = thread(name = "dev.apksim.proc-worker") {
      tid.put(Process.myTid())
      while (done.count > 0) for (i in 0 until 100_000) x += i xor x.toInt()
    }
    val id = tid.take()
    val dir = File("/proc/self/task/$id")
    try {
      val listed = File("/proc/self/task").list()!!.map { it.toInt() }
      assertTrue("$id and ${Process.myTid()} are not in $listed", id in listed && Process.myTid() in listed)
      assertTrue(File("/proc/$pid/task").list()!!.toList().contains("$id"))
      assertTrue(dir.isDirectory && dir.list()!!.toList().containsAll(listOf("comm", "stat", "status")))
      val name = File(dir, "comm").readText().trim()
      // ART keeps the end of a long name with a dot in it; in the Linux image the JVM shortens it its own way.
      if (mac || !apksim) assertEquals("sim.proc-worker", name) else assertTrue(name, name.startsWith("dev.") && name.length <= 15)
      fun stat() = File(dir, "stat").readText().also { assertTrue(it, it.startsWith("$id ($name) ") && fields(it).size == 50) }
      fun ticks() = fields(stat()).let { it[14 - 3].toLong() + it[15 - 3].toLong() }
      val before = ticks()
      val deadline = System.nanoTime() + 10_000_000_000
      while (ticks() < before + 5 && System.nanoTime() < deadline) Thread.sleep(10)
      assertTrue("$before to ${ticks()} ($x)", ticks() >= before + 5)
      val status = File(dir, "status").readLines().associate { it.substringBefore(':') to it.substringAfter(':').trim() }
      assertEquals(listOf("$id", "$pid", name), listOf(status["Pid"], status["Tgid"], status["Name"]))
    } finally {
      done.countDown()
    }
    worker.join()
    val deadline = System.nanoTime() + 5_000_000_000
    while (dir.exists() && System.nanoTime() < deadline) Thread.sleep(10)
    assertFalse("$dir is still there", dir.exists() || File("/proc/self/task").list()!!.contains("$id"))
    assertThrows(FileNotFoundException::class.java) { FileReader("/proc/self/task/$id/stat").close() }
  }

  /** The number Java code has for a thread is the kernel's, and the process's own for the main thread. */
  @Test
  fun theMainThreadHasTheProcesssId() {
    var main = 0
    var mainOs = 0
    var nativeCheck = ""
    var threadSelfLink: String? = null
    var threadSelfCanon: String? = null
    var threadSelfStat: String? = null
    InstrumentationRegistry.getInstrumentation().runOnMainSync {
      main = Process.myTid()
      mainOs = Os.gettid()
      nativeCheck = LoaderFixture.checkLibc("mainTid", context.cacheDir.path)
      if (File("/proc/thread-self").exists()) {
        threadSelfLink = Os.readlink("/proc/thread-self")
        threadSelfCanon = File("/proc/thread-self").canonicalPath
        threadSelfStat = File("/proc/thread-self/stat").readText()
      }
    }
    assertEquals(Process.myTid(), Os.gettid())
    assertEquals(pid, main)
    assertEquals(pid, mainOs)
    assertEquals("ok", nativeCheck)
    val listed = File("/proc/self/task").list()!!.map { it.toInt() }
    assertTrue("pid $pid not in $listed", pid in listed)
    assertEquals("duplicate tids in $listed", listed.size, listed.toSet().size)
    // Every live entry in /proc/self/task (including the JVM's initial thread on Linux, whose virtual tid is swapped
    // with the Android main thread's) must agree on its own tid in stat and status with no collision or lost thread.
    for (t in listed) {
      val tStat = try { File("/proc/self/task/$t/stat").readText() } catch (_: IOException) { continue }
      val tStatus = try {
        File("/proc/self/task/$t/status").readLines().filter { ':' in it }
          .associate { it.substringBefore(':') to it.substringAfter(':').trim() }
      } catch (_: IOException) { continue }
      assertTrue("task/$t/stat: $tStat", tStat.startsWith("$t ("))
      assertEquals("task/$t/status", listOf("$t", "$pid"), listOf(tStatus["Pid"], tStatus["Tgid"]))
      val ownStat = try { File("/proc/$t/stat").readText() } catch (_: IOException) { continue }
      assertTrue("/proc/$t/stat: $ownStat", ownStat.startsWith("$t ("))
    }
    assertTrue(File("/proc/self/task/$pid/stat").readText().startsWith("$pid ($comm) "))
    assertEquals(comm, File("/proc/self/task/$pid/comm").readText().trim())
    val status = File("/proc/self/task/$pid/status").readLines().filter { ':' in it }
      .associate { it.substringBefore(':') to it.substringAfter(':').trim() }
    assertEquals(listOf("$pid", "$pid", comm), listOf(status["Pid"], status["Tgid"], status["Name"]))
    assertEquals("/proc/$pid/task/$pid/stat", File("/proc/self/task/$pid/stat").canonicalPath)
    if (threadSelfLink != null) {
      assertEquals("$pid/task/$pid", threadSelfLink)
      assertEquals("/proc/$pid/task/$pid", threadSelfCanon)
      assertTrue(threadSelfStat!!, threadSelfStat!!.startsWith("$pid ($comm) "))
    }
  }

  /** No thread has the number 0: reading it as "the whole process" gave the process's own files under that name. */
  @Test
  fun thereIsNoThreadZero() {
    for (name in listOf("stat", "status", "comm")) {
      assertThrows(name, FileNotFoundException::class.java) { FileReader("/proc/self/task/0/$name").close() }
    }
  }

  /** Started, and past setting its own priority: a HandlerThread gives out its looper before it does that. */
  private fun HandlerThread.startAndLoop() {
    start()
    val looping = CountDownLatch(1)
    Handler(looper).post { looping.countDown() }
    assertTrue("$name does not run its messages", looping.await(10, TimeUnit.SECONDS))
  }

  /** A thread's priority is found by its number, from another thread too. */
  @Test
  fun aThreadsPriorityIsFoundByItsId() {
    val worker = HandlerThread("proc-priority", Process.THREAD_PRIORITY_BACKGROUND).also { it.startAndLoop() }
    assertEquals(Process.THREAD_PRIORITY_BACKGROUND, Process.getThreadPriority(worker.threadId))
    Process.setThreadPriority(worker.threadId, Process.THREAD_PRIORITY_DEFAULT)
    assertEquals(Process.THREAD_PRIORITY_DEFAULT, Process.getThreadPriority(worker.threadId))
    worker.quit()
  }

  /** The kernel takes the nearest priority there is: the lowest made less favorable is 20, and asking for it ended the thread. */
  @Test
  fun aPriorityOutOfRangeIsTheNearest() {
    val lowest = Process.THREAD_PRIORITY_LOWEST
    val worker = HandlerThread("proc-lowest", lowest + Process.THREAD_PRIORITY_LESS_FAVORABLE).also { it.startAndLoop() }
    assertEquals(lowest, Process.getThreadPriority(worker.threadId))
    Process.setThreadPriority(worker.threadId, 40)
    assertEquals(lowest, Process.getThreadPriority(worker.threadId))
    worker.quit()
  }

  /** Linux finds a thread's own folder in /proc by its number too, though it lists only processes there. */
  @Test
  fun aThreadsFolderIsInProcToo() {
    val worker = HandlerThread("proc-own-folder").also { it.start() }
    worker.looper
    val id = worker.threadId
    val dir = File("/proc/$id")
    assertTrue(dir.isDirectory && dir.name !in File("/proc").list()!!)
    val name = File("/proc/self/task/$id/comm").readText()
    assertEquals(name, File(dir, "comm").readText())
    if (mac) assertEquals("proc-own-folder\n", name)
    val stat = File(dir, "stat").readText()
    assertTrue(stat, stat.startsWith("$id (${name.trim()}) ") && fields(stat).size == 50)
    val status = File(dir, "status").readLines().associate { it.substringBefore(':') to it.substringAfter(':').trim() }
    assertEquals(listOf("$id", "$pid"), listOf(status["Pid"], status["Tgid"]))
    assertEquals(File("/proc/self/limits").readText(), File(dir, "limits").readText())
    assertTrue(File(dir, "task").list()!!.toList().contains("$id"))
    assertEquals("/proc/$id/stat", File(dir, "stat").canonicalPath)
    worker.quit()
    worker.join()
    val deadline = System.nanoTime() + 5_000_000_000
    while (dir.exists() && System.nanoTime() < deadline) Thread.sleep(10)
    assertFalse("$dir is still there", dir.exists())
  }

  /** As native lstat and stat, and Files.isSymbolicLink: what code asks before it reads the link. */
  @Test
  fun osStatTellsALinkFromWhatItLeadsTo() {
    val file = File(context.cacheDir, "proc-stat").also { it.writeText("0123456789") }
    ParcelFileDescriptor.open(file, ParcelFileDescriptor.MODE_READ_ONLY).use { pfd ->
      val link = "/proc/self/fd/${pfd.fd}"
      assertTrue(OsConstants.S_ISLNK(Os.lstat(link).st_mode))
      val s = Os.stat(link)
      assertTrue(OsConstants.S_ISREG(s.st_mode) && s.st_size == 10L)
      assertEquals(Process.myUid(), Os.lstat(link).st_uid)
    }
    val pipe = ParcelFileDescriptor.createPipe()
    if (pipe[0].fd > 2) assertTrue(OsConstants.S_ISLNK(Os.lstat("/proc/self/fd/${pipe[0].fd}").st_mode))
    pipe.forEach { it.close() }
    assertTrue(OsConstants.S_ISDIR(Os.stat("/proc/self/task").st_mode) && OsConstants.S_ISREG(Os.stat("/proc/self/stat").st_mode))
    assertEquals(OsConstants.ENOENT, assertThrows(ErrnoException::class.java) { Os.stat("/proc/self/no-such-file") }.errno)
    file.delete()
  }

  /** The process's memory, as Java code reads it: whole, in order, and the app's library under a path that leads to it (issue 1095). */
  @Test
  fun mapsAndSmapsDescribeTheLoadedLibrary() {
    assertEquals("ok", LoaderFixture.check("table"))  // which loads the library
    // A device can load an uncompressed entry straight from the APK. The Mac always extracts it.
    val extracted = File(context.applicationInfo.nativeLibraryDir, "libloaderfixture.so")
    val named = mac || (!apksim && extracted.isFile)
    val form = Regex("([0-9a-f]{8,})-([0-9a-f]{8,}) ([r-][w-][x-][ps]) [0-9a-f]{8,} [0-9a-f]{2,}:[0-9a-f]{2,} [0-9]+(?: +(\\S.*))?")
    val metric = Regex("[A-Z][A-Za-z_0-9]+:.*")
    for (name in listOf("maps", "smaps")) {
      val file = File("/proc/self/$name")
      assertTrue(name, file.isFile && file.canRead() && name in File("/proc/self").list()!!)
      assertEquals("/proc/$pid/$name", file.canonicalPath)
      val lines = Files.readAllLines(file.toPath()).filter { name == "maps" || !metric.matches(it) }
      var end = 0L
      val library = mutableListOf<String>()
      for (line in lines) {
        val (from, to, permissions, path) = requireNotNull(form.matchEntire(line.trimEnd())) { "$name: $line" }.destructured
        val start = java.lang.Long.parseUnsignedLong(from, 16)
        val next = java.lang.Long.parseUnsignedLong(to, 16)
        // Linux writes the list as it is read: memory that grows or merges between two reads is listed again, to its new end.
        val follows = java.lang.Long.compareUnsigned(if (mac) start else next - 1, end) >= 0
        assertTrue("$name: $line after ${end.toString(16)}", follows)
        end = next
        assertTrue(line, java.lang.Long.compareUnsigned(start, end) < 0)
        if (path.endsWith("/libloaderfixture.so")) library += "$permissions $path"
      }
      // Both lists must extend well past the 32 KB buffer used for the other proc files.
      if (mac) assertTrue("${lines.size} lines", lines.sumOf { it.length + 1 } > 65536)
      if (named) {  // in the Linux image a library is in the loader's anonymous memory
        assertEquals(name, setOf("r--p", "r-xp", "rw-p"), library.map { it.substringBefore(' ') }.toSet())
        val path = library.map { it.substringAfter(' ') }.distinct().single()
        assertTrue(path, path.startsWith(context.applicationInfo.nativeLibraryDir))
        assertEquals("\u007fELF", FileInputStream(path).use { f -> ByteArray(4).also { f.read(it) } }.decodeToString())
      }
    }
    if (mac) assertThrows(FileNotFoundException::class.java) { RandomAccessFile("/proc/self/maps", "rw").close() }
    assertFalse(File("/proc/self/maps").delete())
  }

  @Test
  fun concurrentMapReadersHaveIndependentSnapshots() {
    assumeTrue(mac)
    val pool = java.util.concurrent.Executors.newFixedThreadPool(4)
    val ready = CountDownLatch(4)
    try {
      val readers = List(4) { i ->
        pool.submit {
          val file = File(if (i % 2 == 0) "/proc/self/maps" else "/proc/$pid/smaps")
          ready.countDown()
          assertTrue(ready.await(10, TimeUnit.SECONDS))
          RandomAccessFile(file, "r").use { input ->
            val original = ByteArray(4096)
            input.readFully(original)
            val text = file.readText()
            assertTrue(text.endsWith('\n') && text.length > 65536)
            assertEquals(i % 2 != 0, "\nRss:" in text)
            input.seek(0)
            val again = ByteArray(original.size)
            input.readFully(again)
            assertTrue(original.contentEquals(again))
          }
        }
      }
      readers.forEach { it.get(30, TimeUnit.SECONDS) }
    } finally {
      pool.shutdownNow()
    }
  }
}
