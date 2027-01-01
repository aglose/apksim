package dev.apksim;

import android.os.IBinder;
import android.os.ParcelFormatException;
import java.io.ByteArrayInputStream;
import java.io.FileDescriptor;
import java.io.IOException;
import java.io.ObjectInputFilter;
import java.io.ObjectInputStream;
import java.lang.invoke.MethodHandles;
import java.lang.invoke.VarHandle;
import java.nio.ByteOrder;
import java.util.Arrays;
import java.util.Collections;
import java.util.Map;
import java.util.NavigableMap;
import java.util.TreeMap;
import java.util.concurrent.ConcurrentNavigableMap;
import java.util.concurrent.ConcurrentSkipListMap;
import java.util.concurrent.atomic.AtomicInteger;
import java.util.function.UnaryOperator;

/**
 * A Parcel's data as a device keeps it (libbinder's Parcel.cpp): bytes with a position, and beside them the objects
 * (binders and file descriptors), each at the place of the 24 bytes that stand for it. What was written as one type can
 * be read as another, in part or after something was written over it, and answers what its bytes say.
 *
 * <p>The rules are the ones measured on an API 37 device ({@code ParcelBufferTest}):
 * <ul>
 * <li>A read of more than is left answers 0 or null and leaves the position.
 * <li>A read that touches an object's bytes answers 0 or null too, but moves past them. A write there throws.
 * <li>The position can be set past the end. The size then answers the position, until it is set back.
 * <li>A write there works in the room already allocated and throws beyond it.
 * </ul>
 */
final class ParcelBuffer {
  /** A flat_binder_object, and what follows a binder: its stability (a Java binder's; a reader checks it). */
  private static final int OBJECT = 24, STABILITY = 12;
  private static final int BINDER_TYPE = 0x73622a85, FD_TYPE = 0x66642a85;
  private static final int LEAST_CAPACITY = 128;

  private static final VarHandle CHARS = view(char[].class), INTS = view(int[].class), LONGS = view(long[].class);

  /** What Robolectric's Parcel, whose marshalled form was a Java stream, wrote: the boxed values and byte[]. */
  private static final ObjectInputFilter OLD_VALUES = ObjectInputFilter.Config.createFilter("maxdepth=3;java.lang.*;!*");

  /** Null until something allocates it. Bytes past the size keep what was there, as a device's do. */
  private byte[] data;
  private int position;
  private int size;
  /**
   * The IBinders and FileDescriptors (duplicates this buffer owns) by where they start. Null until there is one.
   * This and [files] are concurrent for {@link #closeDescriptors} alone.
   */
  private ConcurrentNavigableMap<Integer, Object> objects;
  /** The ParcelFileDescriptors, by where the int of each is. Null until there is one. */
  private ConcurrentNavigableMap<Integer, Sent> files;

  /**
   * What Robolectric's ParcelFileDescriptor writes, an int: a duplicate waits in transit under it ({@link RemoteFds#send})
   * for a reader to take, or for the last Parcel that holds it to let go.
   */
  static final class Sent {
    final int id;
    /** Where another app finds the file. Null when there are no other apps. */
    volatile RemoteFds.Ref file;
    private final AtomicInteger parcels = new AtomicInteger(1);

    private Sent(int id) {
      this.id = id;
    }
  }

  private static VarHandle view(Class<?> array) {
    return MethodHandles.byteArrayViewVarHandle(array, ByteOrder.LITTLE_ENDIAN);
  }

  // ---------------------------------------------------------------- size and position

  int size() {
    return Math.max(size, position);
  }

  int position() {
    return position;
  }

  int capacity() {
    return data == null ? 0 : data.length;
  }

  void setPosition(int to) {
    if (to < 0) throw new IllegalArgumentException("pos too big: " + to);  // aborts the process on a device
    position = to;
  }

  void setSize(int to) {
    if (to < 0) throw new IllegalArgumentException();
    if (to < size) cut(to);
    allocate(to);
    size = to;
    if (position > to) position = to;
  }

  void setCapacity(int least) {
    if (least < 0) throw new IllegalArgumentException();
    if (least > capacity()) allocate(least);
  }

  /** Nothing in it, nor any room allocated. */
  void clear() {
    cut(0);
    objects = null;
    files = null;
    data = null;
    position = size = 0;
  }

  /** At least [capacity] of room. The first allocation starts at 0, wherever the position was. */
  private void allocate(int capacity) {
    if (data == null) {
      data = new byte[capacity];
      position = size = 0;
    } else if (capacity > data.length) {
      data = Arrays.copyOf(data, capacity);
    }
  }

  /** Lets go of the objects that are not whole before [end]. Their bytes stay. */
  private void cut(int end) {
    if (files != null) release(files.tailMap(end - 3, true));
    if (objects != null) release(objects.tailMap(end - OBJECT, false));
  }

