package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.List;
import java.util.Map;
import java.util.Objects;
import java.util.TreeMap;

/**
 * android.os.Parcel in Android's own layout: little endian, everything padded to four bytes, UTF-16 strings with their
 * length and a terminator. A side table holds the live references behind binder and file descriptor slots, and
 * platform objects this engine keeps in its own form. marshall() turns what it can into bytes and refuses the rest.
 */
final class Parcels implements AutoCloseable {
  static final String TYPE = "Landroid/os/Parcel;", CREATOR = "Landroid/os/Parcelable$Creator;", PARCELABLE = "Landroid/os/Parcelable;";
  private static final String LOADED = "Landroid/os/Parcelable$ClassLoaderCreator;";
  private static final String BAD = "Landroid/os/BadParcelableException;";
  private static final String LOADER = "Ljava/lang/ClassLoader;", CLASS = "Ljava/lang/Class;", LIST = "Ljava/util/List;", OBJ = "Ljava/lang/Object;";
  private static final int LIMIT = 64 << 20, OBJECT = 0x73622a85, BUNDLE = 0x4c444e42;
  private static final String[] ERRORS = {null, "Ljava/lang/SecurityException;", BAD, "Ljava/lang/IllegalArgumentException;",
      "Ljava/lang/NullPointerException;", "Ljava/lang/IllegalStateException;", "Landroid/os/NetworkOnMainThreadException;",
      "Ljava/lang/UnsupportedOperationException;"};

  // The existing platform marker OBJECT is also Android's null binder type. Live references use
  // flat_binder_object handles, so their width survives ArtBinders' byte and side-table transfer.
  private static final int HANDLE = 0x73682a85, FD = 0x66642a85, FLAT = 24, STABILITY = 12;
  // A zero-length array can be read at the end of even a zero-size buffer, but not before allocation.
  private static final ByteBuffer UNALLOCATED = ByteBuffer.allocate(0);
  private ByteBuffer data = UNALLOCATED;
  private int position, size;
  private final TreeMap<Integer, Object> objects = new TreeMap<>();

  // Only a private, synchronous reply has a single delivery boundary. Ordinary guest Parcel reads
  // hand each descriptor straight to the caller, even if another read later fails.
  private List<Held> pendingReaders;

  interface Decoder<T, E extends Exception> { T read() throws E; }

  <T, E extends Exception> T readReply(Decoder<T, E> decode) throws E {
    if (pendingReaders != null) throw new IllegalStateException("nested reply delivery");
    pendingReaders = new ArrayList<>();
    try {
      return decode.read();
    } catch (Throwable failure) {
      for (Held copy : pendingReaders) copy.release();
      throw failure;
    } finally {
      pendingReaders = null;
    }
  }

  /** The Parcel and every reader each own a duplicate, including calls within one process. */
  record Held(Vm vm, Obj descriptor) {
    void release() { Descriptors.release(vm, descriptor); }
  }

  static void discard(Map<Integer, Object> entries) {
    for (Object o : entries.values()) if (o instanceof Held h) h.release();
    entries.clear();
  }

  @Override public void close() { discard(objects); }

  int rawSize() { return Math.max(size, position); }
  byte[] rawBytes() {
    if (rawSize() > LIMIT) throw new Vm.Thrown(new IllegalArgumentException(TOO_LARGE));
    return Arrays.copyOf(data.array(), rawSize());
  }
  TreeMap<Integer, Object> sideObjects() { return objects; }
  int position() { return position; }
  void setPosition(int pos) { position = pos; }

  void restoreRaw(byte[] raw, Map<Integer, Object> restored) {
    data = ByteBuffer.wrap(raw.clone()).order(ByteOrder.LITTLE_ENDIAN);
    size = raw.length;
    position = 0;
    discard(objects);
    objects.putAll(restored);
  }

  void writeRawBytes(byte[] bytes) { writeBytes(bytes, 0, bytes == null ? 0 : bytes.length); }
  byte[] readRawBytes() { return readBytes(); }
  void writeStrings(String[] values) { writeArray(values, 4); }
  String[] readStrings(Vm vm) { return (String[]) create(vm, "[Ljava/lang/String;"); }
  void writeInts(int[] values) { writeArray(values, 4); }
  int[] readInts(Vm vm) { return (int[]) create(vm, "[I"); }
  Object readPlatform(Vm vm, String type) { return read(vm, type); }
  void writeBundleObj(Vm vm, Obj bundle) { writeBundle(vm, bundle); }
  Obj readBundleObj(Vm vm, String type) { return readBundle(vm, type, null); }
  void writeExceptionObj(Vm vm, Object thrown) { writeException(vm, thrown); }
  void readExceptionCheck(Vm vm) {
    int code = readInt();
    if (code == 0) return;
    String message = readString();
    readInt();
    readException(vm, code, message);
  }

  /** What stands behind the CREATOR of a platform type. */
  private record Maker(String type) {}
  private static final class Makers {
    final Map<String, Obj> known = new java.util.concurrent.ConcurrentHashMap<>();
    Makers(Vm vm) {}
  }

  // Raw values

  private static final String TOO_LARGE = "Parcel exceeds 64 MiB";

  static boolean exceedsLimit(Throwable error) {
    return error instanceof Vm.Thrown t && t.value instanceof IllegalArgumentException e && TOO_LARGE.equals(e.getMessage());
  }

  /** Platform values have a four-byte placeholder. Only flat objects protect their bytes. */
  private int width(int at) {
    int type = data.getInt(at);
    return type == HANDLE || type == FD ? FLAT : 4;
  }

  private boolean guarded(int start, int end) {
    if (objects.isEmpty()) return false;
    for (Integer at = objects.lowerKey(end); at != null && at + FLAT > start; at = objects.lowerKey(at))
      if (width(at) == FLAT) return true;
    return false;
  }

  private void reserve(int count) {
    if (count < 0 || position > LIMIT - count) throw new Vm.Thrown(new IllegalArgumentException(TOO_LARGE));
    int end = position + count;
    if (end > data.capacity()) {
      if (position > size) throw new Vm.Thrown(new IllegalArgumentException("write past Parcel capacity"));
      allocate(Math.min(LIMIT, Math.max(128, (size + count) * 3 / 2)));
    }
    if (position < size && count > 0 && !objects.isEmpty()) {
      if (guarded(position, end)) throw new Vm.Thrown(new SecurityException("write over Parcel object"));
      discard(objects.subMap(position - 3, end));
    }
    size = Math.max(size, end);
  }

  private void allocate(int capacity) {
    if (capacity < 0 || capacity > LIMIT) throw new Vm.Thrown(new IllegalArgumentException(TOO_LARGE));
    if (data != UNALLOCATED && capacity <= data.capacity()) return;
    if (data == UNALLOCATED) position = 0;
    data = ByteBuffer.wrap(Arrays.copyOf(data.array(), capacity)).order(ByteOrder.LITTLE_ENDIAN);
  }

  private void resize(int end) {
    allocate(end);
    if (end < size && !objects.isEmpty()) {
      Integer last = objects.lowerKey(end);
      discard(objects.tailMap(last != null && last + width(last) > end ? last : end));
    }
    size = end;
    position = Math.min(position, end);
  }

  private static int pad(int count) { return count + 3 & ~3; }
  private int available() { return Math.max(0, size - position); }

  // Short reads stay put. A read across a descriptor or binder advances but returns no data.
  private int take(int count) {
    if (data == UNALLOCATED || count < 0 || position > size - count) return -1;
    int start = position;
    position += count;
    return guarded(start, position) ? -1 : start;
  }

  void writeInt(int value) { reserve(4); data.putInt(position, value); position += 4; }
  void writeLong(long value) { reserve(8); data.putLong(position, value); position += 8; }

  int readInt() {
    int at = take(4);
    return at < 0 ? 0 : data.getInt(at);
  }

  long readLong() {
    int at = take(8);
    return at < 0 ? 0 : data.getLong(at);
  }

  // Android reports a failed string write or byte array payload allocation as a guest OOME.
  // Keep the engine's size limit distinguishable for callers that fall back to local delivery.
  private static Vm.Thrown noRoom(Vm.Thrown failure) {
    return exceedsLimit(failure) ? failure : new Vm.Thrown(new OutOfMemoryError("Parcel write failed"));
  }

  void writeString(String text) {
    if (text == null) { writeInt(-1); return; }
    int bytes = pad((text.length() + 1) * 2);
    try {
      writeInt(text.length());
      reserve(bytes);
    } catch (Vm.Thrown t) { throw noRoom(t); }
    data.putInt(position + bytes - 4, 0);
    for (int i = 0; i < text.length(); i++) data.putChar(position + i * 2, text.charAt(i));
    position += bytes;
  }

  String readString() {
    int length = readInt();
    if (length < 0 || length > (available() >> 1) - 1) return null;
    int at = take(pad((length + 1) * 2));
    if (at < 0 || data.getChar(at + length * 2) != 0) return null;
    char[] text = new char[length];
    for (int i = 0; i < length; i++) text[i] = data.getChar(at + i * 2);
    return new String(text);
  }

  private void writeBytes(byte[] b, int offset, int count) {
    if (b == null) { writeInt(-1); return; }
    if ((offset | count) < 0 || offset > b.length - count)
      throw new Vm.Thrown(new ArrayIndexOutOfBoundsException("invalid byte array range"));
    writeInt(count);
    try { reserve(pad(count)); }
    catch (Vm.Thrown t) { throw noRoom(t); }
    Arrays.fill(data.array(), position + count, position + pad(count), (byte) 0);
    System.arraycopy(b, offset, data.array(), position, count);
    position += pad(count);
  }

