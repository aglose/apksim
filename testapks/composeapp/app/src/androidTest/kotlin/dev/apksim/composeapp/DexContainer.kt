package dev.apksim.composeapp

import java.io.ByteArrayOutputStream
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.security.MessageDigest
import java.util.zip.Adler32

/**
 * Writes a DEX container (format 041): several logical DEX files in one, each with one class whose static `who()`
 * answers a string. As the format says (source.android.com, "Dalvik executable format"): a header of 0x78 bytes each,
 * `file_size` the distance to the next header, every offset from the start of the container, and data a file may share
 * with a later one. Here all strings are behind the last header, so a reader that took offsets from its own header, or
 * stopped at its own file_size, would find none.
 */
object DexContainer {
  /** [classes]: the class ("a.b.C") of each logical file, and what its `who()` answers. */
  fun of(vararg classes: Pair<String, String>): ByteArray {
    val files = classes.map { (name, answer) -> Logical("L" + name.replace('.', '/') + ";", answer) }
    var at = 0
    for (f in files) {
      f.header = at
      at += f.tablesSize()
    }
    // The shared string data, then the container's end.
    val pool = LinkedHashMap<String, Int>()
    val text = ByteArrayOutputStream()
    for (s in files.flatMap { it.strings }.distinct()) {
      pool[s] = at + text.size()
      text.write(s.length)  // ULEB128 of a short ASCII string
      text.write(s.toByteArray())
      text.write(0)
    }
    while ((at + text.size()) % 4 != 0) text.write(0)
    val out = ByteBuffer.allocate(at + text.size()).order(ByteOrder.LITTLE_ENDIAN)
    for (f in files) f.write(out, pool)
    out.position(at)
    out.put(text.toByteArray())
    files.forEachIndexed { i, f -> f.seal(out, if (i + 1 < files.size) files[i + 1].header else out.capacity()) }
    return out.array()
  }

  /** The checksum of the logical file at [header] worked out again, for a test that changed a byte of it on purpose. */
  fun sum(dex: ByteArray, header: Int, size: Int): Int =
    Adler32().apply { update(dex, header + 12, size - 12) }.value.toInt()

  private class Logical(val type: String, val answer: String) {
    var header = 0
    val strings = sortedSetOf("L", OBJECT, STRING, type, answer, "who").toList()
    private val types = listOf(type, OBJECT, STRING).sortedBy { strings.indexOf(it) }

    private val stringIds get() = header + HEADER
    private val typeIds get() = stringIds + strings.size * 4
    private val protoIds get() = typeIds + types.size * 4
    private val methodIds get() = protoIds + 12
    private val classDefs get() = methodIds + 8
    private val code get() = classDefs + 32
    private val classData get() = code + 16 + 6
    private val map get() = (classData + 4 + 1 + 1 + 5 + 3) / 4 * 4

    fun tablesSize() = map + 4 + 10 * 12 - header

    fun write(b: ByteBuffer, pool: Map<String, Int>) {
      b.position(header)
      b.put("dex\n041\u0000".toByteArray())
      b.putInt(header + 0x24, HEADER)
      b.putInt(header + 0x28, 0x12345678)
      b.putInt(header + 0x34, map)
      table(b, 0x38, strings.size, stringIds)
      table(b, 0x40, types.size, typeIds)
      table(b, 0x48, 1, protoIds)
      table(b, 0x50, 0, 0)
      table(b, 0x58, 1, methodIds)
      table(b, 0x60, 1, classDefs)
      b.putInt(header + 0x70, b.capacity())
      b.putInt(header + 0x74, header)
      strings.forEachIndexed { i, s -> b.putInt(stringIds + i * 4, pool.getValue(s)) }
      types.forEachIndexed { i, t -> b.putInt(typeIds + i * 4, strings.indexOf(t)) }
      b.putInt(protoIds, strings.indexOf("L")).putInt(protoIds + 4, types.indexOf(STRING)).putInt(protoIds + 8, 0)
      b.putShort(methodIds, types.indexOf(type).toShort()).putShort(methodIds + 2, 0).putInt(methodIds + 4, strings.indexOf("who"))
      for ((i, v) in listOf(types.indexOf(type), 1, types.indexOf(OBJECT), 0, -1, 0, classData, 0).withIndex()) {
        b.putInt(classDefs + i * 4, v)
      }
      // one register, no arguments; const-string v0, answer; return-object v0
      b.putShort(code, 1).putInt(code + 12, 3)
      b.putShort(code + 16, 0x001a).putShort(code + 18, strings.indexOf(answer).toShort()).putShort(code + 20, 0x0011)
      b.position(classData)
      for (v in listOf(0, 0, 1, 0, 0, 0x9 /* public static */, code)) uleb(b, v)
      val items = listOf(0x0000 to header, 0x0001 to stringIds, 0x0002 to typeIds, 0x0003 to protoIds, 0x0005 to methodIds,
        0x0006 to classDefs, 0x2001 to code, 0x2000 to classData, 0x1000 to map, 0x2002 to pool.getValue(strings.first()))
      b.position(map)
      b.putInt(items.size)
      for ((kind, offset) in items) {
        val count = when (kind) { 0x0001, 0x2002 -> strings.size; 0x0002 -> types.size; else -> 1 }
        b.putShort(kind.toShort()).putShort(0).putInt(count).putInt(offset)
      }
    }

    /** The sizes and sums, last: [end] is the next header or the container's end. */
    fun seal(b: ByteBuffer, end: Int) {
      val size = end - header
      b.putInt(header + 0x20, size)
      val sha = MessageDigest.getInstance("SHA-1").run {
        update(b.array(), header + 0x20, size - 0x20)
        digest()
      }
      b.position(header + 0x0c)
      b.put(sha)
      b.putInt(header + 8, sum(b.array(), header, size))
    }

    private fun table(b: ByteBuffer, at: Int, count: Int, offset: Int) {
      b.putInt(header + at, count).putInt(header + at + 4, offset)
    }

    private fun uleb(b: ByteBuffer, value: Int) {
      var v = value
      while (v > 0x7f) {
        b.put((v and 0x7f or 0x80).toByte())
        v = v ushr 7
      }
      b.put(v.toByte())
    }
  }

  private const val HEADER = 0x78
  private const val OBJECT = "Ljava/lang/Object;"
  private const val STRING = "Ljava/lang/String;"
}
