package dev.apksim.composeapp

import android.os.Binder
import android.os.Build
import android.os.Parcel
import android.os.ParcelFileDescriptor
import android.system.Os
import android.system.OsConstants
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import java.io.File
import java.io.FileInputStream
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertThrows
import org.junit.Assume.assumeTrue
import org.junit.Test
import org.junit.runner.RunWith

/**
 * A Parcel is bytes with a position, and any of them can be read as any type (issue 1566). What is expected here is what
 * an API 37 device answers: run it on one too when it changes. Sizes and positions are written "size@position".
 */
@RunWith(AndroidJUnit4::class)
class ParcelBufferTest {
  private fun parcel(vararg ints: Int): Parcel = Parcel.obtain().apply { ints.forEach(::writeInt) }

  private fun Parcel.at(position: Int) = apply { setDataPosition(position) }

  private val Parcel.where get() = "${dataSize()}@${dataPosition()}"

  /** Every whole int, from the start. */
  private fun Parcel.ints(): List<Int> {
    setDataPosition(0)
    return buildList { while (dataAvail() >= 4) add(readInt()) }
  }

  private fun abc(): ParcelFileDescriptor {
    val file = File(InstrumentationRegistry.getInstrumentation().targetContext.cacheDir, "parcel-buffer")
    file.writeText("abc")
    return ParcelFileDescriptor.open(file, ParcelFileDescriptor.MODE_READ_ONLY)
  }

  private fun withDescriptor() = parcel().apply { abc().use { writeFileDescriptor(it.fileDescriptor) } }

  private fun Parcel.readsAbc() = readFileDescriptor()!!.use {
    Os.lseek(it.fileDescriptor, 0, OsConstants.SEEK_SET)  // duplicates share where they are
    assertEquals('a'.code, FileInputStream(it.fileDescriptor).read())
  }

  // ---- the position

  @Test
  fun aPositionPastTheEndIsKept() {
    val p = parcel(7).at(12)
    assertEquals("12@12", p.where)
    assertEquals(0, p.dataAvail())
    assertEquals(0, p.readInt())
    assertNull(p.readString())
    assertNull(p.readStrongBinder())
    assertEquals("12@12", p.where)
    assertEquals(7, p.at(0).readInt())
    assertEquals("4@4", p.where)
  }

  @Test
  fun aWritePastTheEndStaysInTheRoomThereIs() {
    val p = parcel(7).at(12)
    p.writeInt(9)
    assertEquals("16@16", p.where)
    assertEquals(9, p.at(12).readInt())

    val far = parcel(7).at(4096)
    val binder = Binder()
    assertThrows(IllegalArgumentException::class.java) { far.writeInt(9) }
    assertThrows(IllegalArgumentException::class.java) { far.writeLong(9) }
    assertThrows(IllegalArgumentException::class.java) { far.writeByteArray(ByteArray(3)) }
    assertThrows(IllegalArgumentException::class.java) { far.writeStrongBinder(binder) }
    assertThrows(IllegalArgumentException::class.java) { far.appendFrom(parcel(5), 0, 4) }
    assertThrows(OutOfMemoryError::class.java) { far.writeString("a") }
    assertEquals("4096@4096", far.where)
    assertEquals("4@0", far.at(0).where)
    assertThrows(IllegalArgumentException::class.java) { parcel().at(8).writeInt(9) }  // no room at all yet
  }

  @Test
  fun theSizeAndCapacityMoveThePosition() {
    val p = parcel(7).at(40)
    p.setDataCapacity(1000)
    assertEquals("40@40", p.where)
    p.setDataSize(20)
    assertEquals("20@20", p.where)
    p.at(8).setDataSize(16)
    assertEquals("16@8", p.where)
    assertThrows(IllegalArgumentException::class.java) { p.setDataSize(-1) }
    assertThrows(IllegalArgumentException::class.java) { p.setDataCapacity(-1) }
  }

  // ---- appendFrom

  @Test
  fun appendFromWritesAtThePosition() {
    val middle = parcel(1, 2, 3).at(4)
    middle.appendFrom(parcel(5), 0, 4)
    assertEquals("12@8", middle.where)
    assertEquals(listOf(1, 5, 3), middle.ints())

    val across = parcel(1, 2, 3).at(8)
    across.appendFrom(parcel(5, 6, 7), 0, 12)
    assertEquals("20@20", across.where)
    assertEquals(listOf(1, 2, 5, 6, 7), across.ints())

    val past = parcel(1).at(8)
    past.appendFrom(parcel(5), 0, 4)
    assertEquals("12@12", past.where)
    assertEquals(5, past.at(8).readInt())

    val itself = parcel(1, 2)
    itself.appendFrom(itself, 0, 8)
    assertEquals(listOf(1, 2, 1, 2), itself.ints())
  }