  private byte[] readBytes() {
    int count = readInt();
    if (count < 0 || count > available()) return null;
    int at = take(pad(count));
    return at < 0 ? null : Arrays.copyOfRange(data.array(), at, at + count);
  }

  /** A synthetic Parcelable written by a plugin into a Bundle by class name and raw body writer. */
  record Named(String className, java.util.function.Consumer<Obj> writer) {}

  /** An object by reference: the bytes hold a marker, the side table holds it. */
  void writeObject(Object value) {
    writeInt(value == null ? 0 : OBJECT);
    if (value != null) objects.put(position - 4, value);
  }

  Object readObject(Vm vm) {
    int at = position;
    if (readInt() != OBJECT) return null;
    Object value = objects.get(at);
    if (value instanceof Held h) return readerCopy(vm, h);
    if (value instanceof Frozen f) objects.put(at, value = thaw(vm, f));
    return value;
  }

  private Obj readerCopy(Vm vm, Held held) {
    Obj copy = Descriptors.duplicate(vm, held.descriptor);
    if (pendingReaders != null) pendingReaders.add(new Held(vm, copy));
    return copy;
  }

  // Only the side table confers a live reference. The bytes themselves can be copied in part,
  // or survive a truncation, but cannot turn back into an object.
  private void writeFlat(int type, Object value) {
    reserve(FLAT);
    data.putInt(position, type);
    data.putInt(position + 4, 0x13);
    data.putLong(position + 8, value == null ? 0 : 1); // opaque handle, never a host address or fd
    data.putLong(position + 16, 0);
    if (value != null) objects.put(position, value);
    position += FLAT;
  }

  void writeBinder(Object binder) {
    writeFlat(binder == null ? OBJECT : HANDLE, binder);
    writeInt(binder == null ? 0 : STABILITY);
  }

  boolean consumeMissingPendingIntent() {
    // A peer that copies only the first int of a live token gets zero, not a binder.
    // Inspect the tag directly: readInt() would also return zero for a protected live slot.
    if (available() < 4 || data.getInt(position) != 0 || guarded(position, position + 4)) return false;
    position += 4;
    return true;
  }

  Obj readBinder(Vm vm) {
    if (available() < FLAT) return null;
    int at = position;
    position += FLAT;
    Object value = objects.get(at);
    if (data.getInt(at) == HANDLE && value instanceof Obj binder)
      return readInt() == STABILITY ? binder : null;
    // A null binder has no side entry, but still carries the stability word.
    if (value == null && data.getInt(at) == OBJECT && data.getLong(at + 8) == 0 && data.getLong(at + 16) == 0)
      readInt();
    return null;
  }

  private void writeDescriptor(Vm vm, Object fd) {
    Held copy = fd == null ? null : new Held(vm, (Obj) Descriptors.call(vm, Descriptors.PFD,
        "dup(Ljava/io/FileDescriptor;)" + Descriptors.PFD, null, new Object[]{fd}));
    try { writeFlat(FD, copy); }
    catch (Throwable t) {
      if (copy != null) copy.release();
      throw t;
    }
  }

  private Obj readDescriptor(Vm vm) {
    if (available() < FLAT) return null;
    int at = position;
    position += FLAT;
    return data.getInt(at) == FD && objects.get(at) instanceof Held h ? readerCopy(vm, h) : null;
  }

  private void append(Vm vm, Parcels from, int offset, int count) {
    if (offset < 0 || count < 0 || offset > from.size - count) throw new Vm.Thrown(new IllegalArgumentException("invalid Parcel range"));
    if (count == 0) return;
    // Duplicate before reserve: a parcel can append from an overlapping range of itself.
    Map<Integer, Object> moved = new TreeMap<>();
    try {
      from.objects.subMap(offset, offset + count).forEach((at, value) -> {
        if (at + from.width(at) <= offset + count)
          moved.put(at - offset + position, value instanceof Held h ? new Held(vm, Descriptors.duplicate(vm, h.descriptor)) : value);
      });
      reserve(count);
    } catch (Throwable t) {
      discard(moved);
      throw t;
    }
    System.arraycopy(from.data.array(), offset, data.array(), position, count);
    objects.putAll(moved);
    position += count;
  }

  // Bytes that end with what the objects among them are made of: a phone writes those in place, and callers may not look into either.
  private static final int TRAILER = 0x4a424f41, SERIAL = 1, SPANS = 2, SIZE = 3, FLAGS = 4, SPAN = 5;
  private static final String OUT = "Ljava/io/ByteArrayOutputStream;", TEXT = "Ljava/lang/CharSequence;", SPANNABLE = "Landroid/text/SpannableString;";
  /** What each of the platform's plain spans is made with: the type of an argument, and the getter that tells it. */
  private static final Map<String, String[]> MADE = Map.ofEntries(
      Map.entry("StyleSpan", new String[] {"I", "getStyle"}), Map.entry("ForegroundColorSpan", new String[] {"I", "getForegroundColor"}),
      Map.entry("BackgroundColorSpan", new String[] {"I", "getBackgroundColor"}), Map.entry("RelativeSizeSpan", new String[] {"F", "getSizeChange"}),
      Map.entry("ScaleXSpan", new String[] {"F", "getScaleX"}), Map.entry("AbsoluteSizeSpan", new String[] {"I", "getSize", "Z", "getDip"}),
      Map.entry("URLSpan", new String[] {"Ljava/lang/String;", "getURL"}), Map.entry("TypefaceSpan", new String[] {"Ljava/lang/String;", "getFamily"}),
      Map.entry("UnderlineSpan", new String[0]), Map.entry("StrikethroughSpan", new String[0]),
      Map.entry("SuperscriptSpan", new String[0]), Map.entry("SubscriptSpan", new String[0]));
  private static final String STYLE = "Landroid/text/style/";
  private static String[] span(String type) { return type.startsWith(STYLE) ? MADE.get(type.substring(STYLE.length(), type.length() - 1)) : null; }

  record Frozen(int kind, byte[] bytes) {}

  static Frozen freezeObject(Vm vm, Object value) { return freeze(vm, value); }
  static Object thawObject(Vm vm, Frozen f) { return thaw(vm, f); }

  private static final String MARSHALL_BINDER = "Tried to marshall a Parcel that contained Binder objects.";
  private static final String MARSHALL_FD = "Tried to marshall a Parcel that contained file descriptors.";

  private byte[] marshall(Vm vm) {
    byte[] own = rawBytes();
    if (objects.isEmpty()) return own;
    Parcels tail = new Parcels();
    for (var e : objects.entrySet()) {
      // A binder slot can carry a token whose guest class does not implement IBinder.
      int tag = data.getInt(e.getKey());
      if (tag == HANDLE) throw bad(MARSHALL_BINDER);
      if (tag == FD) throw bad(MARSHALL_FD);
      Frozen f = freeze(vm, e.getValue());
      tail.writeInt(e.getKey());
      tail.writeInt(f.kind);
      tail.writeBytes(f.bytes, 0, f.bytes.length);
    }
    tail.writeInt(objects.size());
    tail.writeInt(own.length);
    tail.writeInt(TRAILER);
    byte[] all = Arrays.copyOf(own, own.length + tail.size);
    System.arraycopy(tail.data.array(), 0, all, own.length, tail.size);
    return all;
  }
  private static Frozen freeze(Vm vm, Object value) {
    if (value instanceof Frozen f) return f;
    if (value instanceof Held h) value = h.descriptor;
    String type = vm.type(value);
    if (vm.assignable(type, Binders.IBINDER)) throw bad(MARSHALL_BINDER);
    if (type.equals(Descriptors.PFD)) throw bad(MARSHALL_FD);
    Parcels p = new Parcels();
    if (type.equals("Landroid/util/Size;")) { p.writeInt(0); p.writeInt((int) vm.call(value, "getWidth", "()I")); p.writeInt((int) vm.call(value, "getHeight", "()I")); return p.frozen(vm, SIZE); }
    if (type.equals("Landroid/util/SizeF;")) { p.writeInt(1); p.writeInt((int) vm.call(value, "getWidth", "()F")); p.writeInt((int) vm.call(value, "getHeight", "()F")); return p.frozen(vm, SIZE); }
    if (type.equals("Landroid/util/SparseBooleanArray;")) {
      int n = (int) vm.call(value, "size", "()I");
      p.writeInt(n);
      for (int i = 0; i < n; i++) { p.writeInt((int) vm.call(value, "keyAt", "(I)I", i)); p.writeInt((int) vm.call(value, "valueAt", "(I)Z", i)); }
      return p.frozen(vm, FLAGS);
    }
    String[] made = span(type);
    if (made != null) {
      p.writeString(type);
      for (int i = 0; i < made.length; i += 2) {
        Object part = vm.call(value, made[i + 1], "()" + made[i]);
        if (made[i].length() == 1) p.writeInt((int) part); else p.writeString((String) part);
      }
      return p.frozen(vm, SPAN);
    }
    if (vm.isInstance(value, "Ljava/io/Serializable;")) {
      Object out = vm.construct(OUT), to = vm.construct("Ljava/io/ObjectOutputStream;", "(Ljava/io/OutputStream;)V", out);
      vm.call(to, "writeObject", "(" + OBJ + ")V", value);
      vm.call(to, "close", "()V");
      return new Frozen(SERIAL, (byte[]) vm.call(out, "toByteArray", "()[B"));
    }
    if (vm.isInstance(value, TEXT)) { // its letters and those of its spans that can be told in bytes
      p.writeString(vm.call(value, "toString", "()Ljava/lang/String;").toString());
      Object[] spans = vm.isInstance(value, "Landroid/text/Spanned;") ? (Object[]) vm.call(value, "getSpans", "(II" + CLASS + ")[" + OBJ, 0, (int) vm.call(value, "length", "()I"), vm.classObject(PARCELABLE)) : new Object[0];
      p.writeInt(spans.length);
      for (Object span : spans) {
        p.writeValue(vm, span, 0);
        for (String at : new String[] {"getSpanStart", "getSpanEnd", "getSpanFlags"}) p.writeInt((int) vm.call(value, at, "(" + OBJ + ")I", span));
      }
      return p.frozen(vm, SPANS);
    }
    throw new UnsupportedOperationException("Parcel.marshall of " + type);
  }
  private Frozen frozen(Vm vm, int kind) { return new Frozen(kind, marshall(vm)); }

