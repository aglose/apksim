package dev.apksim;

import java.lang.invoke.MethodHandle;
import java.lang.invoke.MethodHandles;
import java.lang.invoke.MethodType;
import java.lang.ref.ReferenceQueue;
import java.lang.ref.WeakReference;
import java.lang.reflect.Field;
import java.lang.reflect.Method;
import java.nio.Buffer;
import java.nio.ByteBuffer;
import java.nio.MappedByteBuffer;
import java.nio.ReadOnlyBufferException;
import java.util.Arrays;
import java.util.HashMap;

/**
 * Runtime helpers matching Android's {@code ByteBuffer.allocateDirect} backing-{@code byte[]} semantics on HotSpot.
 *
 * <p>On Android (ART's {@code core-oj}), {@link ByteBuffer#allocateDirect(int)} allocates a non-movable backing
 * {@code byte[]}, so {@code hasArray()} is {@code true} on writable buffers and their {@code slice()}/{@code duplicate()}
 * views, while read-only views throw {@link ReadOnlyBufferException} from {@code array()}/{@code arrayOffset()} and
 * {@code FileChannel.map} / JNI {@code NewDirectByteBuffer} buffers have {@code hasArray() == false} and throw
 * {@link UnsupportedOperationException}.
 *
 * <p>HotSpot direct buffers have no Java {@code byte[]}, so a lazy {@link WeakHashMap} mirror is created only for
 * {@code allocateDirect} roots whose {@code array()} is actually called. Read operations ({@code get*}, {@code slice},
 * {@code duplicate}, {@code asReadOnlyBuffer}, {@code put(ByteBuffer)}) check a single {@code volatile boolean} fast
 * path when no direct buffer has ever been mirrored.
 */
public final class ArtDirectBuffers {
  private static final long BYTE_ARRAY_BASE;
  private static final MethodHandle UNSAFE_COPY_TO_ARRAY;
  private static final MethodHandle UNSAFE_GET_BYTE;
  private static final MethodHandle UNSAFE_PUT_BYTE;
  private static final Class<?> DIRECT_BUFFER_CLASS;
  private static final MethodHandle DB_ADDRESS;
  private static final MethodHandle DB_ATTACHMENT;
  private static final MethodHandle DB_CLEANER;
  private static final Field MAPPED_FD_FIELD;

  private static final class Backing {
    final byte[] arr;
    final byte[] snap;

    Backing(byte[] arr, byte[] snap) {
      this.arr = arr;
      this.snap = snap;
    }
  }

  private static final ReferenceQueue<ByteBuffer> QUEUE = new ReferenceQueue<>();

  /** Identity-based weak key: ByteBuffer.hashCode/equals depend on position, limit and contents, so WeakHashMap cannot key on ByteBuffer directly. */
  private static final class WeakIdentityKey extends WeakReference<ByteBuffer> {
    final int hash;

    WeakIdentityKey(ByteBuffer referent, ReferenceQueue<ByteBuffer> queue) {
      super(referent, queue);
      this.hash = System.identityHashCode(referent);
    }

    @Override
    public int hashCode() {
      return hash;
    }

    @Override
    public boolean equals(Object o) {
      if (this == o) return true;
      if (!(o instanceof WeakIdentityKey other)) return false;
      ByteBuffer mine = get();
      return mine != null && mine == other.get();
    }
  }

  private static final HashMap<WeakIdentityKey, Backing> BACKING = new HashMap<>();
  private static volatile boolean anyBacked;

  private static void expungeStaleEntries() {
    for (Object ref; (ref = QUEUE.poll()) != null; ) BACKING.remove(ref);
  }

