package dev.apksim.composeapp

import android.os.Parcel
import androidx.test.ext.junit.runners.AndroidJUnit4
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class ParcelReadTest {
  // OpenUDID reads an int immediately after writing it, without rewinding. Android leaves the cursor at the end.
  @Test
  fun readAtEndAfterWrite() {
    val parcel = Parcel.obtain()
    try {
      parcel.writeInt(73)
      checkEnd(parcel)
    } finally {
      parcel.recycle()
    }
  }

  @Test
  fun readAtEndAfterAppend() {
    val source = Parcel.obtain()
    val copy = Parcel.obtain()
    try {
      source.writeInt(73)
      copy.appendFrom(source, 0, source.dataSize())
      checkEnd(copy)
    } finally {
      copy.recycle()
      source.recycle()
    }
  }

  private fun checkEnd(parcel: Parcel) {
    assertEquals(0, parcel.readInt())
    assertEquals(0L, parcel.readLong())
    assertEquals(0f, parcel.readFloat(), 0f)
    assertEquals(0.0, parcel.readDouble(), 0.0)
    assertNull(parcel.readString())
    assertNull(parcel.readStrongBinder())
    assertEquals(0, parcel.createByteArray()!!.size)
    assertEquals(4, parcel.dataPosition())
    parcel.setDataPosition(0)
    assertEquals(73, parcel.readInt())
    assertEquals(0, parcel.readInt())
  }
}