  static byte[] marshallIntent(Vm vm, Obj intent) {
    try (Parcels p = new Parcels()) {
      write(vm, Intents.TYPE, intent, p, 0);
      return p.marshall(vm);
    }
  }

  static Obj unmarshallIntent(Vm vm, byte[] bytes) {
    try (Parcels p = new Parcels()) {
      p.unmarshall(bytes, 0, bytes.length);
      p.position = 0;
      Obj intent = p.readIntent(vm);
      if (p.available() > 0) throw bad("trailing bytes in checkpoint intent");
      return intent;
    }
  }

  static byte[] marshallBundle(Vm vm, Obj bundle) {
    try (Parcels p = new Parcels()) {
      p.writeBundle(vm, bundle);
      return p.marshall(vm);
    }
  }

  static Obj unmarshallBundle(Vm vm, byte[] bytes, Object loader) {
    try (Parcels p = new Parcels()) {
      p.unmarshall(bytes, 0, bytes.length);
      p.position = 0;
      Obj bundle = p.readBundle(vm, Extras.BUNDLE, loader);
      if (p.available() > 0) throw bad("trailing bytes in checkpoint saved state");
      return bundle;
    }
  }

  private void unmarshall(byte[] from, int offset, int count) {
    resize(pad(count));
    discard(objects);
    System.arraycopy(from, offset, data.array(), 0, count);
    Arrays.fill(data.array(), count, size, (byte) 0);
    if (count >= 12 && data.getInt(count - 4) == TRAILER) {
      int own = data.getInt(count - 8), n = data.getInt(count - 12);
      if (own < 0 || own > count - 12 || (own & 3) != 0 || n < 0 || n > (count - 12 - own) / 12)
        throw new Vm.Thrown(new IllegalArgumentException("not the bytes of a Parcel"));
      position = own;
      for (int i = 0; i < n; i++) {
        int at = readInt(), kind = readInt();
        byte[] frozen = readBytes();
        if (at < 0 || at > own - 4 || data.getInt(at) != OBJECT || frozen == null) throw bad("invalid Parcel object offset");
        objects.put(at, new Frozen(kind, frozen));
      }
      size = own;
    }
    position = size;
  }
  private static Object thaw(Vm vm, Frozen f) {
    if (f.kind == SERIAL) {
      Object in = vm.construct("Ljava/io/ObjectInputStream;", "(Ljava/io/InputStream;)V", vm.construct("Ljava/io/ByteArrayInputStream;", "([B)V", (Object) f.bytes));
      return vm.call(in, "readObject", "()" + OBJ);
    }
    Parcels p = new Parcels();
    p.unmarshall(f.bytes, 0, f.bytes.length);
    p.position = 0;
    if (f.kind == SPAN) {
      String type = p.readString();
      String[] made = span(type);
      Object[] parts = new Object[made.length / 2];
      StringBuilder takes = new StringBuilder("(");
      for (int i = 0; i < parts.length; i++) { parts[i] = made[2 * i].length() == 1 ? (Object) p.readInt() : p.readString(); takes.append(made[2 * i]); }
      return vm.construct(type, takes.append(")V").toString(), parts);
    }
    int first = f.kind == SPANS ? 0 : p.readInt();
    if (f.kind == SIZE) return first == 0 ? vm.construct("Landroid/util/Size;", "(II)V", p.readInt(), p.readInt()) : vm.construct("Landroid/util/SizeF;", "(FF)V", p.readInt(), p.readInt());
    if (f.kind == FLAGS) {
      Obj out = vm.construct("Landroid/util/SparseBooleanArray;");
      for (int i = 0; i < first; i++) vm.call(out, "put", "(IZ)V", p.readInt(), p.readInt());
      return out;
    }
    Obj text = vm.construct(SPANNABLE, "(" + TEXT + ")V", p.readString());
    for (int i = p.readInt(); i > 0; i--) vm.call(text, "setSpan", "(" + OBJ + "III)V", p.readValue(vm, null), p.readInt(), p.readInt(), p.readInt());
    return text;
  }

  // Arrays

  private void writeArray(Object array, int each) {
    if (array == null) { writeInt(-1); return; }
    if (array instanceof byte[] b) { writeBytes(b, 0, b.length); return; }
    int count = Interpreter.length(array);
    writeInt(count);
    for (int i = 0; i < count; i++) {
      if (array instanceof String[] s) writeString(s[i]);
      else if (array instanceof Object[] o) writeString((String) o[i]);
      else if (each == 8) writeLong(Interpreter.arrayBits(array, i));
      else writeInt((int) Interpreter.arrayBits(array, i));
    }
  }

  private void fill(Vm vm, Object array, int each) {
    for (int i = 0, count = Interpreter.length(array); i < count; i++) {
      if (array instanceof Object[]) Interpreter.arrayPut(vm, array, i, readString());
      else Interpreter.putBits(array, i, each == 8 ? readLong() : readInt());
    }
  }

  private Object create(Vm vm, String type) {
    if (type.equals("[B")) return readBytes();
    int count = readInt(), each = type.equals("[J") || type.equals("[D") ? 8 : 4;
    if (count < 0 || count > available() / each) return null;
    Object array = Interpreter.newArray(vm, type, count);
    fill(vm, array, each);
    return array;
  }

  private void into(Vm vm, Object array, String type) {
    int length = Interpreter.length(array);
    if (type.equals("[B")) {
      if (readInt() != length) throw bad("bad array lengths");
      int at = take(pad(length));
      if (at < 0) throw bad("bad array lengths");
      System.arraycopy(data.array(), at, array, 0, length);
      return;
    }
    if (readInt() != length) throw bad("bad array lengths");
    fill(vm, array, type.equals("[J") || type.equals("[D") ? 8 : 4);
  }

  private static Vm.Thrown bad(String message) { return new Vm.Thrown(new RuntimeException(message)); }

  // Parcelables

  static Obj peer(Vm vm, Parcels parcel) {
    Obj obj = vm.allocate(TYPE);
    obj.data = parcel;
    return obj;
  }

  static Parcels of(Object parcel) { return (Parcels) ((Obj) Objects.requireNonNull(Vm.ref(parcel))).data; }

  static Object field(Vm vm, String owner, String name) {
    Obj made = name.equals("CREATOR") ? creator(vm, owner) : null;
    return made == null ? Platform.MISSING : made;
  }

  /** CREATOR of a platform type that has one, or null. */
  static Obj creator(Vm vm, String type) {
    if (!Hierarchy.known(type) || !vm.assignable(type, PARCELABLE)) return null;
    Makers makers = vm.state(Makers.class, Makers::new);
    return makers.known.computeIfAbsent(type, k -> {
      Obj made = vm.allocate(CREATOR);
      made.data = new Maker(type);
      return made;
    });
  }

  /** The CREATOR a class declares or inherits. */
  private static Obj creatorOf(Vm vm, String name) {
    String type = "L" + name.replace('.', '/') + ";";
    for (String at = type; at != null; at = vm.superType(at)) {
      if (Vm.platform(at)) return creator(vm, at);
      DexClass known = vm.definition(at);
      if (known == null) throw Platform.error(vm, BAD, "ClassNotFoundException when unmarshalling: " + name);
      Object value = known.staticValue("CREATOR");
      if (value != null) return (Obj) value;
    }
    return null;
  }

  private static Obj required(Vm vm, String name, String wanted) {
    Obj creator = creatorOf(vm, name);
    if (creator == null) throw Platform.error(vm, BAD, "Parcelable protocol requires a Parcelable.Creator object called CREATOR on class " + name);
    if (wanted != null && !vm.assignable("L" + name.replace('.', '/') + ";", wanted))
      throw Platform.error(vm, BAD, "Parcelable creator " + name + " is not a subclass of required class "
          + wanted.substring(1, wanted.length() - 1).replace('/', '.') + " provided in the parameter");
    return creator;
  }

  private Object make(Vm vm, Obj creator, Object loader) {
    Obj self = peer(vm, this);
    if (creator.data instanceof Maker maker) return read(vm, maker.type);
    if (vm.isInstance(creator, LOADED)) return vm.call(creator, "createFromParcel", "(" + TYPE + LOADER + ")" + OBJ, self, loader);
    return vm.call(creator, "createFromParcel", "(" + TYPE + ")" + OBJ, self);
  }

  private Object array(Vm vm, Obj creator, int count) {
    if (creator.data instanceof Maker maker) return Interpreter.newArray(vm, "[" + maker.type, count);
    return vm.call(creator, "newArray", "(I)[" + OBJ, count);
  }

  void writeParcelable(Vm vm, Object value, int flags) {
    if (value == null) { writeString(null); return; }
    writeString(vm.type(value).replace('/', '.').substring(1, vm.type(value).length() - 1));
    vm.call(value, "writeToParcel", "(" + TYPE + "I)V", peer(vm, this), flags);
  }

  /** The app and a plugin may each have a class of this name: the reader gets its own, and the writer's where LOADER has none. */
  private static String known(Vm vm, Object loader, String name) {
    String own = loader == null ? null : vm.loaders.inherited(Vm.ref(loader), GuestDex.original("L" + name.replace('.', '/') + ";"));
    return own == null ? name : own.substring(1, own.length() - 1).replace('/', '.');
  }