  @Test
  fun appendFromTakesAnyRangeOfTheData() {
    val string = parcel().apply { writeString("abcd") }
    val p = parcel()
    p.appendFrom(string, 4, 8)
    assertEquals(listOf(0x00620061, 0x00640063), p.ints())

    val odd = parcel(1)
    odd.appendFrom(parcel(0x04030201, 0x08070605), 1, 6)
    assertEquals("10@10", odd.where)
    assertArrayEquals(byteArrayOf(1, 0, 0, 0, 2, 3, 4, 5, 6, 7), odd.marshall())

    for ((offset, length) in listOf(0 to 8, 8 to 4, 0 to -4, -4 to 4)) {
      val to = parcel()
      assertThrows(IllegalArgumentException::class.java) { to.appendFrom(parcel(5), offset, length) }
      assertEquals("0@0", to.where)
    }
  }

  // ---- one type read as another

  @Test
  fun tooLittleLeftAnswersZeroInPlace() {
    val p = parcel(7).at(0)
    assertEquals(0L, p.readLong())
    assertEquals(0.0, p.readDouble(), 0.0)
    assertEquals("4@0", p.where)
    assertEquals(7, p.readInt())
  }

  @Test
  fun numbersAreTheirBits() {
    val long = parcel().apply { writeLong(0x100000002L) }.at(0)
    assertEquals(2, long.readInt())
    assertEquals(1, long.readInt())
    assertEquals(0x100000002L, parcel(2, 1).at(0).readLong())
    assertEquals(0x300000001L, parcel(2, 1, 3, 4).at(4).readLong())
    assertEquals(0x06050403, parcel(0x04030201, 0x08070605).at(2).readInt())
    assertEquals(1f, parcel(0x3f800000).at(0).readFloat(), 0f)
    assertEquals(0x3f800000, parcel().apply { writeFloat(1f) }.at(0).readInt())
    assertEquals(1.0, parcel(0, 0x3ff00000).at(0).readDouble(), 0.0)
    assertEquals(0x7fc01234, parcel(0x7fc01234).at(0).readFloat().toRawBits())
    assertEquals((-0f).toRawBits(), parcel().apply { writeFloat(-0f) }.at(0).readFloat().toRawBits())
  }

  @Test
  fun stringsAreALengthAndTheirCharacters() {
    assertEquals(listOf(2, 0x00620061, 0), parcel().apply { writeString("ab") }.ints())
    assertEquals("ab", parcel(2, 0x00620061, 0).at(0).readString())
    for ((ints, where) in listOf(
      intArrayOf(-1) to "4@4",
      intArrayOf(5) to "4@4",  // says five, has none
      intArrayOf(-7, 0, 0) to "12@4",
      intArrayOf(Int.MAX_VALUE, 0, 0) to "12@4",
      intArrayOf(2, 0x00620061, 5) to "12@12",  // no zero at the end
    )) {
      val p = parcel(*ints).at(0)
      assertNull(p.readString())
      assertEquals(where, p.where)
    }
    val half = "\ud83d x\u0000y"
    assertEquals(half, parcel().apply { writeString(half) }.at(0).readString())
  }

  @Test
  fun arraysAreALengthAndTheirBytes() {
    assertEquals(listOf(5, 0x04030201, 5), parcel().apply { writeByteArray(byteArrayOf(1, 2, 3, 4, 5)) }.ints())
    assertArrayEquals(byteArrayOf(1, 2, 3), parcel(3, 0x04030201).at(0).createByteArray())
    assertNull(parcel(50, 1).at(0).createByteArray())
    assertNull(parcel(-5, 1).at(0).createByteArray())
    assertNull(parcel(3, 0x04030201).apply { setDataSize(7) }.at(0).createByteArray())  // no room for its padding
    val p = parcel().apply { writeByteArray(byteArrayOf(1, 2, 3, 4)) }.at(0)
    assertThrows(RuntimeException::class.java) { p.readByteArray(ByteArray(2)) }
    assertEquals("8@4", p.where)
    assertThrows(ArrayIndexOutOfBoundsException::class.java) { p.writeByteArray(ByteArray(4), 2, 4) }
  }

