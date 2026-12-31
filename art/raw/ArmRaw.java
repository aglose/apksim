package dev.apksim.art;

import jdk.internal.misc.Unsafe;

/**
 * Little-endian and atomic access to the byte arrays that back guest pages. Byte array VarHandles offer no
 * atomic modes on current JDKs and need C2 to be fast, so this class alone is compiled against the JDK's
 * own accessors (scripts/build-art.*). The jar's Add-Exports entry, or art/jvm.options, opens the package.
 * Callers check bounds: every offset below is an index into the array.
 */
final class ArmRaw {
  static final Unsafe U = Unsafe.getUnsafe();
  private static final long BASE, LONGS;

  static {
    if (java.nio.ByteOrder.nativeOrder() != java.nio.ByteOrder.LITTLE_ENDIAN)
      throw new UnsupportedOperationException("ARM64 interpretation needs a little-endian host");
    // JDK 25 widened these fields and arrayBaseOffset's return type from int to long.
    // Field.getLong accepts both, even when a different JDK built the jar.
    try {
      BASE = Unsafe.class.getField("ARRAY_BYTE_BASE_OFFSET").getLong(null);
      LONGS = Unsafe.class.getField("ARRAY_LONG_BASE_OFFSET").getLong(null);
    } catch (ReflectiveOperationException e) {
      throw new ExceptionInInitializerError(e);
    }
  }

  private ArmRaw() {}

  // Where a register is in its array, for translated code.
  static long slot(int n) { return LONGS + 8L * n; }

  // The offset is a guest address without its page number. It stays a long, which saves C1 some conversions.
  static long r1(byte[] b, long i) { return U.getByte(b, BASE + i) & 255L; }
  static long r2(byte[] b, long i) { return U.getChar(b, BASE + i); }
  static long r4(byte[] b, long i) { return U.getInt(b, BASE + i) & 0xffffffffL; }
  static long r8(byte[] b, long i) { return U.getLong(b, BASE + i); }
  static void w1(byte[] b, long i, long v) { U.putByte(b, BASE + i, (byte) v); }
  static void w2(byte[] b, long i, long v) { U.putChar(b, BASE + i, (char) v); }
  static void w4(byte[] b, long i, long v) { U.putInt(b, BASE + i, (int) v); }
  static void w8(byte[] b, long i, long v) { U.putLong(b, BASE + i, v); }

  // The same with a constant to add, which joins the one for the array's header.
  static long r1(byte[] b, long i, long by) { return U.getByte(b, BASE + by + i) & 255L; }
  static long r2(byte[] b, long i, long by) { return U.getChar(b, BASE + by + i); }
  static long r4(byte[] b, long i, long by) { return U.getInt(b, BASE + by + i) & 0xffffffffL; }
  static long r8(byte[] b, long i, long by) { return U.getLong(b, BASE + by + i); }
  static void w1(byte[] b, long i, long by, long v) { U.putByte(b, BASE + by + i, (byte) v); }
  static void w2(byte[] b, long i, long by, long v) { U.putChar(b, BASE + by + i, (char) v); }
  static void w4(byte[] b, long i, long by, long v) { U.putInt(b, BASE + by + i, (int) v); }
  static void w8(byte[] b, long i, long by, long v) { U.putLong(b, BASE + by + i, v); }

  // Native memory (ArmMemory.host), where an address is the process's.
  static long read(long at, int size) {
    return switch (size) {
      case 1 -> U.getByte(at) & 255L;
      case 2 -> U.getChar(at);
      case 4 -> U.getInt(at) & 0xffffffffL;
      default -> U.getLong(at);
    };
  }
  static void write(long at, int size, long v) {
    switch (size) {
      case 1 -> U.putByte(at, (byte) v);
      case 2 -> U.putChar(at, (char) v);
      case 4 -> U.putInt(at, (int) v);
      default -> U.putLong(at, v);
    }
  }
  static long acquire(long at, int size) {
    return switch (size) {
      case 1 -> U.getByteVolatile(null, at) & 255;
      case 2 -> U.getCharVolatile(null, at);
      case 4 -> U.getIntVolatile(null, at) & 0xffffffffL;
      default -> U.getLongVolatile(null, at);
    };
  }
  static void release(long at, int size, long v) {
    switch (size) {
      case 1 -> U.putByteVolatile(null, at, (byte) v);
      case 2 -> U.putCharVolatile(null, at, (char) v);
      case 4 -> U.putIntVolatile(null, at, (int) v);
      default -> U.putLongVolatile(null, at, v);
    }
  }
  static long cas(long at, int size, long expected, long next) {
    return switch (size) {
      case 1 -> U.compareAndExchangeByte(null, at, (byte) expected, (byte) next) & 255;
      case 2 -> U.compareAndExchangeShort(null, at, (short) expected, (short) next) & 65535;
      case 4 -> U.compareAndExchangeInt(null, at, (int) expected, (int) next) & 0xffffffffL;
      default -> U.compareAndExchangeLong(null, at, expected, next);
    };
  }
  static void get(long from, byte[] to, int start, int size) { U.copyMemory(null, from, to, BASE + start, size); }
  static void put(long to, byte[] from, int start, int size) { U.copyMemory(from, BASE + start, null, to, size); }

  static void fill(long at, long size, byte value) { U.setMemory(at, size, value); }
  static void copy(long from, long to, long size) { U.copyMemory(from, to, size); }

  static void fence() { U.fullFence(); }

  static long acquire(byte[] b, int i, int size) {
    return switch (size) {
      case 1 -> U.getByteVolatile(b, BASE + i) & 255;
      case 2 -> U.getCharVolatile(b, BASE + i);
      case 4 -> U.getIntVolatile(b, BASE + i) & 0xffffffffL;
      default -> U.getLongVolatile(b, BASE + i);
    };
  }

  static void release(byte[] b, int i, int size, long v) {
    switch (size) {
      case 1 -> U.putByteVolatile(b, BASE + i, (byte) v);
      case 2 -> U.putCharVolatile(b, BASE + i, (char) v);
      case 4 -> U.putIntVolatile(b, BASE + i, (int) v);
      default -> U.putLongVolatile(b, BASE + i, v);
    }
  }

  /** Compare and exchange. Returns the value found, zero extended. */
  static long cas(byte[] b, int i, int size, long expected, long next) {
    return switch (size) {
      case 1 -> U.compareAndExchangeByte(b, BASE + i, (byte) expected, (byte) next) & 255;
      case 2 -> U.compareAndExchangeShort(b, BASE + i, (short) expected, (short) next) & 65535;
      case 4 -> U.compareAndExchangeInt(b, BASE + i, (int) expected, (int) next) & 0xffffffffL;
      default -> U.compareAndExchangeLong(b, BASE + i, expected, next);
    };
  }
}