  static {
    try {
      Module baseModule = Object.class.getModule();
      Method opens = Module.class.getDeclaredMethod("implAddOpensToAllUnnamed", String.class);
      opens.setAccessible(true);
      opens.invoke(baseModule, "java.nio");
      opens.invoke(baseModule, "sun.nio.ch");
      opens.invoke(baseModule, "jdk.internal.misc");

      Class<?> unsafeClass = Class.forName("jdk.internal.misc.Unsafe");
      Object u = unsafeClass.getMethod("getUnsafe").invoke(null);
      MethodHandles.Lookup lk = MethodHandles.lookup();
      BYTE_ARRAY_BASE = (int) unsafeClass.getMethod("arrayBaseOffset", Class.class).invoke(u, byte[].class);
      UNSAFE_COPY_TO_ARRAY = lk.findVirtual(unsafeClass, "copyMemory",
          MethodType.methodType(void.class, Object.class, long.class, Object.class, long.class, long.class)).bindTo(u);
      UNSAFE_GET_BYTE = lk.findVirtual(unsafeClass, "getByte", MethodType.methodType(byte.class, long.class)).bindTo(u);
      UNSAFE_PUT_BYTE = lk.findVirtual(unsafeClass, "putByte", MethodType.methodType(void.class, long.class, byte.class)).bindTo(u);

      Class<?> db = Class.forName("sun.nio.ch.DirectBuffer");
      DIRECT_BUFFER_CLASS = db;
      Method mAddr = db.getMethod("address");
      mAddr.setAccessible(true);
      DB_ADDRESS = lk.unreflect(mAddr).asType(MethodType.methodType(long.class, Object.class));
      Method mAtt = db.getMethod("attachment");
      mAtt.setAccessible(true);
      DB_ATTACHMENT = lk.unreflect(mAtt).asType(MethodType.methodType(Object.class, Object.class));
      Method mCln = db.getMethod("cleaner");
      mCln.setAccessible(true);
      DB_CLEANER = lk.unreflect(mCln).asType(MethodType.methodType(Object.class, Object.class));
    } catch (Throwable t) {
      throw new ExceptionInInitializerError(t);
    }
    Field fdField = null;
    try {
      fdField = MappedByteBuffer.class.getDeclaredField("fd");
      fdField.setAccessible(true);
    } catch (Throwable ignored) {
    }
    MAPPED_FD_FIELD = fdField;
  }

  private ArtDirectBuffers() {}

  private static RuntimeException rethrowUnchecked(Throwable t) {
    if (t instanceof RuntimeException re) throw re;
    if (t instanceof Error err) throw err;
    throw new RuntimeException(t);
  }

  private static void copyNativeToByteArray(long addr, byte[] dst, long bytes) {
    try {
      UNSAFE_COPY_TO_ARRAY.invokeExact((Object) null, addr, (Object) dst, BYTE_ARRAY_BASE, bytes);
    } catch (Throwable t) {
      throw rethrowUnchecked(t);
    }
  }

  private static byte getNativeByte(long addr) {
    try {
      return (byte) UNSAFE_GET_BYTE.invokeExact(addr);
    } catch (Throwable t) {
      throw rethrowUnchecked(t);
    }
  }

  private static void putNativeByte(long addr, byte val) {
    try {
      UNSAFE_PUT_BYTE.invokeExact(addr, val);
    } catch (Throwable t) {
      throw rethrowUnchecked(t);
    }
  }

  private static long directAddress(Object db) {
    try {
      return (long) DB_ADDRESS.invokeExact(db);
    } catch (Throwable t) {
      throw rethrowUnchecked(t);
    }
  }

  private static Object directAttachment(Object db) {
    try {
      return DB_ATTACHMENT.invokeExact(db);
    } catch (Throwable t) {
      throw rethrowUnchecked(t);
    }
  }

  private static Object directCleaner(Object db) {
    try {
      return DB_CLEANER.invokeExact(db);
    } catch (Throwable t) {
      throw rethrowUnchecked(t);
    }
  }