  /** Closes the descriptors and keeps the rest: between tests, for a Parcel that was never recycled. Any thread may. */
  void closeDescriptors() {
    ConcurrentNavigableMap<Integer, Sent> sent = files;
    if (sent != null) release(sent);
    ConcurrentNavigableMap<Integer, Object> all = objects;
    if (all == null) return;
    all.forEach((at, o) -> {
      if (o instanceof FileDescriptor && all.remove(at, o)) release(o);
    });
  }

  /** Empties [gone], a part of a table. What another thread took out meanwhile is that one's to release. */
  private static <T> void release(ConcurrentNavigableMap<Integer, T> gone) {
    gone.forEach((at, o) -> {
      if (gone.remove(at, o)) release(o);
    });
  }

  private static void release(Object object) {
    if (object instanceof Sent sent) {
      if (sent.parcels.decrementAndGet() == 0) RemoteFds.sent(sent.id);
      return;
    }
    if (!(object instanceof FileDescriptor fd)) return;
    try {
      Descriptors.close(fd);
    } catch (IOException ignored) {
      // Closed all the same.
    }
  }

  // ---------------------------------------------------------------- room to write and bytes to read

  private static int padded(int length) {
    return (length + 3) & ~3;
  }

  /** Whether an object's bytes are among those from [from] to [to]. */
  private boolean guarded(int from, int to) {
    if (objects == null) return false;
    Integer last = objects.lowerKey(to);
    return last != null && last + OBJECT > from;
  }

  /** Moves past [count] bytes to write and answers where they start. */
  private int claim(int count) {
    long end = (long) position + count;
    if (end > capacity()) {
      if (position > size) throw new IllegalArgumentException();
      long grown = ((long) size + count) * 3 / 2;
      if (grown > Integer.MAX_VALUE) throw new OutOfMemoryError();
      allocate(Math.max((int) grown, LEAST_CAPACITY));
    }
    if (guarded(position, (int) end)) throw new SecurityException();
    int at = position;
    position = (int) end;
    size = Math.max(size, position);
    if (files != null) release(files.subMap(at - 3, true, position, false));
    return at;
  }

  /** Room for [length] bytes and their padding, which it clears. */
  private int claimPadded(int length) {
    int at = claim(padded(length));
    Arrays.fill(data, at + length, position, (byte) 0);
    return at;
  }

  /** Moves past [count] bytes to read and answers where they start, or -1 if they are not to be had. */
  private int take(int count) {
    if (data == null || count < 0 || (long) position + count > size) return -1;
    int at = position;
    position += count;
    return guarded(at, position) ? -1 : at;
  }

  // ---------------------------------------------------------------- values

  void writeInt(int value) {
    int at = claim(4);
    INTS.set(data, at, value);
  }

  int readInt() {
    int at = take(4);
    return at < 0 ? 0 : (int) INTS.get(data, at);
  }

  void writeLong(long value) {
    int at = claim(8);
    LONGS.set(data, at, value);
  }

  long readLong() {
    int at = take(8);
    return at < 0 ? 0 : (long) LONGS.get(data, at);
  }

  /** Its length, its UTF-16 and a zero. */
  void writeString(String s) {
    if (s == null) {
      writeInt(-1);
      return;
    }
    int length = s.length(), at;
    if (length > (Integer.MAX_VALUE - 8) / 2) throw noRoom();
    try {
      writeInt(length);
      at = claimPadded(2 * length + 2);
    } catch (IllegalArgumentException | SecurityException e) {
      throw noRoom();
    }
    for (int i = 0; i < length; i++) CHARS.set(data, at + 2 * i, s.charAt(i));
    CHARS.set(data, at + 2 * length, '\0');
  }

  String readString() {
    int length = readInt();
    if (length < 0 || length > (Integer.MAX_VALUE - 8) / 2) return null;
    int at = take(padded(2 * length + 2));
    if (at < 0 || (char) CHARS.get(data, at + 2 * length) != '\0') return null;
    char[] chars = new char[length];
    for (int i = 0; i < length; i++) chars[i] = (char) CHARS.get(data, at + 2 * i);
    return new String(chars);
  }

  void writeBytes(byte[] bytes, int offset, int length) {
    if ((offset | length) < 0 || offset > bytes.length - length) {
      throw new ArrayIndexOutOfBoundsException(
          "length=" + bytes.length + "; regionStart=" + offset + "; regionLength=" + length);
    }
    writeInt(length);
    int at;
    try {
      at = claimPadded(length);
    } catch (IllegalArgumentException | SecurityException e) {
      throw noRoom();
    }
    System.arraycopy(bytes, offset, data, at, length);
  }

  byte[] readBytes() {
    int length = readInt();
    return length < 0 || length > size() - position ? null : bytes(length);
  }

