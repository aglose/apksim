package libcore.io;

/** Native memory by address, which protobuf finds by name: reads and writes in the memory that the app's native code uses. */
public final class Memory {
  private Memory() {}

  private static native long read(long address, int size);
  private static native void write(long address, int size, long value);
  private static native void read(long address, byte[] to, int start, int count);
  private static native void write(long address, byte[] from, int start, int count);

  public static byte peekByte(long address) { return (byte) read(address, 1); }
  public static void pokeByte(long address, byte value) { write(address, 1, value); }
  public static short peekShort(long address, boolean swap) {
    short v = (short) read(address, 2);
    return swap ? Short.reverseBytes(v) : v;
  }
  public static void pokeShort(long address, short value, boolean swap) { write(address, 2, swap ? Short.reverseBytes(value) : value); }
  public static int peekInt(long address, boolean swap) {
    int v = (int) read(address, 4);
    return swap ? Integer.reverseBytes(v) : v;
  }
  public static void pokeInt(long address, int value, boolean swap) { write(address, 4, swap ? Integer.reverseBytes(value) : value); }
  public static long peekLong(long address, boolean swap) {
    long v = read(address, 8);
    return swap ? Long.reverseBytes(v) : v;
  }
  public static void pokeLong(long address, long value, boolean swap) { write(address, 8, swap ? Long.reverseBytes(value) : value); }

  public static void peekByteArray(long address, byte[] to, int start, int count) {
    if (start < 0 || count < 0 || start > to.length - count) throw new ArrayIndexOutOfBoundsException(start + ", " + count + " of " + to.length);
    read(address, to, start, count);
  }
  public static void pokeByteArray(long address, byte[] from, int start, int count) {
    if (start < 0 || count < 0 || start > from.length - count) throw new ArrayIndexOutOfBoundsException(start + ", " + count + " of " + from.length);
    write(address, from, start, count);
  }
}