  private static ByteBuffer allocatedDirectRoot(ByteBuffer bb) {
    if (!DIRECT_BUFFER_CLASS.isInstance(bb)) return null;
    Object cur = bb;
    int depth = 0;
    while (DIRECT_BUFFER_CLASS.isInstance(cur) && depth++ < 32) {
      Object att = directAttachment(cur);
      if (att == null) break;
      cur = att;
    }
    if (!DIRECT_BUFFER_CLASS.isInstance(cur) || !(cur instanceof MappedByteBuffer mbb)) return null;
    if (directCleaner(cur) == null) return null; // JNI NewDirectByteBuffer has no cleaner and no backing byte[] on Android.
    if (MAPPED_FD_FIELD != null) {
      try {
        if (MAPPED_FD_FIELD.get(mbb) != null) return null; // FileChannel.map has fd != null and no backing byte[] on Android.
      } catch (Throwable ignored) {
      }
    }
    return mbb;
  }

  private static byte[] syncOnArrayAccess(ByteBuffer root) {
    int cap = root.capacity();
    long addr = directAddress(root);
    synchronized (BACKING) {
      expungeStaleEntries();
      Backing b = BACKING.get(new WeakIdentityKey(root, null));
      if (b == null) {
        byte[] arr = new byte[cap];
        if (cap > 0) copyNativeToByteArray(addr, arr, cap);
        b = new Backing(arr, arr.clone());
        BACKING.put(new WeakIdentityKey(root, QUEUE), b);
        anyBacked = true;
        return arr;
      }
      if (cap > 0) {
        if (Arrays.mismatch(b.arr, b.snap) < 0) {
          copyNativeToByteArray(addr, b.arr, cap);
          System.arraycopy(b.arr, 0, b.snap, 0, cap);
        } else {
          for (int i = 0; i < cap; i++) {
            byte mem = getNativeByte(addr + i);
            if (mem != b.snap[i]) {
              b.arr[i] = mem;
              b.snap[i] = mem;
            } else if (b.arr[i] != b.snap[i]) {
              putNativeByte(addr + i, b.arr[i]);
              b.snap[i] = b.arr[i];
            }
          }
        }
      }
      return b.arr;
    }
  }

  private static void flushJavaArrayMutations(ByteBuffer bb) {
    if (!anyBacked || bb == null || !bb.isDirect()) return;
    ByteBuffer root = allocatedDirectRoot(bb);
    if (root == null) return;
    int cap = root.capacity();
    if (cap <= 0) return;
    long addr = directAddress(root);
    synchronized (BACKING) {
      expungeStaleEntries();
      Backing b = BACKING.get(new WeakIdentityKey(root, null));
      if (b == null) return;
      int first = Arrays.mismatch(b.arr, b.snap);
      if (first < 0) return;
      for (int i = first; i < cap; i++) {
        if (b.arr[i] != b.snap[i]) {
          putNativeByte(addr + i, b.arr[i]);
          b.snap[i] = b.arr[i];
        }
      }
    }
  }

  public static boolean hasArray(Buffer buf) {
    if (!buf.isDirect() || !(buf instanceof ByteBuffer bb)) return buf.hasArray();
    if (bb.isReadOnly()) return false;
    return allocatedDirectRoot(bb) != null;
  }

  public static int arrayOffset(Buffer buf) {
    if (!buf.isDirect() || !(buf instanceof ByteBuffer bb)) return buf.arrayOffset();
    ByteBuffer root = allocatedDirectRoot(bb);
    if (root == null) throw new UnsupportedOperationException();
    if (bb.isReadOnly()) throw new ReadOnlyBufferException();
    return (int) (directAddress(bb) - directAddress(root));
  }

  public static byte[] array(ByteBuffer bb) {
    if (!bb.isDirect()) return bb.array();
    ByteBuffer root = allocatedDirectRoot(bb);
    if (root == null) throw new UnsupportedOperationException();
    if (bb.isReadOnly()) throw new ReadOnlyBufferException();
    return syncOnArrayAccess(root);
  }

  public static Object bufferArray(Buffer buf) {
    if (buf instanceof ByteBuffer bb) return array(bb);
    return buf.array();
  }

  public static byte get(ByteBuffer bb) {
    if (anyBacked) flushJavaArrayMutations(bb);
    return bb.get();
  }