  static boolean foreign(Vm vm, Object loader, Obj value) {
    String own = vm.isInstance(value, PARCELABLE) ? vm.loaders.inherited(Vm.ref(loader), GuestDex.original(value.type)) : null;
    return own != null && !own.equals(value.type);
  }

  /** VALUE written and read again, by LOADER. */
  static Object again(Vm vm, Object value, Object loader) {
    try (Parcels p = new Parcels()) {
      p.writeValue(vm, value, 0);
      p.position = 0;
      return p.readValue(vm, loader);
    }
  }

  Object readParcelable(Vm vm, Object loader, String wanted) {
    String name = readString();
    if (name == null) return null;
    return make(vm, required(vm, vm.framework.guestPlugins == null ? name : known(vm, loader, name), wanted), loader);
  }

  private void writeTyped(Vm vm, Object value, int flags) {
    writeInt(value == null ? 0 : 1);
    if (value != null) vm.call(value, "writeToParcel", "(" + TYPE + "I)V", peer(vm, this), flags);
  }

  private Object readTyped(Vm vm, Obj creator) { return readInt() == 0 ? null : make(vm, creator, null); }

  // A platform object's own part

  /** What writeToParcel of a platform type stores. A type without a layout here travels as a copy of the object. */
  static void write(Vm vm, String owner, Obj self, Parcels p, int flags) {
    switch (owner) {
      case Extras.BUNDLE, Extras.PERSISTABLE -> p.writeBundle(vm, self);
      case GuestUri.TYPE -> { p.writeInt(1); p.writeString(GuestUri.of(self).toString()); }
      case SpanTypes.URL -> p.writeString((String) Beans.value(self, "mURL", "Ljava/lang/String;"));
      case Component.TYPE -> { p.writeString(Component.of(self).pkg()); p.writeString(Component.of(self).name()); }
      case Binders.UUID -> {
        java.util.UUID id = (java.util.UUID) self.data;
        p.writeLong(id.getMostSignificantBits());
        p.writeLong(id.getLeastSignificantBits());
      }
      case Processes.USER -> p.writeInt(self.data instanceof Integer id ? id : 0);
      case GuestSurface.SURFACE -> {
        GuestSurface surface = (GuestSurface) self.data;
        Obj texture = surface == null ? null : surface.texture();
        p.writeObject(texture != null ? texture : own(vm, owner, self));
        if (surface != null && (flags & 1) != 0) surface.release(self); // PARCELABLE_WRITE_RETURN_VALUE
      }
      case Descriptors.PFD, Descriptors.ASSET -> {
        Held copy = new Held(vm, Descriptors.duplicate(vm, self));
        try { p.writeObject(copy); }
        catch (Throwable t) { copy.release(); throw t; }
        if ((flags & 1) != 0) Descriptors.release(vm, self); // PARCELABLE_WRITE_RETURN_VALUE
      }
      case Clips.ABOUT -> {
        Clips.About about = (Clips.About) self.data;
        p.writeValue(vm, about.label, 0);
        p.writeStrings(about.types.toArray(String[]::new));
        p.writeLong(about.created);
        p.writeBundle(vm, about.extras);
      }
      case Clips.CLIP -> {
        Clips.Clip clip = (Clips.Clip) self.data;
        write(vm, Clips.ABOUT, clip.description(), p, 0);
        p.writeInt(clip.items().size());
        for (Obj entry : clip.items()) {
          Clips.Item item = (Clips.Item) entry.data;
          p.writeValue(vm, item.text(), 0);
          p.writeString(item.html());
          p.writeTyped(vm, item.intent(), 0);
          p.writeTyped(vm, item.uri(), 0);
        }
      }
      case Jobs.TRIGGER -> {
        GuestContent.Registration t = (GuestContent.Registration) self.data;
        write(vm, GuestUri.TYPE, t.observer(), p, 0);
        p.writeInt(t.descendants() ? 1 : 0);
      }
      case Intents.TYPE -> writeIntent(vm, self, p);
      case Loopers.MESSAGE -> writeMessage(vm, self, p);
      case Jobs.INFO -> writeJobInfo(vm, self, p);
      case GuestValues.TYPE -> {
        GuestValues gv = GuestValues.of(self);
        Map<String, Object> vals = gv == null ? null : gv.map();
        p.writeInt(vals == null ? -1 : vals.size());
        if (vals != null) vals.forEach((k, v) -> { p.writeString(k); p.writeValue(vm, Interpreter.boxed(v), 0); });
      }
      case "Landroid/media/AudioAttributes;" -> {
        p.writeInt((int) Beans.value(self, "usage", "I"));
        p.writeInt((int) Beans.value(self, "contentType", "I"));
        p.writeInt((int) Beans.value(self, "flags", "I"));
      }
      case "Landroid/graphics/Rect;" -> {
        p.writeInt(Geometry.get(self, "left"));
        p.writeInt(Geometry.get(self, "top"));
        p.writeInt(Geometry.get(self, "right"));
        p.writeInt(Geometry.get(self, "bottom"));
      }
      case Framework.ABS_STATE, Framework.BASE_STATE -> {
        if (self.data instanceof Widget.Saved saved) {
          p.writeString(WIDGET_SAVED_MARKER);
          p.writeInt(saved.values().length);
          for (Object value : saved.values()) p.writeValue(vm, Interpreter.boxed(value), 0);
        } else {
          p.writeParcelable(vm, self.data, flags);
        }
      }
      case SIGNING -> {
        Signing.Details info = Packages.details(vm, self);
        p.writeInt(info.scheme());
        p.writeCertificates(info.signers());
        p.writeCertificates(info.past());
      }
      default -> {
        Object copy = Extras.copy(self);
        p.writeObject(copy == self && !Binders.shared(owner) ? own(vm, owner, self) : copy);
      }
    }
  }

  private static final String SIGNING = "Landroid/content/pm/SigningInfo;";

  private void writeCertificates(List<byte[]> all) {
    writeInt(all == null ? -1 : all.size());
    if (all != null) for (byte[] each : all) writeRawBytes(each);
  }

  // A short read of a normal Parcel integer returns zero. Here zero is an actual value (an unsigned package).
  private int signingInt() {
    int at = take(4);
    if (at < 0) throw bad("truncated SigningInfo");
    return data.getInt(at);
  }

  private List<byte[]> readCertificates(boolean history) {
    int count = signingInt();
    if (history && count == -1) return null;
    // Each entry needs a length and at least one padded word. Never allocate from the declared count.
    if (count < 0 || count > available() / 8) throw bad("invalid SigningInfo certificate count");
    List<byte[]> all = new ArrayList<>();
    for (int i = 0; i < count; i++) {
      byte[] certificate = readBytes();
      if (certificate == null || certificate.length == 0) throw bad("invalid SigningInfo certificate");
      try { Signing.key(certificate); } // getPublicKeys expects an encoded X.509 certificate
      catch (IllegalStateException e) { throw bad("invalid SigningInfo certificate"); }
      all.add(certificate);
    }
    return all;
  }

  private Obj readSigningInfo(Vm vm) {
    int scheme = signingInt();
    if (scheme < 0 || scheme > 4) throw bad("invalid SigningInfo scheme");
    List<byte[]> signers = readCertificates(false), past = readCertificates(true);
    if ((scheme == 0) != signers.isEmpty()) throw bad("invalid SigningInfo signers");
    if (past != null && (scheme < 3 || signers.size() != 1 || past.size() < 2
        || !Arrays.equals(past.get(past.size() - 1), signers.get(0)))) throw bad("invalid SigningInfo history");
    Obj info = vm.allocate(SIGNING);
    info.data = new Signing.Details(scheme, signers, past);
    return info;
  }

  private static void writeIntent(Vm vm, Obj self, Parcels p) {
    Intents i = Intents.of(self);
    p.writeString(i.action);
    p.writeString(i.data == null ? null : i.data.text());
    p.writeString(i.mimeType);
    p.writeString(i.identifier);
    p.writeInt(i.flags);
    p.writeString(i.packageName);
    p.writeInt(i.component == null ? 0 : 1);
    if (i.component != null) {
      p.writeString(i.component.pkg());
      p.writeString(i.component.name());
    }
    if (i.categories == null) {
      p.writeInt(-1);
    } else {
      p.writeInt(i.categories.size());
      for (String c : i.categories) p.writeString(c);
    }
    p.writeInt(i.extras == null ? 0 : 1);
    if (i.extras != null) p.writeBundle(vm, Extras.peer(i.extras));
    p.writeInt(i.selector == null ? 0 : 1);
    if (i.selector != null) writeIntent(vm, i.selector, p);
    p.writeInt(i.bounds == null ? 0 : 1);
    if (i.bounds != null) write(vm, "Landroid/graphics/Rect;", i.bounds, p, 0);
    p.writeTyped(vm, i.clip, 0);
  }

  private Obj readIntent(Vm vm) {
    Intents i = new Intents();
    i.action = readString();
    String dat = readString();
    if (dat != null) i.data = new GuestUri(dat);
    i.mimeType = readString();
    i.identifier = readString();
    i.flags = readInt();
    i.packageName = readString();
    if (readInt() != 0) i.component = new Component(readString(), readString());
    int cats = readInt();
    if (cats >= 0) {
      i.categories = new java.util.LinkedHashSet<>();
      for (int k = 0; k < cats; k++) i.categories.add(readString());
    }
    if (readInt() != 0) {
      Obj b = readBundle(vm, Extras.BUNDLE, null);
      if (b != null) i.extras = Extras.of(b);
    }
    if (readInt() != 0) i.selector = readIntent(vm);
    if (readInt() != 0) i.bounds = (Obj) read(vm, "Landroid/graphics/Rect;");
    if (readInt() != 0) i.clip = (Obj) read(vm, Clips.CLIP);
    return Intents.peer(i);
  }

