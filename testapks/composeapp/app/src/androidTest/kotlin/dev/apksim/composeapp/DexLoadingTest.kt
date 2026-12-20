package dev.apksim.composeapp

import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import dalvik.system.DelegateLastClassLoader
import dalvik.system.DexClassLoader
import dalvik.system.DexFile
import dalvik.system.InMemoryDexClassLoader
import dalvik.system.PathClassLoader
import java.io.File
import java.lang.reflect.InvocationTargetException
import java.nio.ByteBuffer
import java.util.concurrent.Callable
import java.util.zip.ZipFile
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNotSame
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith

/**
 * Code loaded at run time: the `:plugin` module's APK (an asset of this test APK, "plugin.apk") through each of
 * Android's loaders of DEX code, from an APK, from a bare .dex file and from memory. Plugin frameworks, feature
 * delivery, dexmaker and SDKs that download their code all end in one of these. The expectations were read on an
 * API 37 emulator, but for those added once it had gone, which are libcore's source read: the form of a resource's
 * URL, DelegateLastClassLoader's platform, parent and resource lookups, the app's own APK as a DexFile, files of one
 * path that need each other, a buffer's position, a broken file, and a plugin's own copy of a library.
 */
@RunWith(AndroidJUnit4::class)
class DexLoadingTest {
  private val instrumentation = InstrumentationRegistry.getInstrumentation()
  private val host: ClassLoader = DexLoadingTest::class.java.classLoader!!
  private val dir = File(instrumentation.targetContext.codeCacheDir, "dexload")

  @Before
  fun emptyFolder() {
    clear()
    assertTrue(dir.mkdirs())
  }

  @After
  fun clear() {
    dir.listFiles()?.forEach { it.setWritable(true) }
    dir.deleteRecursively()
  }

  /** The plugin's APK as a file. Read-only, as Android 14 asks of code loaded at run time. */
  private fun pluginApk(name: String = "plugin.apk", readOnly: Boolean = true): File {
    val file = File(dir, name)
    instrumentation.context.assets.open("plugin.apk").use { from -> file.outputStream().use { from.copyTo(it) } }
    if (readOnly) assertTrue(file.setReadOnly())
    return file
  }

  /** The plugin APK's DEX files, in the order a loader reads them. */
  private fun pluginDex(): List<ByteArray> = ZipFile(pluginApk("unzip.apk")).use { zip ->
    zip.entries().asSequence().filter { Regex("classes\\d*\\.dex").matches(it.name) }
      .sortedWith(compareBy({ it.name.length }, { it.name }))
      .map { entry -> zip.getInputStream(entry).use { it.readBytes() } }.toList()
  }

  /** A new Greeter of the loader's, called: the answer goes through every kind of class the plugin has. */
  private fun greet(loader: ClassLoader): String {
    val greeter = loader.loadClass(GREETER)
    assertSame("the loader that was asked defines the class", loader, greeter.classLoader)
    @Suppress("UNCHECKED_CAST")
    return (greeter.getDeclaredConstructor().newInstance() as Callable<String>).call()
  }

  private fun who(loader: ClassLoader): String = loader.loadClass(WHICH).getMethod("who").invoke(null) as String

  @Test
  fun dexClassLoaderLoadsAnApk() {
    val loader = DexClassLoader(pluginApk().path, null, null, host)
    assertEquals(GREETING, greet(loader))
    assertSame("asked twice, one class", loader.loadClass(GREETER), loader.loadClass(GREETER))
    assertSame(loader.loadClass(GREETER), Class.forName(GREETER, true, loader))
  }

  @Test
  fun pathClassLoaderLoadsAnApk() {
    assertEquals(GREETING, greet(PathClassLoader(pluginApk().path, host)))
  }

  @Test
  fun dexClassLoaderLoadsBareDexFiles() {
    // A path of several files: the plugin's classes are spread over the APK's DEX files.
    val files = pluginDex().mapIndexed { i, bytes ->
      File(dir, "plugin$i.dex").apply {
        writeBytes(bytes)
        assertTrue(setReadOnly())
      }
    }
    assertTrue("the plugin APK has several DEX files", files.size > 1)
    assertEquals(GREETING, greet(DexClassLoader(files.joinToString(File.pathSeparator) { it.path }, null, null, host)))
  }