  /** Into [into], if it is as long as they are. */
  boolean readBytes(byte[] into, int length) {
    int written = readInt();
    if (written < 0 || written > size() - position || written != length) return false;
    int at = take(padded(length));
    if (at < 0) return false;
    System.arraycopy(data, at, into, 0, length);
    return true;
  }

  /** As the bytes of an array, which is where Robolectric put them too; a device says first how it sent them. */
  byte[] readBlob() {
    if (size - position < 4) throw new ParcelFormatException("Not enough data");
    int length = readInt();
    if (length < 0) return null;
    byte[] bytes = length > size - position ? null : bytes(length);
    if (bytes == null) throw new IllegalArgumentException();
    return bytes;
  }

  /** Null where there are not that many: even for none in a Parcel without room or past its end, as on a device. */
  private byte[] bytes(int length) {
    int at = take(padded(length));
    return at < 0 ? null : Arrays.copyOfRange(data, at, at + length);
  }

  private static OutOfMemoryError noRoom() {
    return new OutOfMemoryError("During transaction with Parcel size 0.");
  }

  // ---------------------------------------------------------------- objects

  void writeBinder(IBinder binder) {
    int at = claim(OBJECT);
    putBinder(at, binder);
    writeInt(binder == null ? 0 : STABILITY);
  }

  /** The bytes for [binder] at [at], where there is room for them. A null one is only bytes. */
  private void putBinder(int at, IBinder binder) {
    putObject(at, BINDER_TYPE, binder == null ? 0 : System.identityHashCode(binder) | 1L << 32, binder);
  }

  private void putObject(int at, int type, long pointer, Object object) {
    INTS.set(data, at, type);
    INTS.set(data, at + 4, 0x13);  // the flags
    LONGS.set(data, at + 8, pointer);
    LONGS.set(data, at + 16, 0L);
    if (object != null) keep(at, object);
  }

  private void keep(int at, Object object) {
    if (objects == null) objects = new ConcurrentSkipListMap<>();
    objects.put(at, object);
  }

  IBinder readBinder() {
    int at = position;
    Object object = takeObject();
    if (object instanceof IBinder binder) return readInt() == STABILITY ? binder : null;
    boolean isNull = object == null && position != at && (int) INTS.get(data, at) == BINDER_TYPE
        && (long) LONGS.get(data, at + 8) == 0 && (long) LONGS.get(data, at + 16) == 0;
    if (isNull) readInt();
    return null;
  }

  /** The object that starts here, moving past where one would be. */
  private Object takeObject() {
    int at = position;
    if ((long) at + OBJECT > size) return null;
    position += OBJECT;
    return objects == null ? null : objects.get(at);
  }

  /** Writes [own], which is this buffer's to close from then on. */
  void writeDescriptor(FileDescriptor own) {
    int at = claim(OBJECT);
    putObject(at, FD_TYPE, Descriptors.number(own), own);
  }

  /** The buffer's own, not the reader's to close, or null. */
  FileDescriptor readDescriptor() {
    return takeObject() instanceof FileDescriptor fd ? fd : null;
  }

  /** The objects by where they start. */
  NavigableMap<Integer, Object> objects() {
    return objects == null ? Collections.emptyNavigableMap() : objects;
  }

  /** The ParcelFileDescriptors, by where their ints are. */
  NavigableMap<Integer, Sent> files() {
    return files == null ? Collections.emptyNavigableMap() : files;
  }

  /** The int at [at] is [id], and the duplicate in transit under it this buffer's. */
  void hold(int at, int id) {
    hold(at, new Sent(id));
  }

  private void hold(int at, Sent sent) {
    if (files == null) files = new ConcurrentSkipListMap<>();
    Sent before = files.put(at, sent);
    if (before != null) release(before);
  }

  /** The ParcelFileDescriptor whose int is at [at] is of [file]. */
  void mark(int at, RemoteFds.Ref file) {
    Sent sent = files == null ? null : files.get(at);
    if (sent != null) sent.file = file;
  }

  // ---------------------------------------------------------------- whole buffers

  /** Copies [length] bytes of [from] over what is here, or onto the end, with the objects that are whole in them. */
  void appendFrom(ParcelBuffer from, int offset, int length) throws IOException {
    if (length == 0) return;
    if ((offset | length) < 0 || (long) offset + length > from.size) throw new IllegalArgumentException();
    Map<Integer, Sent> sent = from.share(offset, length);  // before claim lets go of what is written over: it may be the same
    final int at;
    try {
      at = claim(length);
    } catch (RuntimeException | Error e) {
      sent.values().forEach(ParcelBuffer::release);
      throw e;
    }
    System.arraycopy(from.data, offset, data, at, length);
    sent.forEach((start, s) -> hold(at + start - offset, s));
    copyObjects(from, offset, length, at, UnaryOperator.identity());
  }