  private static void writeMessage(Vm vm, Obj self, Parcels p) {
    Map<String, Object> f = self.fields;
    p.writeInt(f == null ? 0 : (int) f.getOrDefault("what", 0));
    p.writeInt(f == null ? 0 : (int) f.getOrDefault("arg1", 0));
    p.writeInt(f == null ? 0 : (int) f.getOrDefault("arg2", 0));
    Object obj = f == null ? null : f.get("obj");
    p.writeInt(obj != null && vm.isInstance(obj, PARCELABLE) ? 1 : 0);
    if (obj != null && vm.isInstance(obj, PARCELABLE)) p.writeParcelable(vm, obj, 0);
    Obj replyTo = f == null ? null : (Obj) f.get("replyTo");
    p.writeObject(replyTo);
    Obj dataBundle = f == null ? null : (Obj) f.get("data");
    p.writeBundle(vm, dataBundle);
    p.writeInt(f == null ? -1 : (int) f.getOrDefault("sendingUid", -1));
  }

  private Obj readMessage(Vm vm) {
    Obj msg = (Obj) vm.callStatic(Loopers.MESSAGE, "obtain", "()" + Loopers.MESSAGE);
    msg.fields.put("what", readInt());
    msg.fields.put("arg1", readInt());
    msg.fields.put("arg2", readInt());
    if (readInt() != 0) msg.fields.put("obj", readParcelable(vm, null, null));
    Object replyTo = readObject(vm);
    if (replyTo != null) msg.fields.put("replyTo", replyTo);
    Obj dataBundle = readBundle(vm, Extras.BUNDLE, null);
    if (dataBundle != null) msg.fields.put("data", dataBundle);
    msg.fields.put("sendingUid", readInt());
    return msg;
  }

  private static void writeJobInfo(Vm vm, Obj self, Parcels p) {
    Map<String, Object> f = self.fields == null ? Map.of() : self.fields;
    p.writeInt((int) f.getOrDefault("id", 0));
    Obj svc = (Obj) f.get("service");
    p.writeInt(svc == null ? 0 : 1);
    if (svc != null) write(vm, Component.TYPE, svc, p, 0);
    p.writeBundle(vm, (Obj) f.get("Extras"));
    p.writeBundle(vm, (Obj) f.get("TransientExtras"));
    p.writeInt((int) f.getOrDefault("periodic", 0));
    p.writeLong((long) f.getOrDefault("interval", 0L));
    p.writeLong((long) f.getOrDefault("flex", 0L));
    p.writeLong((long) f.getOrDefault("MinimumLatency", 0L));
    p.writeLong((long) f.getOrDefault("OverrideDeadline", 0L));
    p.writeLong((long) f.getOrDefault("backoff", 30_000L));
    p.writeInt((int) f.getOrDefault("backoffPolicy", 1));
    p.writeInt((int) f.getOrDefault("RequiredNetworkType", 0));
    p.writeInt((int) f.getOrDefault("RequiresCharging", 0));
    p.writeInt((int) f.getOrDefault("RequiresBatteryNotLow", 0));
    p.writeInt((int) f.getOrDefault("RequiresDeviceIdle", 0));
    p.writeInt((int) f.getOrDefault("RequiresStorageNotLow", 0));
    p.writeInt((int) f.getOrDefault("Persisted", 0));
    p.writeInt((int) f.getOrDefault("Expedited", 0));
    p.writeInt((int) f.getOrDefault("UserInitiated", 0));
    p.writeInt((int) f.getOrDefault("Prefetch", 0));
    p.writeInt((int) f.getOrDefault("ImportantWhileForeground", 0));
    p.writeInt((int) f.getOrDefault("Priority", 300));
    p.writeTyped(vm, f.get("ClipData"), 0);
    p.writeInt((int) f.getOrDefault("ClipGrantFlags", 0));
    List<?> triggers = (List<?>) f.getOrDefault("triggers", List.of());
    p.writeInt(triggers.size());
    for (Object trigger : triggers) write(vm, Jobs.TRIGGER, (Obj) trigger, p, 0);
    p.writeLong((long) f.getOrDefault("TriggerContentUpdateDelay", -1L));
    p.writeLong((long) f.getOrDefault("TriggerContentMaxDelay", -1L));
    p.writeLong((long) f.getOrDefault("down", -1L));
    p.writeLong((long) f.getOrDefault("up", -1L));
    p.writeLong((long) f.getOrDefault("MinimumNetworkChunkBytes", -1L));
    Object request = f.get("RequiredNetwork");
    p.writeParcelable(vm, request, 0);
    if (request != null) {
      // The kit's NetworkCapabilities parcel carries the masks, but omits these two constraints.
      p.writeParcelable(vm, vm.call(request, "getNetworkSpecifier", "()Landroid/net/NetworkSpecifier;"), 0);
      List<Object> ids = Beans.list(vm, vm.call(request, "getSubscriptionIds", "()Ljava/util/Set;"));
      p.writeInt(ids.size());
      for (Object id : ids) p.writeInt((int) Interpreter.identity(id));
    }
  }

  private Obj readJobInfo(Vm vm) {
    Obj info = vm.allocate(Jobs.INFO);
    Beans.set(info, "id", readInt());
    if (readInt() != 0) Beans.set(info, "service", read(vm, Component.TYPE));
    Obj extras = readBundle(vm, Extras.PERSISTABLE, null);
    if (extras != null) Beans.set(info, "Extras", extras);
    Obj trans = readBundle(vm, Extras.BUNDLE, null);
    if (trans != null) Beans.set(info, "TransientExtras", trans);
    Beans.set(info, "periodic", readInt());
    Beans.set(info, "interval", readLong());
    Beans.set(info, "flex", readLong());
    Beans.set(info, "MinimumLatency", readLong());
    Beans.set(info, "OverrideDeadline", readLong());
    Beans.set(info, "backoff", readLong());
    Beans.set(info, "backoffPolicy", readInt());
    Beans.set(info, "RequiredNetworkType", readInt());
    Beans.set(info, "RequiresCharging", readInt());
    Beans.set(info, "RequiresBatteryNotLow", readInt());
    Beans.set(info, "RequiresDeviceIdle", readInt());
    Beans.set(info, "RequiresStorageNotLow", readInt());
    Beans.set(info, "Persisted", readInt());
    Beans.set(info, "Expedited", readInt());
    Beans.set(info, "UserInitiated", readInt());
    Beans.set(info, "Prefetch", readInt());
    Beans.set(info, "ImportantWhileForeground", readInt());
    Beans.set(info, "Priority", readInt());
    Beans.set(info, "ClipData", readTyped(vm, creator(vm, Clips.CLIP)));
    Beans.set(info, "ClipGrantFlags", readInt());
    int count = readInt();
    if (count < 0 || count > available() / 12) throw bad("invalid job trigger count");
    if (count > 0) {
      List<Object> triggers = new ArrayList<>();
      for (int i = 0; i < count; i++) triggers.add(read(vm, Jobs.TRIGGER));
      Beans.set(info, "triggers", triggers);
    }
    Beans.set(info, "TriggerContentUpdateDelay", readLong());
    Beans.set(info, "TriggerContentMaxDelay", readLong());
    Beans.set(info, "down", readLong());
    Beans.set(info, "up", readLong());
    Beans.set(info, "MinimumNetworkChunkBytes", readLong());
    String network = "Landroid/net/NetworkRequest;", builder = "Landroid/net/NetworkRequest$Builder;";
    Object request = readParcelable(vm, null, network);
    if (request != null) {
      Object specifier = readParcelable(vm, null, "Landroid/net/NetworkSpecifier;");
      int size = readInt();
      if (size < 0 || size > available() / 4) throw bad("invalid job subscription count");
      var subscriptions = new java.util.HashSet<Integer>();
      for (int i = 0; i < size; i++) subscriptions.add(readInt());
      if (specifier != null || !subscriptions.isEmpty()) {
        Obj b = vm.construct(builder, "(" + network + ")V", request);
        vm.call(b, "setNetworkSpecifier", "(Landroid/net/NetworkSpecifier;)" + builder, specifier);
        vm.call(b, "setSubscriptionIds", "(Ljava/util/Set;)" + builder, subscriptions);
        request = vm.call(b, "build", "()" + network);
      }
      Beans.set(info, "RequiredNetwork", request);
    }
    return info;
  }

  /** The platform half of an object, without what an app's subclass adds. */
  private static Obj own(Vm vm, String owner, Obj self) {
    if (self.type.equals(owner)) return vm.cloneObject(self);
    Obj copy = vm.allocate(owner);
    copy.data = self.data;
    if (self.fields != null) copy.fields = new java.util.HashMap<>(self.fields);
    return copy;
  }


