package dev.apksim.composeapp

import android.graphics.Bitmap
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.android.dx.mockito.inline.extended.ExtendedMockito
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test
import org.junit.runner.RunWith
import org.mockito.Mockito.mock
import org.mockito.Mockito.spy
import org.mockito.Mockito.verify
import org.mockito.Mockito.`when`

@RunWith(AndroidJUnit4::class)
class DexmakerInlineTest {
  class Final { fun name() = "real"; fun other() = name() + "!" }
  object Statics { @JvmStatic fun now() = 5L }

  @Test
  fun aFinalClass() {
    val m = mock(Final::class.java)
    `when`(m.name()).thenReturn("mocked")
    assertEquals("mocked", m.name())
    assertNull(m.other())
    verify(m).other()
    assertEquals("real!", Final().other())
  }

  @Test
  fun aSpy() {
    val s = spy(Final())
    assertEquals("real!", s.other())
    ExtendedMockito.doReturn("spied").`when`(s).name()
    assertEquals("spied!", s.other())
  }

  @Test
  fun platformClasses() {
    val b = mock(Bitmap::class.java)
    `when`(b.width).thenReturn(4)
    assertEquals(4, b.width)
    assertEquals(3, Bitmap.createBitmap(3, 3, Bitmap.Config.ARGB_8888).width)
  }

  @Test
  fun statics() {
    val session = ExtendedMockito.mockitoSession().initMocks(this).mockStatic(Statics::class.java).mockStatic(android.text.TextUtils::class.java).startMocking()
    try {
      `when`(Statics.now()).thenReturn(9L)
      assertEquals(9L, Statics.now())
      `when`(android.text.TextUtils.getTrimmedLength("x")).thenReturn(8)
      assertEquals(8, android.text.TextUtils.getTrimmedLength("x"))
      ExtendedMockito.verify { Statics.now() }
    } finally { session.finishMocking() }
    assertEquals(5L, Statics.now())
    assertEquals(1, android.text.TextUtils.getTrimmedLength("x"))
  }
}