  @Test(timeout = 30_000)
  fun filesOfOnePathNeedEachOther() {
    // Ping (the plugin module's) and Pong (a module it depends on) are in two DEX files and call each other.
    val files = pluginDex().mapIndexed { i, bytes ->
      File(dir, "part$i.dex").apply {
        writeBytes(bytes)
        assertTrue(setReadOnly())
      }
    }
    @Suppress("DEPRECATION")
    fun fileOf(name: String) = files.single { file -> DexFile(file).run { entries().toList().also { close() } }.contains(name) }
    assertFalse("Ping and Pong are in one DEX file: nothing is tested", fileOf(PING) == fileOf(PONG))
    val loader = DexClassLoader(files.joinToString(File.pathSeparator) { it.path }, null, null, host)
    assertEquals("pong>ping>pong>ping", loader.loadClass(PING).getMethod("ping", Int::class.java).invoke(null, 3))
    assertSame(loader, loader.loadClass(PONG).classLoader)
  }

  @Test
  fun inMemoryLoaderLoadsHeapBuffers() {
    val buffers = pluginDex().map { ByteBuffer.wrap(it) }.toTypedArray()
    assertEquals(GREETING, greet(InMemoryDexClassLoader(buffers, host)))
  }

  @Test
  fun inMemoryLoaderLoadsDirectBuffers() {
    val buffers = pluginDex().map { bytes -> ByteBuffer.allocateDirect(bytes.size).put(bytes).apply { flip() } }.toTypedArray()
    assertEquals(GREETING, greet(InMemoryDexClassLoader(buffers, host)))
  }

  @Test
  fun inMemoryLoaderReadsFromABuffersPosition() {
    // The DEX file is the bytes between the buffer's position and its limit, and the buffer is the caller's still.
    val dex = pluginDex()
    val heap = dex.map { bytes -> ByteBuffer.wrap(ByteArray(7) + bytes + ByteArray(9), 7, bytes.size) }.toTypedArray()
    assertEquals(GREETING, greet(InMemoryDexClassLoader(heap, host)))
    val direct = dex.map { bytes ->
      ByteBuffer.allocateDirect(bytes.size + 16).apply {
        position(5)
        put(bytes)
        limit(5 + bytes.size)
        position(5)
      }
    }.toTypedArray()
    assertEquals(GREETING, greet(InMemoryDexClassLoader(direct, host)))
    for ((buffers, start) in listOf(heap to 7, direct to 5)) {
      buffers.forEachIndexed { i, buffer ->
        assertEquals(start, buffer.position())
        assertEquals(start + dex[i].size, buffer.limit())
      }
    }
  }

  @Test
  fun aBrokenFileIsPassedOver() {
    // A download cut short: the loader is made all the same, and the path's other files still answer.
    val whole = pluginDex().last()
    val broken = File(dir, "broken.dex").apply {
      writeBytes(whole.copyOf(whole.size / 2))
      assertTrue(setReadOnly())
    }
    assertThrows(ClassNotFoundException::class.java) { DexClassLoader(broken.path, null, null, host).loadClass(GREETER) }
    val path = broken.path + File.pathSeparator + pluginApk().path
    assertEquals(GREETING, greet(DexClassLoader(path, null, null, host)))
    val half = ByteBuffer.wrap(whole.copyOf(whole.size / 2))
    assertThrows(ClassNotFoundException::class.java) { InMemoryDexClassLoader(half, host).loadClass(GREETER) }
  }

  @Test
  fun eachLoaderHasItsOwnClasses() {
    val apk = pluginApk().path
    val first = DexClassLoader(apk, null, null, host)
    val second = DexClassLoader(apk, null, null, host)
    assertNotSame(first.loadClass(GREETER), second.loadClass(GREETER))
    assertEquals(GREETING, greet(first))
    // The second loader's static count starts again: "inner1", not "inner2".
    assertEquals(GREETING, greet(second))
    val other = second.loadClass(GREETER).getDeclaredConstructor().newInstance()
    assertFalse(first.loadClass(GREETER).isInstance(other))
    assertEquals(2, second.loadClass(GREETER).getField("instances").getInt(null))
    assertEquals(1, first.loadClass(GREETER).getField("instances").getInt(null))
  }

  @Test
  fun aParentIsAskedFirst() {
    // The test APK has dev.apksim.plugin.Which too.
    val loader = DexClassLoader(pluginApk().path, null, null, host)
    assertEquals("host", who(loader))
    assertSame(host, loader.loadClass(WHICH).classLoader)
  }

  @Test
  fun delegateLastAsksItsOwnFilesFirst() {
    val loader = DelegateLastClassLoader(pluginApk().path, host)
    assertEquals("plugin", who(loader))
    assertSame(loader, loader.loadClass(WHICH).classLoader)
    assertEquals(GREETING, greet(loader))
    // The platform's classes still come first, and the parent's are found after the loader's own.
    assertSame(String::class.java, loader.loadClass("java.lang.String"))
    assertSame(android.util.Base64::class.java, loader.loadClass("android.util.Base64"))
    assertSame(MainActivity::class.java, loader.loadClass(MainActivity::class.java.name))
    assertEquals("plugin resource", loader.getResourceAsStream(RESOURCE)!!.use { it.reader().readText() }.trim())
    // The plugin's own copy of a library (no device has ASM on its own): the plugin's, whatever this runtime runs on.
    assertEquals("plugin", loader.loadClass(LIBRARY).getMethod("who").invoke(null))
  }