  private Object read(Vm vm, String type) {
    return switch (type) {
      case Extras.BUNDLE, Extras.PERSISTABLE -> readBundle(vm, type, null);
      case GuestUri.TYPE -> readInt() == 0 ? null : GuestUri.parse(readString());
      case SpanTypes.URL -> vm.construct(type, "(Ljava/lang/String;)V", readString());
      case Component.TYPE -> { String pkg = readString(); yield pkg == null ? null : Component.peer(new Component(pkg, readString())); }
      case Binders.UUID -> {
        Obj id = vm.allocate(type);
        id.data = new java.util.UUID(readLong(), readLong());
        yield id;
      }
      case Processes.USER -> vm.callStatic(Processes.USER, "getUserHandleForUid", "(I)" + Processes.USER, readInt() * 100000);
      case GuestSurface.SURFACE -> Textures.readSurface(vm, vm.allocate(type), this);
      case Clips.ABOUT -> {
        Obj description = vm.allocate(type);
        Object label = readValue(vm, null);
        String[] types = readStrings(vm);
        if (types == null) throw bad("invalid clip MIME types");
        Clips.About about = new Clips.About(label, new ArrayList<>(Arrays.asList(types)), readLong());
        about.extras = readBundle(vm, Extras.PERSISTABLE, null);
        description.data = about;
        yield description;
      }
      case Clips.CLIP -> {
        Obj clip = vm.allocate(type), description = (Obj) read(vm, Clips.ABOUT);
        int count = readInt();
        if (count < 0 || count > available() / 16) throw bad("invalid clip item count");
        List<Obj> items = new ArrayList<>();
        for (int i = 0; i < count; i++) {
          Obj item = vm.allocate(Clips.ITEM);
          item.data = new Clips.Item(readValue(vm, null), readString(),
              (Obj) readTyped(vm, creator(vm, Intents.TYPE)), (Obj) readTyped(vm, creator(vm, GuestUri.TYPE)));
          items.add(item);
        }
        clip.data = new Clips.Clip(description, items);
        yield clip;
      }
      case Jobs.TRIGGER -> vm.construct(type, "(" + GuestUri.TYPE + "I)V", read(vm, GuestUri.TYPE), readInt());
      case Intents.TYPE -> readIntent(vm);
      case Loopers.MESSAGE -> readMessage(vm);
      case Jobs.INFO -> readJobInfo(vm);
      case GuestValues.TYPE -> {
        int count = readInt();
        if (count < 0) yield null;
        Map<String, Object> vals = new java.util.LinkedHashMap<>();
        for (int i = 0; i < count; i++) vals.put(readString(), Interpreter.identity(readValue(vm, null)));
        yield GuestValues.make(vm, vals);
      }
      case "Landroid/media/AudioAttributes;" ->
          Beans.make(vm, type, "usage", readInt(), "contentType", readInt(), "flags", readInt());
      case "Landroid/graphics/Rect;" -> Geometry.rect(vm, readInt(), readInt(), readInt(), readInt());
      case Framework.ABS_STATE, Framework.BASE_STATE -> state(vm, vm.allocate(type));
      case SIGNING -> readSigningInfo(vm);
      default -> readObject(vm);
    };
  }

  private static final String WIDGET_SAVED_MARKER = "\0apksim.Widget.Saved";

  private Obj state(Vm vm, Obj made) {
    int pos = position;
    String name = readString();
    if (WIDGET_SAVED_MARKER.equals(name)) {
      int count = readInt();
      if (count < 0 || count > available() / 4) throw bad("invalid widget saved state");
      Object[] values = new Object[count];
      for (int i = 0; i < count; i++) values[i] = Interpreter.identity(readValue(vm, null));
      made.data = new Widget.Saved(values);
      return made;
    }
    position = pos;
    made.data = readParcelable(vm, null, null);
    return made;
  }

  /** The platform constructor an app's subclass calls with a Parcel. */
  static boolean construct(Vm vm, String owner, Obj self, Object[] a) {
    if (!vm.assignable(owner, PARCELABLE)) return false;
    Parcels p = of(a[0]);
    if (owner.equals(Framework.ABS_STATE) || owner.equals(Framework.BASE_STATE)) { p.state(vm, self); return true; }
    if (!(p.read(vm, owner) instanceof Obj from)) return false;
    self.data = from.data;
    self.fields = from.fields;
    return true;
  }

  void writeBundle(Vm vm, Obj bundle) {
    if (bundle == null) { writeInt(-1); return; }
    Map<String, Object> values = Extras.of(bundle).copy().values;
    if (values.isEmpty()) { writeInt(0); return; }
    int start = position;
    writeInt(0);
    writeInt(BUNDLE);
    writeInt(values.size());
    values.forEach((key, value) -> { writeString(key); writeValue(vm, Interpreter.boxed(value), 0); });
    data.putInt(start, position - start - 8);
  }

  Obj readBundle(Vm vm, String type, Object loader) {
    int length = readInt();
    if (length < 0) return null;
    Extras extras = new Extras();
    extras.loader = loader;
    if (length > 0) {
      if (readInt() != BUNDLE) throw new Vm.Thrown(new IllegalStateException("Bad magic number for Bundle"));
      for (int i = readInt(); i > 0; i--) { String key = readString(); extras.values.put(key, Interpreter.identity(readValue(vm, loader))); }
    }
    Obj made = vm.allocate(type);
    made.data = extras;
    return made;
  }

  // Values of any type

  private void writeValue(Vm vm, Object word, int flags) {
    Object value = Interpreter.identity(word);
    if (value == null) { writeInt(-1); return; }
    if (value instanceof String s) { writeInt(0); writeString(s); return; }
    if (value instanceof Integer i) { writeInt(1); writeInt(i); return; }
    if (value instanceof Short s) { writeInt(5); writeInt(s); return; }
    if (value instanceof Long l) { writeInt(6); writeLong(l); return; }
    if (value instanceof Float f) { writeInt(7); writeInt(Float.floatToRawIntBits(f)); return; }
    if (value instanceof Double d) { writeInt(8); writeLong(Double.doubleToRawLongBits(d)); return; }
    if (value instanceof Boolean b) { writeInt(9); writeInt(b ? 1 : 0); return; }
    if (value instanceof Byte b) { writeInt(20); writeInt(b); return; }
    if (value instanceof Character c) { writeInt(29); writeInt(c); return; }
    if (value instanceof byte[] b) { writeInt(13); writeArray(b, 1); return; }
    if (value instanceof int[] b) { writeInt(18); writeArray(b, 4); return; }
    if (value instanceof long[] b) { writeInt(19); writeArray(b, 8); return; }
    if (value instanceof boolean[] b) { writeInt(23); writeArray(b, 4); return; }
    if (value instanceof double[] b) { writeInt(28); writeArray(b, 8); return; }
    if (value instanceof short[] b) { writeInt(30); writeArray(b, 4); return; }
    if (value instanceof char[] b) { writeInt(31); writeArray(b, 4); return; }
    if (value instanceof float[] b) { writeInt(32); writeArray(b, 4); return; }
    if (value instanceof Named named) {
      writeInt(4);
      int at = begin();
      writeString(named.className());
      named.writer().accept(peer(vm, this));
      end(at);
      return;
    }
    String type = vm.type(value);
    if (type.equals("[Ljava/lang/String;")) { writeInt(14); writeArray(value, 4); }
    else if (value instanceof Object[] array) writeArrayValue(vm, array, type, flags);
    else if (Extras.bundle(type)) { writeInt(type.equals(Extras.BUNDLE) ? 3 : 25); writeBundle(vm, (Obj) value); }
    else if (vm.isInstance(value, "Ljava/util/Map;")) { writeInt(2); int at = begin(); writeMap(vm, value); end(at); }
    else if (vm.isInstance(value, PARCELABLE)) { writeInt(4); int at = begin(); writeParcelable(vm, value, flags); end(at); }
    else if (vm.isInstance(value, "Ljava/lang/CharSequence;")) { writeInt(10); writeObject(value); }
    else if (vm.isInstance(value, LIST)) { writeInt(11); int at = begin(); writeList(vm, value); end(at); }
    else if (type.equals("Landroid/util/SparseArray;")) { writeInt(12); int at = begin(); writeSparse(vm, (Obj) value); end(at); }
    else if (type.equals("Landroid/util/SparseBooleanArray;")) { writeInt(22); writeObject(vm.cloneObject((Obj) value)); }
    else if (vm.isInstance(value, Binders.IBINDER)) { writeInt(15); writeBinder(value); }
    else if (type.equals("Landroid/util/Size;") || type.equals("Landroid/util/SizeF;")) { writeInt(26); writeObject(value); }
    else if (vm.isInstance(value, "Ljava/io/Serializable;")) { writeInt(21); int at = begin(); writeObject(value); end(at); }
    else throw new Vm.Thrown(new IllegalArgumentException("Parcel: unknown type for value " + vm.text(value)));
  }

  private void writeArrayValue(Vm vm, Object[] array, String type, int flags) {
    String element = type.substring(1);
    if (element.equals("Ljava/lang/CharSequence;")) {
      Object copy = Interpreter.newArray(vm, type, array.length);
      for (int i = 0; i < array.length; i++) Interpreter.arrayPut(vm, copy, i, array[i]);
      writeInt(24);
      writeObject(copy);
      return;
    }
    if (vm.assignable(element, PARCELABLE)) { writeInt(16); int at = begin(); writeParcelables(vm, array, flags); end(at); return; }
    if (element.equals(OBJ)) { writeInt(17); int at = begin(); writeItems(vm, array); end(at); return; }
    writeInt(21); // Serializable
    int at = begin();
    writeObject(array);
    end(at);
  }

  /** Values of these kinds say how long they are, so that a reader can skip them. */
  private int begin() { writeInt(0); return position; }
  private void end(int start) { data.putInt(start - 4, position - start); }

