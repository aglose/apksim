package dev.apksim.composeapp

import android.content.Context
import android.content.Intent
import android.content.SharedPreferences
import android.content.pm.PackageManager
import android.database.Cursor
import android.graphics.Bitmap
import android.net.Uri
import android.os.Bundle
import android.view.View
import androidx.test.ext.junit.runners.AndroidJUnit4
import io.mockk.every
import io.mockk.mockk
import io.mockk.mockkStatic
import io.mockk.unmockkAll
import io.mockk.verify
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Test
import org.junit.runner.RunWith
import org.mockito.ArgumentMatchers.anyInt
import org.mockito.ArgumentMatchers.anyString
import org.mockito.Mockito.mock
import org.mockito.Mockito.`when`

/** Mocks of Android's own classes, which app tests make more often than of their own. */
@RunWith(AndroidJUnit4::class)
class PlatformMocksTest {
  @After
  fun unmock() = unmockkAll()

  @Test
  fun mockitoMocksAContext() {
    val context = mock(Context::class.java)
    val prefs = mock(SharedPreferences::class.java)
    `when`(context.packageCodePath).thenReturn("/some/path")
    `when`(context.getSharedPreferences(anyString(), anyInt())).thenReturn(prefs)
    `when`(prefs.getInt("a", 0)).thenReturn(3)
    assertEquals("/some/path", context.packageCodePath)
    assertEquals(3, context.getSharedPreferences("p", Context.MODE_PRIVATE).getInt("a", 0))
    assertNull(context.packageName)
  }

  @Test
  fun mockitoMocksAnIntentAndACursor() {
    val intent = mock(Intent::class.java)
    `when`(intent.getStringExtra("k")).thenReturn("v")
    `when`(intent.action).thenReturn("act")
    assertEquals("v", intent.getStringExtra("k"))
    assertEquals("act", intent.action)
    val cursor = mock(Cursor::class.java)
    `when`(cursor.moveToNext()).thenReturn(true, false)
    `when`(cursor.getString(0)).thenReturn("row")
    val rows = mutableListOf<String>()
    while (cursor.moveToNext()) rows += cursor.getString(0)
    assertEquals(listOf("row"), rows)
  }

  @Test
  fun mockkMocksAContext() {
    val manager = mockk<PackageManager>()
    val context = mockk<Context>(relaxed = true) { every { packageManager } returns manager }
    every { context.packageName } returns "some.app"
    every { manager.hasSystemFeature("x") } returns true
    assertEquals("some.app", context.packageName)
    assertEquals(true, context.packageManager.hasSystemFeature("x"))
    context.sendBroadcast(Intent("a"))
    verify(exactly = 1) { context.sendBroadcast(any()) }
  }

  @Test
  fun mockkMocksConcreteAndFinalClasses() {
    val bitmap = mockk<Bitmap>()
    every { bitmap.width } returns 12
    assertEquals(12, bitmap.width)
    val view = mockk<View>(relaxed = true)
    every { view.id } returns 5
    assertEquals(5, view.id)
    val extras = mockk<Bundle>()
    every { extras.getString("k") } returns "v"
    val intent = mockk<Intent>()
    every { intent.extras } returns extras
    every { intent.getIntExtra("n", any()) } returns 9
    assertSame(extras, intent.extras)
    assertEquals("v", intent.extras?.getString("k"))
    assertEquals(9, intent.getIntExtra("n", 1))
    // Others of the same classes are as they were.
    assertEquals(3, Bitmap.createBitmap(3, 4, Bitmap.Config.ARGB_8888).width)
    assertEquals("real", Intent("real").action)
  }

  @Test
  fun mockkMocksAStaticMethod() {
    mockkStatic(Uri::class)
    val uri = mockk<Uri>()
    every { uri.host } returns "mocked"
    every { Uri.parse("https://example.com") } returns uri
    assertEquals("mocked", Uri.parse("https://example.com").host)
    unmockkAll()
    assertEquals("example.com", Uri.parse("https://example.com").host)
  }
}