  /**
   * The length of an array nobody wrote is 0. It is an empty one at the end of what was written, and null in a Parcel
   * with no room allocated, as a local call's reply that nobody wrote to, or past the end.
   */
  @Test
  fun anArrayNobodyWroteIsEmptyOrNull() {
    val local = object : Binder() {
      override fun onTransact(code: Int, data: Parcel, reply: Parcel?, flags: Int) = true
    }
    val reply = parcel().also { local.transact(Binder.FIRST_CALL_TRANSACTION, parcel(), it, 0) }
    for (p in listOf(parcel(), reply, parcel().at(8), parcel(7).at(12))) {
      val where = p.where
      assertNull(where, p.createByteArray())
      assertThrows(where, RuntimeException::class.java) { p.readByteArray(ByteArray(0)) }
      assertEquals(where, p.where)
    }
    val room = parcel().apply { setDataCapacity(64) }
    // What a call to another process gives for a reply nobody wrote to: no bytes, but a buffer.
    val received = parcel().apply { unmarshall(ByteArray(0), 0, 0) }
    for (p in listOf(room, received, parcel(7), parcel(7).apply { setDataSize(0) })) {
      val where = p.where
      assertArrayEquals(where, ByteArray(0), p.createByteArray())
      p.readByteArray(ByteArray(0))
      assertThrows(where, RuntimeException::class.java) { p.readByteArray(ByteArray(1)) }
      assertEquals(where, p.where)
    }
  }

  // ---- written over, cut and grown

  @Test
  fun aPartWrittenOverIsReadWithTheRest() {
    val long = parcel().apply { writeLong(-1L) }.at(0)
    long.writeInt(0)
    assertEquals(-0x100000000L, long.at(0).readLong())

    val string = parcel().apply { writeString("abcdef") }.at(8)
    string.writeInt(0x00590058)
    assertEquals("abXYef", string.at(0).readString())

    val bytes = parcel().apply { writeByteArray(byteArrayOf(1, 2, 3, 4, 5, 6)) }.at(8)
    bytes.writeInt(9)
    assertArrayEquals(byteArrayOf(1, 2, 3, 4, 9, 0), bytes.at(0).createByteArray())

    val ints = parcel(1, 2, 3, 4).at(4)
    ints.writeString("a")
    assertEquals(listOf(1, 1, 'a'.code, 4), ints.ints())
  }

  @Test
  fun aSmallerSizeCutsWhatWasWritten() {
    assertNull(parcel().apply { writeString("abcd"); setDataSize(8) }.at(0).readString())
    val long = parcel().apply { writeLong(0x100000002L); setDataSize(4) }.at(0)
    assertEquals(0L, long.readLong())
    assertEquals(2, long.readInt())
  }

  /** What was never written has whatever the memory held on a device: only that it is read is the same. */
  @Test
  fun aLargerSizeCanBeRead() {
    val p = parcel(7).apply { setDataSize(12) }.at(4)
    p.readInt()
    p.readInt()
    assertEquals("12@12", p.where)
    val again = parcel(1, 2, 3)
    again.setDataSize(4)
    again.setDataSize(12)
    assertEquals(listOf(1, 2, 3), again.ints())
  }

  // ---- binders and descriptors

  @Test
  fun aBindersBytesAreNotRead() {
    val binder = Binder()
    val p = parcel(1).apply { writeStrongBinder(binder); writeInt(5) }.at(0)
    assertEquals("36@0", p.where)
    assertEquals(0L, p.readLong())  // the int before it and its first four
    assertEquals("36@8", p.where)
    assertEquals(0, p.readInt())
    assertNull(p.at(8).readStrongBinder())
    assertEquals("36@32", p.where)
    assertEquals(5, p.readInt())
    assertSame(binder, p.at(4).readStrongBinder())

    val array = parcel(8).apply { writeStrongBinder(binder) }.at(0)
    assertNull(array.createByteArray())
    assertEquals("32@12", array.where)
  }

  @Test
  fun aBinderIsNotWrittenOver() {
    val binder = Binder()
    val p = parcel(1).apply { writeStrongBinder(binder) }.at(4)
    assertThrows(SecurityException::class.java) { p.writeInt(5) }
    assertThrows(SecurityException::class.java) { p.writeByteArray(ByteArray(4)) }
    assertThrows(SecurityException::class.java) { p.writeStrongBinder(null) }
    assertThrows(SecurityException::class.java) { p.appendFrom(parcel(5), 0, 4) }
    assertThrows(OutOfMemoryError::class.java) { p.writeString("a") }
    assertThrows(SecurityException::class.java) { p.at(0).writeLong(5) }
    assertEquals("32@0", p.where)
    assertEquals(1, p.readInt())
    assertSame(binder, p.readStrongBinder())
  }

  @Test
  fun onlyAWholeBinderIsOne() {
    val binder = Binder()
    val one = parcel().apply { writeStrongBinder(binder) }
    val cut = parcel()
    cut.appendFrom(one, 0, 20)
    cut.writeLong(0)
    assertNull(cut.at(0).readStrongBinder())
    one.setDataSize(20)
    one.setDataSize(28)
    assertNull(one.at(0).readStrongBinder())

    val few = parcel(1, 2).at(0)
    assertNull(few.readStrongBinder())
    assertEquals("8@0", few.where)
    val ints = parcel(1, 2, 3, 4, 5, 6, 7, 8).at(0)
    assertNull(ints.readStrongBinder())
    assertEquals("32@24", ints.where)
    val none = parcel().apply { writeStrongBinder(null); writeInt(5) }.at(0)
    assertNull(none.readStrongBinder())
    assertEquals(5, none.readInt())
  }