  @Test
  fun withoutAParentOnlyThePlatformIsSeen() {
    val loader = DexClassLoader(pluginApk().path, null, null, null)
    assertEquals("plugin", who(loader))
    assertEquals("plugin", loader.loadClass(LIBRARY).getMethod("who").invoke(null))
    // Greeter uses android.util.Base64 and java.util.concurrent.Callable: the platform's, which every loader sees.
    assertEquals(GREETING, greet(loader))
    assertSame(android.util.Base64::class.java, loader.loadClass("android.util.Base64"))
    assertThrows(ClassNotFoundException::class.java) { loader.loadClass(MainActivity::class.java.name) }
  }

  @Test
  fun aMissingClassIsNotFound() {
    val loader = DexClassLoader(pluginApk().path, null, null, host)
    assertThrows(ClassNotFoundException::class.java) { loader.loadClass("dev.apksim.plugin.Missing") }
    // The loader still works after a miss.
    assertEquals(GREETING, greet(loader))
  }

  @Test
  fun aPluginExceptionKeepsItsClass() {
    val loader = DexClassLoader(pluginApk().path, null, null, host)
    val thrown = assertThrows(InvocationTargetException::class.java) {
      loader.loadClass("dev.apksim.plugin.Thrower").getMethod("fail").invoke(null)
    }.cause!!
    assertEquals("dev.apksim.plugin.Thrower\$PluginException", thrown.javaClass.name)
    assertSame(loader, thrown.javaClass.classLoader)
    assertEquals("from the plugin", thrown.message)
    assertEquals("dev.apksim.plugin.Thrower", thrown.stackTrace.first().className)
  }

  @Test
  fun theApksJavaResourcesAreFound() {
    val loader = DexClassLoader(pluginApk().path, null, null, host)
    val url = loader.getResource(RESOURCE)
    assertNotNull("getResource($RESOURCE)", url)
    assertEquals("jar", url!!.protocol)
    assertTrue("$url", url.toString().endsWith("/dexload/plugin.apk!/$RESOURCE"))
    assertEquals("plugin resource", url.openStream().use { it.reader().readText() }.trim())
    assertEquals("plugin resource", loader.getResourceAsStream(RESOURCE)!!.use { it.reader().readText() }.trim())
    assertNull(loader.getResource("dev/apksim/plugin/missing.txt"))
  }

  @Test
  @Suppress("DEPRECATION")
  fun dexFileListsItsClasses() {
    val file = DexFile(pluginApk().path)
    try {
      val names = file.entries().toList()
      assertTrue("$names", names.containsAll(listOf(GREETER, WHICH, "dev.apksim.plugin.Named", "dev.apksim.plugin.Tone")))
      assertFalse("$names", names.contains(DexLoadingTest::class.java.name))
    } finally {
      file.close()
    }
  }

  @Test
  @Suppress("DEPRECATION")
  fun theAppsOwnApkListsItsClasses() {
    // What class path scanners do (routers, event buses, old MultiDex). An installed APK is never the app's to write.
    val file = DexFile(instrumentation.targetContext.packageCodePath)
    try {
      assertTrue(file.entries().toList().contains(MainActivity::class.java.name))
    } finally {
      file.close()
    }
  }

  @Test
  fun aWritableFileIsRefused() {
    // Android 14, for apps that target it: code loaded at run time must be read-only.
    val apk = pluginApk("writable.apk", readOnly = false)
    assertTrue(apk.canWrite())
    val refused = assertThrows(SecurityException::class.java) { DexClassLoader(apk.path, null, null, host).loadClass(GREETER) }
    assertTrue(refused.message, refused.message!!.contains("Writable dex file"))
  }

  private companion object {
    const val GREETER = "dev.apksim.plugin.Greeter"
    const val WHICH = "dev.apksim.plugin.Which"
    const val PING = "dev.apksim.plugin.Ping"
    const val PONG = "dev.apksim.plugin.part.Pong"
    const val LIBRARY = "org.objectweb.asm.Type"
    const val RESOURCE = "dev/apksim/plugin/plugin.txt"
    /** static initializer, default-method super call, lambda and enum, inner class and static count, framework class. */
    const val GREETING = "static plugin:named warm inner1 ZGV4"
  }
}