  private Object readValue(Vm vm, Object loader) {
    int kind = readInt();
    switch (kind) { case 2, 4, 11, 12, 16, 17, 21 -> readInt(); default -> {} }
    return switch (kind) {
      case -1 -> null;
      case 0 -> readString();
      case 1 -> Interpreter.boxed(readInt());
      case 2 -> { Map<Object, Object> map = new java.util.HashMap<>(); readMap(vm, map, loader); yield map; }
      case 3 -> readBundle(vm, Extras.BUNDLE, loader);
      case 4 -> readParcelable(vm, loader, null);
      case 5 -> Interpreter.boxed((short) readInt());
      case 6 -> Interpreter.boxed(readLong());
      case 7 -> Interpreter.boxed(Float.intBitsToFloat(readInt()));
      case 8 -> Interpreter.boxed(Double.longBitsToDouble(readLong()));
      case 9 -> Interpreter.boxed(readInt() == 1);
      case 15 -> readBinder(vm);
      case 10, 21, 22, 24, 26 -> Interpreter.boxed(readObject(vm));
      case 11 -> readList(vm, loader);
      case 12 -> readSparse(vm, loader);
      case 13 -> create(vm, "[B");
      case 14 -> create(vm, "[Ljava/lang/String;");
      case 16 -> readParcelables(vm, loader, PARCELABLE);
      case 17 -> readItems(vm, loader);
      case 18 -> create(vm, "[I");
      case 19 -> create(vm, "[J");
      case 20 -> Interpreter.boxed((byte) readInt());
      case 23 -> create(vm, "[Z");
      case 25 -> readBundle(vm, Extras.PERSISTABLE, loader);
      case 28 -> create(vm, "[D");
      case 29 -> Interpreter.boxed((char) readInt());
      case 30 -> create(vm, "[S");
      case 31 -> create(vm, "[C");
      case 32 -> create(vm, "[F");
      default -> throw bad("Parcel " + this + ": Unmarshalling unknown type code " + kind + " at offset " + (position - 4));
    };
  }

  private void writeMap(Vm vm, Object map) {
    if (map == null) { writeInt(-1); return; }
    List<Object> entries = Beans.list(vm, vm.call(map, "entrySet", "()Ljava/util/Set;"));
    writeInt(entries.size());
    for (Object entry : entries) {
      writeValue(vm, vm.call(entry, "getKey", "()" + OBJ), 0);
      writeValue(vm, vm.call(entry, "getValue", "()" + OBJ), 0);
    }
  }

  private boolean readMap(Vm vm, Object into, Object loader) {
    int count = readInt();
    for (int i = 0; i < count; i++)
      vm.call(into, "put", "(" + OBJ + OBJ + ")" + OBJ, readValue(vm, loader), readValue(vm, loader));
    return count >= 0;
  }

  private void writeList(Vm vm, Object list) { if (list == null) writeInt(-1); else writeItems(vm, Beans.list(vm, list).toArray()); }

  private void writeItems(Vm vm, Object[] items) {
    if (items == null) { writeInt(-1); return; }
    writeInt(items.length);
    for (Object item : items) writeValue(vm, Interpreter.boxed(item), 0);
  }

  private ArrayList<Object> readList(Vm vm, Object loader) {
    int count = readInt();
    if (count < 0) return null;
    ArrayList<Object> list = new ArrayList<>();
    for (int i = 0; i < count; i++) list.add(Interpreter.identity(readValue(vm, loader)));
    return list;
  }

  private Object readItems(Vm vm, Object loader) {
    List<Object> list = readList(vm, loader);
    return list == null ? null : array(vm, "[" + OBJ, list);
  }

  private static Object array(Vm vm, String type, List<Object> items) {
    Object array = Interpreter.newArray(vm, type, items.size());
    for (int i = 0; i < items.size(); i++) Interpreter.arrayPut(vm, array, i, items.get(i));
    return array;
  }

  private void writeSparse(Vm vm, Obj sparse) {
    if (sparse == null) { writeInt(-1); return; }
    int count = (int) vm.call(sparse, "size", "()I");
    writeInt(count);
    for (int i = 0; i < count; i++) {
      writeInt((int) vm.call(sparse, "keyAt", "(I)I", i));
      writeValue(vm, vm.call(sparse, "valueAt", "(I)" + OBJ, i), 0);
    }
  }

  private Obj readSparse(Vm vm, Object loader) {
    int count = readInt();
    if (count < 0) return null;
    Obj sparse = vm.construct("Landroid/util/SparseArray;");
    for (int i = 0; i < count; i++) vm.call(sparse, "put", "(I" + OBJ + ")V", readInt(), readValue(vm, loader));
    return sparse;
  }

  private void writeParcelables(Vm vm, Object array, int flags) {
    if (array == null) { writeInt(-1); return; }
    writeInt(((Object[]) array).length);
    for (Object item : (Object[]) array) writeParcelable(vm, item, flags);
  }

  private Object readParcelables(Vm vm, Object loader, String type) {
    int count = readInt();
    if (count < 0) return null;
    Object array = Interpreter.newArray(vm, "[" + type, count);
    for (int i = 0; i < count; i++) Interpreter.arrayPut(vm, array, i, readParcelable(vm, loader, type.equals(PARCELABLE) ? null : type));
    return array;
  }

  // Errors

  private void writeException(Vm vm, Object thrown) {
    int code = 0;
    for (int i = 1; i < ERRORS.length; i++) if (vm.isInstance(thrown, ERRORS[i])) { code = -i; break; }
    if (code == 0) throw thrown instanceof RuntimeException e ? new Vm.Thrown(e) : new Vm.Thrown(thrown);
    writeInt(code);
    writeString((String) vm.call(thrown, "getMessage", "()Ljava/lang/String;"));
    writeInt(0); // no remote stack trace: it was not asked for
  }

  private void readException(Vm vm, int code, String message) {
    if (code == 0) return;
    int kind = -code;
    if (kind < 1 || kind >= ERRORS.length) throw bad("Unknown exception code: " + code + " msg " + message);
    if (ERRORS[kind].startsWith("Landroid/")) throw Platform.error(vm, ERRORS[kind], message);
    throw new Vm.Thrown(switch (kind) {
      case 1 -> new SecurityException(message);
      case 3 -> new IllegalArgumentException(message);
      case 4 -> new NullPointerException(message);
      case 5 -> new IllegalStateException(message);
      default -> new UnsupportedOperationException(message);
    });
  }

  // Calls

  private static String wanted(Object type) { return type == null ? null : ((Vm.Type) type).descriptor(); }

  static Object call(Vm vm, String owner, String method, Obj self, Object[] a) {
    if (owner.equals(CREATOR) || owner.equals(LOADED)) {
      if (self == null || !(self.data instanceof Maker maker)) return Platform.MISSING;
      return switch (method.substring(0, method.indexOf('('))) {
        case "createFromParcel" -> of(a[0]).read(vm, maker.type);
        case "newArray" -> Interpreter.newArray(vm, "[" + maker.type, (int) a[0]);
        default -> Platform.MISSING;
      };
    }
    if (method.startsWith("obtain(")) return peer(vm, new Parcels());
    if (self == null) return Platform.MISSING;
    if (!(self.data instanceof Parcels p)) throw new Vm.Thrown(new IllegalStateException("Parcel was recycled"));
    int open = method.indexOf('(');
    String name = method.substring(0, open), args = method.substring(open + 1, method.indexOf(')')), result = method.substring(method.indexOf(')') + 1);
    Object first = a.length == 0 ? null : a[0];
    if (name.startsWith("write")) {
      if (!p.write(vm, name, args, first, a)) return Platform.MISSING;
      return null;
    }
    if (name.startsWith("create") && args.isEmpty() && result.startsWith("[") && (result.length() == 2 || name.equals("createStringArray")))
      return p.create(vm, result);
    if (name.startsWith("read") && name.endsWith("Array") && args.startsWith("[") && (args.length() == 2 || name.equals("readStringArray"))) {
      p.into(vm, Objects.requireNonNull(first), args);
      return null;
    }
    switch (name) {
      case "recycle" -> {
        self.data = null;
        p.close();
      }
      case "dataPosition" -> { return p.position; }
      case "dataSize" -> { return p.rawSize(); }
      case "dataAvail" -> { return p.available(); }
      case "dataCapacity" -> { return p.data.capacity(); }
      case "setDataPosition" -> {
        if ((int) first < 0) throw new Vm.Thrown(new IllegalArgumentException("negative position"));
        p.position = (int) first;
      }
      case "setDataSize" -> p.resize((int) first);
      case "setDataCapacity" -> {
        int capacity = (int) first;
        if (capacity < 0 || capacity > p.data.capacity()) p.allocate(capacity);
      }
      case "setPropagateAllowBlocking" -> {}
      case "appendFrom" -> p.append(vm, of(first), (int) a[1], (int) a[2]);
      case "marshall" -> { if (!args.isEmpty()) return Platform.MISSING; return p.marshall(vm); }
      case "unmarshall" -> {
        if (!args.equals("[BII")) return Platform.MISSING;
        Objects.checkFromIndexSize((int) a[1], (int) a[2], ((byte[]) first).length);
        p.unmarshall((byte[]) first, (int) a[1], (int) a[2]);
      }
      case "hasFileDescriptors" -> {
        Map<Integer, Object> in = args.isEmpty() ? p.objects : p.objects.subMap((int) first, (int) first + (int) a[1]);
        return in.values().stream().anyMatch(v -> v instanceof Held || !(v instanceof Frozen) && vm.type(v).equals(Descriptors.PFD)) ? 1 : 0;
      }
      case "enforceNoDataAvail" -> {
        if (p.available() > 0) throw Platform.error(vm, BAD, "Parcel data not fully consumed, unread size: " + p.available());
      }
      case "enforceInterface" -> {
        p.readInt(); p.readInt(); p.readInt();
        if (!Objects.equals(p.readString(), first)) throw new Vm.Thrown(new SecurityException("Binder invocation to an incorrect interface"));
      }
      default -> { return p.read(vm, self, name, args, result, first, a); }
    }
    return null;
  }