  public static byte get(ByteBuffer bb, int index) {
    if (anyBacked) flushJavaArrayMutations(bb);
    return bb.get(index);
  }

  public static ByteBuffer get(ByteBuffer bb, byte[] dst) {
    if (anyBacked) flushJavaArrayMutations(bb);
    return bb.get(dst);
  }

  public static ByteBuffer get(ByteBuffer bb, byte[] dst, int offset, int length) {
    if (anyBacked) flushJavaArrayMutations(bb);
    return bb.get(dst, offset, length);
  }

  public static ByteBuffer get(ByteBuffer bb, int index, byte[] dst) {
    if (anyBacked) flushJavaArrayMutations(bb);
    return bb.get(index, dst);
  }

  public static ByteBuffer get(ByteBuffer bb, int index, byte[] dst, int offset, int length) {
    if (anyBacked) flushJavaArrayMutations(bb);
    return bb.get(index, dst, offset, length);
  }

  public static short getShort(ByteBuffer bb) {
    if (anyBacked) flushJavaArrayMutations(bb);
    return bb.getShort();
  }

  public static short getShort(ByteBuffer bb, int index) {
    if (anyBacked) flushJavaArrayMutations(bb);
    return bb.getShort(index);
  }

  public static char getChar(ByteBuffer bb) {
    if (anyBacked) flushJavaArrayMutations(bb);
    return bb.getChar();
  }

  public static char getChar(ByteBuffer bb, int index) {
    if (anyBacked) flushJavaArrayMutations(bb);
    return bb.getChar(index);
  }

  public static int getInt(ByteBuffer bb) {
    if (anyBacked) flushJavaArrayMutations(bb);
    return bb.getInt();
  }

  public static int getInt(ByteBuffer bb, int index) {
    if (anyBacked) flushJavaArrayMutations(bb);
    return bb.getInt(index);
  }

  public static long getLong(ByteBuffer bb) {
    if (anyBacked) flushJavaArrayMutations(bb);
    return bb.getLong();
  }

  public static long getLong(ByteBuffer bb, int index) {
    if (anyBacked) flushJavaArrayMutations(bb);
    return bb.getLong(index);
  }

  public static float getFloat(ByteBuffer bb) {
    if (anyBacked) flushJavaArrayMutations(bb);
    return bb.getFloat();
  }

  public static float getFloat(ByteBuffer bb, int index) {
    if (anyBacked) flushJavaArrayMutations(bb);
    return bb.getFloat(index);
  }

  public static double getDouble(ByteBuffer bb) {
    if (anyBacked) flushJavaArrayMutations(bb);
    return bb.getDouble();
  }

  public static double getDouble(ByteBuffer bb, int index) {
    if (anyBacked) flushJavaArrayMutations(bb);
    return bb.getDouble(index);
  }

  public static ByteBuffer put(ByteBuffer dst, ByteBuffer src) {
    if (anyBacked) flushJavaArrayMutations(src);
    return dst.put(src);
  }

  public static ByteBuffer put(ByteBuffer dst, int index, ByteBuffer src, int offset, int length) {
    if (anyBacked) flushJavaArrayMutations(src);
    return dst.put(index, src, offset, length);
  }

  public static ByteBuffer slice(ByteBuffer bb) {
    if (anyBacked) flushJavaArrayMutations(bb);
    return bb.slice();
  }

  public static ByteBuffer slice(ByteBuffer bb, int index, int length) {
    if (anyBacked) flushJavaArrayMutations(bb);
    return bb.slice(index, length);
  }

  public static ByteBuffer duplicate(ByteBuffer bb) {
    if (anyBacked) flushJavaArrayMutations(bb);
    return bb.duplicate();
  }

  public static ByteBuffer asReadOnlyBuffer(ByteBuffer bb) {
    if (anyBacked) flushJavaArrayMutations(bb);
    return bb.asReadOnlyBuffer();
  }
}
