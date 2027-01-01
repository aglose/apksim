package dev.apksim.composeapp

import android.os.Build
import androidx.test.ext.junit.runners.AndroidJUnit4
import org.junit.Assert.assertEquals
import org.junit.Assume.assumeTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.mockito.MockMakers
import org.mockito.Mockito.mock
import org.mockito.Mockito.withSettings
import org.mockito.Mockito.verify
import org.mockito.Mockito.`when`

/**
 * Mockito works with the mock maker an Android test APK ships: mockito-android's, which is for ART, becomes Mockito's
 * JVM subclass maker in a test run (`--mock-maker auto`, the default).
 */
@RunWith(AndroidJUnit4::class)
class MockitoTest {
  /** Open, as a class Mockito's subclass maker can mock must be. */
  open class Greeter {
    open fun greet(name: String): String = "Hello, $name"
  }

  @Test
  fun aMockIsStubbedAndVerified() {
    val greeter = mock(Greeter::class.java)
    `when`(greeter.greet("test")).thenReturn("stubbed")
    assertEquals("stubbed", greeter.greet("test"))
    verify(greeter).greet("test")
  }

  /**
   * Mockito's inline mock maker for one mock, on a final class of the app: it retransforms the class through Byte
   * Buddy's agent (apksim's in-process one, JvmAgent). On ART that maker is the JVM's and fails, so apksim only.
   */
  @Test
  fun aFinalClassIsMockedInline() {
    assumeTrue("Mockito's inline maker is the JVM's", Build.FINGERPRINT == "robolectric")
    val place = mock(Place::class.java, withSettings().mockMaker(MockMakers.INLINE))
    `when`(place.name).thenReturn("inline")
    assertEquals("inline", place.name)
    verify(place).name
    assertEquals("Item 2", Place(2).name)
  }

  @Test
  fun anInterfaceIsMocked() {
    @Suppress("UNCHECKED_CAST")
    val supplier = mock(java.util.function.Supplier::class.java) as java.util.function.Supplier<String>
    `when`(supplier.get()).thenReturn("value")
    assertEquals("value", supplier.get())
  }
}