  private boolean write(Vm vm, String name, String args, Object first, Object[] a) {
    switch (name) {
      case "writeInt", "writeBoolean", "writeByte", "writeFloat" -> writeInt((int) first);
      case "writeLong", "writeDouble" -> writeLong((long) first);
      case "writeString" -> writeString((String) first);
      case "writeByteArray", "writeBlob" -> {
        if (args.length() > 2) writeBytes((byte[]) first, (int) a[1], (int) a[2]); else writeArray(first, 1);
      }
      case "writeBooleanArray", "writeCharArray", "writeIntArray", "writeFloatArray", "writeStringArray" -> writeArray(first, 4);
      case "writeLongArray", "writeDoubleArray" -> writeArray(first, 8);
      case "writeStringList" -> writeArray(first == null ? null : Beans.list(vm, first).toArray(), 4);
      case "writeValue" -> writeValue(vm, first, 0);
      case "writeMap" -> writeMap(vm, first);
      case "writeList" -> writeList(vm, first);
      case "writeArray" -> writeItems(vm, (Object[]) first);
      case "writeSparseArray" -> writeSparse(vm, (Obj) first);
      case "writeSparseBooleanArray" -> writeObject(first == null ? null : vm.cloneObject((Obj) first));
      case "writeSize", "writeSizeF", "writeSerializable" -> writeObject(Interpreter.identity(first));
      case "writeStrongBinder" -> writeBinder(first);
      case "writeFileDescriptor" -> writeDescriptor(vm, first);
      case "writeStrongInterface" -> writeBinder(first == null ? null : vm.call(first, "asBinder", "()" + Binders.IBINDER));
      case "writeBinderArray", "writeBinderList", "writeInterfaceArray", "writeInterfaceList" -> {
        if (first == null) { writeInt(-1); return true; }
        List<Object> all = first instanceof Object[] array ? Arrays.asList(array) : Beans.list(vm, first);
        writeInt(all.size());
        for (Object item : all)
          writeBinder(item != null && name.contains("Interface") ? vm.call(item, "asBinder", "()" + Binders.IBINDER) : item);
      }
      case "writeParcelable" -> writeParcelable(vm, first, (int) a[1]);
      case "writeParcelableArray" -> writeParcelables(vm, first, (int) a[1]);
      case "writeParcelableList" -> writeParcelables(vm, first == null ? null : Beans.list(vm, first).toArray(), (int) a[1]);
      case "writeParcelableCreator" -> { String type = vm.type(first); writeString(type.substring(1, type.length() - 1).replace('/', '.')); }
      case "writeTypedObject" -> writeTyped(vm, first, (int) a[1]);
      case "writeTypedArray", "writeTypedList" -> {
        if (first == null) { writeInt(-1); return true; }
        Object[] all = first instanceof Object[] array ? array : Beans.list(vm, first).toArray();
        writeInt(all.length);
        for (Object item : all) writeTyped(vm, item, a.length > 1 ? (int) a[1] : 0);
      }
      case "writeTypedSparseArray" -> {
        if (first == null) { writeInt(-1); return true; }
        int count = (int) vm.call(first, "size", "()I");
        writeInt(count);
        for (int i = 0; i < count; i++) {
          writeInt((int) vm.call(first, "keyAt", "(I)I", i));
          writeTyped(vm, vm.call(first, "valueAt", "(I)" + OBJ, i), (int) a[1]);
        }
      }
      case "writeTypedArrayMap" -> {
        if (first == null) { writeInt(-1); return true; }
        List<Object> entries = Beans.list(vm, vm.call(first, "entrySet", "()Ljava/util/Set;"));
        writeInt(entries.size());
        for (Object entry : entries) {
          writeString((String) vm.call(entry, "getKey", "()" + OBJ));
          writeTyped(vm, vm.call(entry, "getValue", "()" + OBJ), (int) a[1]);
        }
      }
      case "writeBundle", "writePersistableBundle" -> writeBundle(vm, (Obj) first);
      case "writeInterfaceToken" -> { writeInt(0); writeInt(-1); writeInt(0x53595354); writeString((String) first); } // strict mode, work source, "SYST"
      case "writeNoException" -> writeInt(0);
      case "writeException" -> writeException(vm, first);
      default -> { return false; }
    }
    return true;
  }

  private Object read(Vm vm, Obj self, String name, String args, String result, Object first, Object[] a) {
    switch (name) {
      case "readInt" -> { return readInt(); }
      case "readFloat" -> { return readInt(); }
      case "readBoolean" -> { return readInt() != 0 ? 1 : 0; }
      case "readByte" -> { return (int) (byte) readInt(); }
      case "readLong", "readDouble" -> { return readLong(); }
      case "readString" -> { return readString(); }
      case "readBlob" -> { return readBytes(); }
      case "createStringArrayList", "readStringList" -> {
        int count = readInt();
        if (count < 0) { if (first != null) vm.call(first, "clear", "()V"); return null; }
        List<Object> all = new ArrayList<>();
        for (int i = 0; i < count; i++) all.add(readString());
        return deliver(vm, first, all);
      }
      case "readValue" -> { return readValue(vm, first); }
      case "readMap" -> readMap(vm, Objects.requireNonNull(first), a[1]);
      case "readHashMap" -> { Map<Object, Object> map = new java.util.HashMap<>(); return readMap(vm, map, first) ? map : null; }
      case "readArrayList" -> { return readList(vm, first); }
      case "readList" -> { List<Object> all = readList(vm, a[1]); if (all != null) for (Object v : all) add(vm, first, v); }
      case "readArray" -> { return readItems(vm, first); }
      case "readSparseArray" -> { return readSparse(vm, first); }
      case "readSparseBooleanArray", "readSize", "readSizeF", "readSerializable" -> { return Interpreter.boxed(readObject(vm)); }
      case "readStrongBinder" -> { return readBinder(vm); }
      case "readFileDescriptor" -> { return readDescriptor(vm); }
      case "createBinderArray", "createBinderArrayList" -> {
        int count = readInt();
        if (count < 0) return null;
        List<Object> all = new ArrayList<>();
        for (int i = 0; i < count; i++) all.add(readBinder(vm));
        return name.endsWith("List") ? all : array(vm, "[" + Binders.IBINDER, all);
      }
      case "createInterfaceArrayList" -> {
        int count = readInt();
        if (count < 0) return null;
        List<Object> all = new ArrayList<>();
        for (int i = 0; i < count; i++) all.add(vm.call(first, "apply", "(" + OBJ + ")" + OBJ, readBinder(vm)));
        return all;
      }
      case "createInterfaceArray" -> {
        int count = readInt();
        if (count < 0) return null;
        Object all = vm.call(first, "apply", "(I)" + OBJ, count);
        for (int i = 0; i < count; i++) Interpreter.arrayPut(vm, all, i, vm.call(a[1], "apply", "(" + OBJ + ")" + OBJ, readBinder(vm)));
        return all;
      }
      case "readParcelable" -> { return readParcelable(vm, first, a.length > 1 ? wanted(a[1]) : null); }
      case "readParcelableArray" -> { return readParcelables(vm, first, a.length > 1 && a[1] != null ? wanted(a[1]) : PARCELABLE); }
      case "readParcelableList" -> {
        int count = readInt();
        vm.call(first, "clear", "()V");
        for (int i = 0; i < count; i++) add(vm, first, readParcelable(vm, a[1], a.length > 2 ? wanted(a[2]) : null));
        return count < 0 ? null : first;
      }
      case "readParcelableCreator" -> { String type = readString(); return type == null ? null : required(vm, type, a.length > 1 ? wanted(a[1]) : null); }
      case "readTypedObject" -> { return readTyped(vm, (Obj) first); }
      case "createTypedArray" -> {
        int count = readInt();
        if (count < 0) return null;
        Object all = array(vm, (Obj) first, count);
        for (int i = 0; i < count; i++) Interpreter.arrayPut(vm, all, i, readTyped(vm, (Obj) first));
        return all;
      }
      case "readTypedArray" -> {
        if (readInt() != ((Object[]) first).length) throw bad("bad array lengths");
        for (int i = 0; i < ((Object[]) first).length; i++) Interpreter.arrayPut(vm, first, i, readTyped(vm, (Obj) a[1]));
      }
      case "createTypedArrayList", "readTypedList" -> {
        Obj creator = (Obj) (name.startsWith("create") ? first : a[1]);
        int count = readInt();
        List<Object> all = new ArrayList<>();
        for (int i = 0; i < count; i++) all.add(readTyped(vm, creator));
        return name.startsWith("create") ? count < 0 ? null : all : deliver(vm, first, all);
      }
      case "createTypedSparseArray" -> {
        int count = readInt();
        if (count < 0) return null;
        Obj sparse = vm.construct("Landroid/util/SparseArray;");
        for (int i = 0; i < count; i++) vm.call(sparse, "put", "(I" + OBJ + ")V", readInt(), readTyped(vm, (Obj) first));
        return sparse;
      }
      case "createTypedArrayMap" -> {
        int count = readInt();
        if (count < 0) return null;
        Obj map = vm.construct("Landroid/util/ArrayMap;");
        for (int i = 0; i < count; i++) vm.call(map, "put", "(" + OBJ + OBJ + ")" + OBJ, readString(), readTyped(vm, (Obj) first));
        return map;
      }
      case "readBundle" -> { return readBundle(vm, Extras.BUNDLE, first); }
      case "readPersistableBundle" -> { return readBundle(vm, Extras.PERSISTABLE, first); }
      case "readException" -> {
        if (args.isEmpty()) {
          int code = readInt();
          if (code == 0) return null;
          String message = readString();
          readInt();
          readException(vm, code, message);
        } else readException(vm, (int) first, (String) a[1]);
      }
      default -> { return Platform.MISSING; }
    }
    return null;
  }

  private static void add(Vm vm, Object list, Object value) { vm.call(list, "add", "(" + OBJ + ")Z", Interpreter.boxed(value)); }

  /** A new list, or the caller's own with its former content replaced. */
  private static Object deliver(Vm vm, Object into, List<Object> all) {
    if (into == null) return all;
    vm.call(into, "clear", "()V");
    for (Object value : all) add(vm, into, value);
    return null;
  }
}