  @Test
  fun appendFromTakesTheBindersAlong() {
    val binder = Binder()
    val from = parcel(1).apply { writeStrongBinder(binder) }
    val p = parcel(9, 0, 0, 0, 0, 0, 0, 0, 0, 7).at(4)
    p.appendFrom(from, 0, from.dataSize())
    from.recycle()
    assertEquals("40@36", p.where)
    assertSame(binder, p.at(8).readStrongBinder())
    assertEquals(7, p.readInt())
  }

  @Test
  fun aDescriptorKeepsToItsPlace() {
    val p = withDescriptor()
    assertEquals("24@24", p.where)
    assertEquals(0, p.at(0).readInt())
    assertThrows(SecurityException::class.java) { p.at(0).writeInt(1) }
    assertThrows(SecurityException::class.java) { p.at(0).appendFrom(parcel(1, 2, 3, 4, 5, 6), 0, 24) }
    assertNull(p.at(0).readStrongBinder())
    p.at(0).readsAbc()

    val middle = parcel(1, 2, 3, 4, 5, 6, 7, 8).at(4)
    middle.appendFrom(p, 0, 24)
    p.recycle()  // each has a descriptor of its own
    assertEquals("32@28", middle.where)
    middle.at(4).readsAbc()
    assertEquals(8, middle.readInt())

    val cut = withDescriptor()
    cut.setDataSize(20)
    cut.setDataSize(24)
    assertNull(cut.at(0).readFileDescriptor())
    assertNull(parcel(1, 2, 3, 4, 5, 6).at(0).readFileDescriptor())
  }

  // ---- marshalled

  @Test
  fun marshalledDataIsTheBytes() {
    val p = parcel(1).apply {
      writeLong(2)
      writeString("a")
      writeFloat(1f)
      writeByteArray(byteArrayOf(7, 8, 9))
    }
    val bytes = "01000000 0200000000000000 0100000061000000 0000803f 0300000007080900".bytes()
    assertArrayEquals(bytes, p.marshall())
    val back = parcel(5, 5, 5)
    back.unmarshall(byteArrayOf(9) + bytes, 1, bytes.size)
    assertEquals("${bytes.size}@${bytes.size}", back.where)
    back.at(0).isTheSame()

    val odd = parcel()
    odd.unmarshall(byteArrayOf(1, 2, 3, 4, 5), 0, 5)
    assertArrayEquals(byteArrayOf(1, 2, 3, 4, 5, 0, 0, 0), odd.marshall())
    val binder = parcel().apply { writeStrongBinder(Binder()) }
    assertThrows(RuntimeException::class.java) { binder.marshall() }
  }

  /** apksim's marshalled form was Robolectric's, a Java stream, and files on disk hold it (checkpoints, health records). */
  @Test
  fun theOldMarshalledFormIsRead() {
    assumeTrue("apksim's own", Build.FINGERPRINT == "robolectric")
    val old = OLD_FORM.bytes()
    val p = parcel()
    p.unmarshall(old, 0, old.size)
    p.at(0).isTheSame()
  }

  private fun Parcel.isTheSame() {
    assertEquals(1, readInt())
    assertEquals(2L, readLong())
    assertEquals("a", readString())
    assertEquals(1f, readFloat(), 0f)
    assertArrayEquals(byteArrayOf(7, 8, 9), createByteArray())
    assertEquals(0, dataAvail())
  }

  private fun String.bytes() = filter { it != ' ' }.chunked(2).map { it.toInt(16).toByte() }.toByteArray()

  private companion object {
    /** What marshall answered for the values above. */
    const val OLD_FORM = "aced000577080000000600000004737200116a6176612e6c616e672e496e746567657212e2a0a4f7818738020001" +
      "49000576616c7565787200106a6176612e6c616e672e4e756d62657286ac951d0b94e08b02000078700000000177040000000873" +
      "72000e6a6176612e6c616e672e4c6f6e673b8be490cc8f23df0200014a000576616c75657871007e000100000000000000027704" +
      "00000008740001617704000000047372000f6a6176612e6c616e672e466c6f6174daedc9a2db3cf0ec02000146000576616c7565" +
      "7871007e00013f8000007704000000047371007e000000000003770400000004757200025b42acf317f8060854e0020000787000" +
      "000003070809"
  }
}
