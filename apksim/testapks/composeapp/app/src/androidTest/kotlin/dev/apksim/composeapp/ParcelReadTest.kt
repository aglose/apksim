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

  @Test
  fun seekingAndShortReadsDoNotChangeTheWrittenData() {
    val parcel = Parcel.obtain()
    try {
      parcel.writeInt(73)
      parcel.setDataPosition(12)
      assertEquals(0, parcel.dataAvail())
      assertEquals(0, parcel.readInt())
      assertEquals(12, parcel.dataPosition())
      parcel.setDataPosition(0)
      assertEquals(4, parcel.dataSize())
      assertEquals(0L, parcel.readLong())
      assertEquals(0.0, parcel.readDouble(), 0.0)
      assertEquals(0, parcel.dataPosition())
      assertEquals(73, parcel.readInt())
    } finally {
      parcel.recycle()
    }
  }

  @Test
  fun appendFromOverwritesAtTheCursorAndKeepsTheTail() {
    val source = Parcel.obtain()
    val destination = Parcel.obtain()
    try {
      source.writeInt(42)
      destination.writeInt(1)
      destination.writeInt(2)
      destination.writeInt(3)
      destination.setDataPosition(4)
      destination.appendFrom(source, 0, 4)
      assertEquals(8, destination.dataPosition())
      assertEquals(12, destination.dataSize())
      assertEquals(4, source.dataPosition())
      destination.setDataPosition(0)
      assertEquals(1, destination.readInt())
      assertEquals(42, destination.readInt())
      assertEquals(3, destination.readInt())
    } finally {
      destination.recycle()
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
