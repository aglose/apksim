package dev.apksim.composeapp

import android.content.Intent
import android.content.pm.PackageManager
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import java.lang.invoke.MethodHandles
import java.lang.invoke.MethodType
import java.lang.reflect.InvocationTargetException
import java.lang.reflect.Method
import org.junit.Assert.assertEquals
import org.junit.Assert.assertSame
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith

/**
 * What a call by reflection throws (Android 16's art/runtime/reflection.cc, InvokeMethodImpl): an exception of the
 * method itself comes in an InvocationTargetException, whoever wrote the method. One that stops the call before the
 * method runs, an argument that does not fit or a class that fails to initialize, comes as it is.
 */
@RunWith(AndroidJUnit4::class)
class ReflectedExceptionsTest {
  private val pm = InstrumentationRegistry.getInstrumentation().targetContext.packageManager

  /** A platform method that ends in a NullPointerException of its own. */
  private val platform = PackageManager::class.java.getMethod("getLaunchIntentSenderForPackage", String::class.java)

  class Own {
    fun divide(by: Int): Int = 7 / by
  }

  object Broken {
    init { if (System.nanoTime() != 0L) throw IllegalStateException("no such luck") }
    @JvmStatic fun call() = 1
  }

  class BrokenToo {
    companion object { @JvmField val made: Int = Integer.parseInt("none") }
  }

  private val divide = Own::class.java.getMethod("divide", Int::class.javaPrimitiveType)

  private fun cause(call: () -> Unit): Throwable = assertThrows(InvocationTargetException::class.java) { call() }.targetException

  /** The trace has this test's own method further out. */
  private fun traced(thrown: Throwable, test: String) {
    val trace = thrown.stackTrace.map { it.className + "." + it.methodName }
    assertTrue("$test in $trace", ReflectedExceptionsTest::class.java.name + "." + test in trace)
  }

  @Test
  fun aPlatformMethodsExceptionIsWrapped() {
    val thrown = cause { platform.invoke(pm, null) }
    assertEquals(NullPointerException::class.java, thrown.javaClass)
    traced(thrown, "aPlatformMethodsExceptionIsWrapped")
  }

  @Test
  fun aPlatformConstructorsExceptionIsWrapped() {
    val thrown = cause { Intent::class.java.getConstructor(Intent::class.java).newInstance(null) }
    assertEquals(NullPointerException::class.java, thrown.javaClass)
    traced(thrown, "aPlatformConstructorsExceptionIsWrapped")
  }

  @Test
  fun anAppMethodsExceptionIsWrapped() {
    val thrown = cause { divide.invoke(Own(), 0) }
    assertEquals(ArithmeticException::class.java, thrown.javaClass)
    assertEquals("divide", thrown.stackTrace[0].methodName)
    traced(thrown, "anAppMethodsExceptionIsWrapped")
  }

  @Test
  fun theWrapperHasATraceOfItsOwn() {
    traced(assertThrows(InvocationTargetException::class.java) { platform.invoke(pm, null) }, "theWrapperHasATraceOfItsOwn")
  }

  @Test
  fun aCallThatCannotBeMadeIsNotWrapped() {
    for ((method, receiver) in listOf(divide to Own(), platform to pm)) {
      val right: Any = if (receiver === pm) "a" else 1
      assertThrows(NullPointerException::class.java) { method.invoke(null, right) }
      assertThrows(IllegalArgumentException::class.java) { method.invoke("not one", right) }
      assertThrows(IllegalArgumentException::class.java) { method.invoke(receiver, Any()) }
      assertThrows(IllegalArgumentException::class.java) { method.invoke(receiver) }
      assertThrows(IllegalArgumentException::class.java) { method.invoke(receiver, right, right) }
    }
    assertThrows(IllegalArgumentException::class.java) { divide.invoke(Own(), null) }
  }

  @Test
  fun aClassThatFailsToInitializeIsNotWrapped() {
    val method = Class.forName(Broken::class.java.name, false, javaClass.classLoader).getMethod("call")
    val first = assertThrows(ExceptionInInitializerError::class.java) { method.invoke(null) }
    assertEquals("no such luck", first.exception.message)
    assertThrows(NoClassDefFoundError::class.java) { method.invoke(null) }
    val made = Class.forName(BrokenToo::class.java.name, false, javaClass.classLoader).getConstructor()
    assertTrue(assertThrows(ExceptionInInitializerError::class.java) { made.newInstance() }.exception is NumberFormatException)
  }

  /** Method.invoke is a method too, so what it throws is wrapped once more. */
  @Test
  fun aReflectedCallOfInvokeIsWrapped() {
    val invoke = Method::class.java.getMethod("invoke", Any::class.java, arrayOf<Any>().javaClass)
    val thrown = cause { invoke.invoke(platform, pm, arrayOf<Any?>(null)) } as InvocationTargetException
    assertEquals(NullPointerException::class.java, thrown.targetException.javaClass)
  }

  /** The platform method as a handle. The bound one throws in the call, the other for its null receiver. */
  private val handle = MethodHandles.publicLookup().unreflect(platform)
  private val handles = listOf(
    handle.bindTo(pm).asType(MethodType.methodType(Any::class.java, String::class.java)),
    MethodHandles.insertArguments(handle, 1, "a").asType(MethodType.methodType(Any::class.java, PackageManager::class.java)),
  )

  @Test
  fun aMethodHandleCatchesAPlatformMethodsException() {
    val handler = MethodHandles.dropArguments(MethodHandles.constant(Any::class.java, "caught"), 0, NullPointerException::class.java)
    for (target in handles) {
      val guarded = MethodHandles.catchException(target, NullPointerException::class.java, handler)
      assertEquals("caught", guarded.invokeWithArguments(listOf<Any?>(null)))
    }
  }

  class Cleanup {
    val seen = mutableListOf<Throwable?>()
    fun clean(thrown: Throwable?, result: Any?): Any? = result.also { seen += thrown }
  }

  @Test
  fun aMethodHandleCleansUpAfterAPlatformMethodsException() {
    val cleanup = Cleanup()
    val clean = MethodHandles.lookup().findVirtual(Cleanup::class.java, "clean",
      MethodType.methodType(Any::class.java, Throwable::class.java, Any::class.java)).bindTo(cleanup)
    for (target in handles) {
      val thrown = assertThrows(NullPointerException::class.java) { MethodHandles.tryFinally(target, clean).invokeWithArguments(listOf<Any?>(null)) }
      assertSame(thrown, cleanup.seen.removeAt(0))
    }
    assertTrue(cleanup.seen.isEmpty())
  }
}