  /** The ParcelFileDescriptors whose ints are whole in [length] bytes from [offset], each held once more. */
  private Map<Integer, Sent> share(int offset, int length) {
    if (files == null || length < 4) return Map.of();
    Map<Integer, Sent> shared = new TreeMap<>(files.subMap(offset, true, offset + length - 4, true));
    shared.values().forEach(s -> s.parcels.incrementAndGet());
    return shared;
  }

  private void copyObjects(ParcelBuffer from, int offset, int length, int at, UnaryOperator<IBinder> binders)
      throws IOException {
    int end = offset + length;
    if (from.objects != null) {
      for (Map.Entry<Integer, Object> e : new TreeMap<>(from.objects).entrySet()) {
        int start = e.getKey();
        if (start < offset || start + OBJECT > end) continue;
        if (e.getValue() instanceof FileDescriptor fd) keep(at + start - offset, Descriptors.owning(Descriptors.dup(fd)));
        else putBinder(at + start - offset, binders.apply((IBinder) e.getValue()));
      }
    }
  }

  /** All of [from], each binder as [binders] answers for it, and the position at the start. */
  void copyOf(ParcelBuffer from, UnaryOperator<IBinder> binders) throws IOException {
    Map<Integer, Sent> sent = from.share(0, from.size);
    fill(from.bytes());
    sent.forEach(this::hold);
    copyObjects(from, 0, size, 0, binders);
  }

  /** [bytes] and nothing else, the position at the start. */
  void fill(byte[] bytes) {
    clear();
    data = bytes;
    size = bytes.length;
  }

  /** Puts [binder] over the bytes at [at], as {@link #writeBinder} would have; for {@link #fill}. */
  void placeBinder(int at, IBinder binder) throws IOException {
    if (at < 0 || at > size - OBJECT || guarded(at, at + OBJECT)) throw new IOException("no binder can be at " + at);
    putBinder(at, binder);
  }

  /** Puts [id] over the int at [at], for the file in transit under it, which is let go of if it cannot; for {@link #fill}. */
  void placeFile(int at, int id) throws IOException {
    if (at < 0 || at > size - 4 || guarded(at, at + 4)) {
      RemoteFds.sent(id);
      throw new IOException("no descriptor can be at " + at);
    }
    INTS.set(data, at, id);
    hold(at, id);
  }

  /** A copy of the bytes. */
  byte[] bytes() {
    return data == null ? new byte[size()] : Arrays.copyOf(data, size());
  }

  byte[] marshall() {
    if (objects != null && !objects.isEmpty()) {
      throw new RuntimeException("Tried to marshall a Parcel that contains objects (binders or FDs).");
    }
    return bytes();
  }

  /** The position is after them. What the array is short of is zeros (a device reads on past its end). */
  void unmarshall(byte[] bytes, int offset, int length) {
    if (length < 0) return;
    cut(0);
    if (unmarshallOld(bytes, offset, length)) return;
    setSize(length);
    position = 0;
    int at = claimPadded(length);
    int there = Math.min(length, Math.max(bytes.length - offset, 0));
    if (there > 0) System.arraycopy(bytes, offset, data, at, there);
    Arrays.fill(data, at + there, at + length, (byte) 0);
  }

  /**
   * Reads what {@code marshall} made before the data was bytes: a Java stream of items, each its size and value.
   * Checkpoints and Health Connect stores on disk hold them. False if it is not one.
   */
  private boolean unmarshallOld(byte[] bytes, int offset, int length) {
    if (length < 10 || offset < 0 || offset > bytes.length - length
        || (int) INTS.get(bytes, offset) != 0x0500edac || bytes[offset + 4] != 0x77) return false;
    setSize(0);
    try (ObjectInputStream in = new ObjectInputStream(new ByteArrayInputStream(bytes, offset, length))) {
      in.setObjectInputFilter(OLD_VALUES);
      for (int left = in.readInt(); left > 0; left--) {
        int room = in.readInt();
        Object value = in.readObject();
        if (value instanceof Integer i) writeInt(i);
        else if (value instanceof Long l) writeLong(l);
        else if (value instanceof Float f) writeInt(Float.floatToRawIntBits(f));
        else if (value instanceof Double d) writeLong(Double.doubleToRawLongBits(d));
        else if (value instanceof String s) writeString(s);
        else if (value instanceof byte[] b) {
          int at = claimPadded(room);
          System.arraycopy(b, 0, data, at, b.length);
        } else if (value == null && room == 4) writeString(null);
        else if (value == null) writeBinder(null);
        else return notOld();
      }
      return true;
    } catch (IOException | ClassNotFoundException | RuntimeException e) {
      return notOld();
    }
  }

  private boolean notOld() {
    setSize(0);
    return false;
  }
}
