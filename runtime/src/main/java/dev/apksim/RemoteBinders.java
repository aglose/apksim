package dev.apksim;

import android.os.IBinder;
import android.os.IInterface;
import android.os.Parcel;
import android.os.RemoteException;
import dev.apksim.BinderLink.Caller;
import java.io.ByteArrayInputStream;
import java.io.ByteArrayOutputStream;
import java.io.DataInputStream;
import java.io.DataOutputStream;
import java.io.FileDescriptor;
import java.io.IOException;
import java.io.ObjectInputStream;
import java.io.ObjectOutputStream;
import java.io.Serializable;
import java.lang.reflect.Array;
import java.lang.reflect.Constructor;
import java.lang.reflect.Field;
import java.lang.reflect.Method;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.concurrent.ConcurrentHashMap;

/**
 * Binder calls between instances (docs/multi-app.md phase 4): what the kernel's binder driver does between two
 * processes on a device, over a loopback TCP connection between two apksim instances.
 *
 * <p>Each instance that hands a binder to another app exports it from its endpoint (a server socket, started on first
 * use) under a handle; the other instance holds a {@link Proxy} for it, whose transact sends the call's Parcel and
 * waits for the reply's, as a BinderProxy does. Calls arrive on a pool of apksim-binder threads, as on a device's
 * binder threads, never on the main thread; one-way calls (FLAG_ONEWAY) do not wait, and run one at a time in order
 * for each connection. A binder inside a Parcel (a callback, writeStrongBinder) travels as a reference to the endpoint
 * that owns it: the side that receives it gets a proxy, or its own object back when the reference is its own, so
 * identity holds as it does with binder handles. When a connection ends, every proxy to that endpoint is dead:
 * transact throws DeadObjectException and death recipients (linkToDeath) are told.
 *
 * <p>An endpoint is open to anything on loopback, so a connection first sends the endpoint's key (64 random bits, made
 * at start and handed to other apps only through the system, with the port: "PORT:KEY"); a connection without it is
 * closed before anything is read from it. Frames are capped (binder's own limit is 1 MB a transaction), and a
 * Serializable value is read with a filter that admits only JDK value classes. The connections themselves are
 * {@link BinderLink}'s, which the ART engine uses too.
 *
 * <p>Each side of a connection says who it is first (its uid, pid and package), so a call served here runs with the
 * caller's identity, as a device's binder driver gives it: {@code Binder.getCallingUid()} and {@code getCallingPid()}
 * on the binder thread answer the other app's, and this app's PackageManager names the package behind that uid
 * ({@code getPackagesForUid}, {@code getNameForUid}). An app's uid is Robolectric's, a random one from 10000 to 19999
 * fixed when its process starts, as an app's is on a device (two apps with the same one would see each other as
 * themselves; one in ten thousand for two apps).
 *
 * <p>Robolectric's Parcel is a list of typed Java values, not bytes, and Parcel.marshall refuses binders; this walks
 * that list (ShadowParcel's ByteBuffer, by reflection: robolectric-overrides.md) and writes each value with a tag.
 * A ParcelFileDescriptor is an item {@link RemoteFds} marked with its file, which the other app opens again; a bare
 * file descriptor is not carried: ShadowParcel stores one as its int, so the other app gets a number that means
 * nothing in its process and reads null (ShadowSimParcel; docs/multi-app.md "Not done yet").
 */
final class RemoteBinders {
  private static final java.io.ObjectInputFilter VALUES = java.io.ObjectInputFilter.Config.createFilter(
      "maxdepth=20;maxrefs=100000;maxbytes=" + BinderLink.MAX_FRAME + ";java.lang.*;java.util.*;java.math.*;java.time.*;!*");

  private static final BinderLink<IBinder> link = new BinderLink<>(false) {
    @Override protected Caller self() { return Self.CALLER; }
    @Override protected void met(Caller c) { known(c); }
    @Override protected void died(int port) { RemoteBinders.died(port); }
    @Override protected Answer serve(IBinder b, int handle, int code, int flags, byte[] payload, Caller who) {
      return RemoteBinders.serve(b, handle, code, flags, payload, who);
    }
  };
  /** Proxies by endpoint and handle: the same remote binder is the same proxy, as with BinderProxy. */
  private static final Map<Long, Proxy> proxies = new HashMap<>();

  private RemoteBinders() {}

  /** This instance's endpoint as other instances reach it: "PORT:KEY". */
  static String endpoint() throws IOException {
    return link.endpoint();
  }

  /** The handle another instance reaches a local binder by. */
  static int export(IBinder b) throws IOException {
    return link.export(b);
  }

  /** The binder another instance exported as HANDLE from its ENDPOINT ("PORT:KEY", from {@link #endpoint}). */
  static IBinder get(String endpoint, int handle) throws IOException {
    int colon = endpoint.indexOf(':');
    if (colon < 0) throw new IOException("not a binder endpoint: " + endpoint);
    return get(Integer.parseInt(endpoint.substring(0, colon)), Long.parseUnsignedLong(endpoint.substring(colon + 1), 16), handle);
  }

  private static IBinder get(int port, long key, int handle) throws IOException {
    IBinder own = link.own(port, key, handle);
    if (own != null) return own;
    synchronized (proxies) {
      return proxies.computeIfAbsent(((long) port << 32) | (handle & 0xffffffffL), k -> new Proxy(port, key, handle));
    }
  }

  // ---------------------------------------------------------------- calls

  private static BinderLink.Answer serve(IBinder b, int handle, int code, int flags, byte[] payload, Caller who) {
    Parcel data = Parcel.obtain(), reply = (flags & IBinder.FLAG_ONEWAY) != 0 ? null : Parcel.obtain();
    try {
      decode(payload, data);
      int status;
      // The caller's identity for the call, as the binder driver sets it (Binder.getCallingUid/Pid).
      org.robolectric.shadows.ShadowBinder.CallingIdentity before = who == null ? null
          : org.robolectric.shadows.ShadowBinder.setCallingIdentityForCurrentThread(identity(who));
      try {
        status = b.transact(code, data, reply, flags) ? BinderLink.OK : BinderLink.FAILED;
      } finally {
        if (who != null) org.robolectric.shadows.ShadowBinder.setCallingIdentityForCurrentThread(before);
      }
      return new BinderLink.Answer(status, reply == null ? null : encode(reply));
    } catch (Throwable e) {
      // ShadowBinder already writes an app's exception into the reply, as a device does. What escapes is a
      // RemoteException of the service's own (a dead callback) or a Parcel this cannot carry: logged here, and the
      // caller gets a RemoteException rather than an empty reply read as zeros.
      System.err.println("[apksim] binder call " + code + " to handle " + handle + " threw: " + e);
      return new BinderLink.Answer(BinderLink.EXCEPTION, null);
    } finally {
      data.recycle();
      if (reply != null) reply.recycle();
    }
  }

  /** A call out: its reply, or a dead connection. */
  private static boolean call(Proxy to, int code, Parcel data, Parcel reply, int flags) throws RemoteException, IOException {
    link.connect(to.port, to.key);  // (an endpoint that cannot be reached is the caller's IOException)
    byte[] payload = encode(data);
    BinderLink.Answer r;
    try {
      r = link.call(to.port, to.key, to.handle, code, flags, payload);
    } catch (InterruptedException e) {
      Thread.currentThread().interrupt();
      throw new android.os.DeadObjectException("interrupted waiting for a binder reply");
    } catch (IOException e) {
      throw new android.os.DeadObjectException("the app at binder port " + to.port + " is gone");
    }
    if ((flags & IBinder.FLAG_ONEWAY) != 0) return true;
    if (r.status() == BinderLink.NO_HANDLE) throw new android.os.DeadObjectException("binder handle " + to.handle + " is gone");
    if (r.status() == BinderLink.EXCEPTION) throw new RemoteException("the call " + code + " failed in the app at binder port " + to.port);
    if (reply != null && r.data().length > 0) decode(r.data(), reply);
    return r.status() == BinderLink.OK;
  }

  /** Every proxy to the endpoint at PORT is dead: their death recipients are told, on a binder thread. */
  private static void died(int port) {
    List<Proxy> dead = new ArrayList<>();
    synchronized (proxies) {
      for (Proxy p : proxies.values()) if (p.port == port) dead.add(p);
      proxies.values().removeAll(dead);
    }
    for (Proxy p : dead) p.die();
  }

  // ---------------------------------------------------------------- who is calling

  /** This app, made as the first connection is. */
  private static final class Self {
    static final Caller CALLER = new Caller(android.os.Process.myUid(), android.os.Process.myPid(), ownPackage());

    private static String ownPackage() {
      try {
        return org.robolectric.RuntimeEnvironment.getApplication().getPackageName();
      } catch (RuntimeException e) {
        String p = System.getProperty("apksim.package");
        return p == null ? "" : p;
      }
    }
  }

  private static org.robolectric.shadows.ShadowBinder.CallingIdentity identity(Caller c) {
    return org.robolectric.shadows.ShadowBinder.CallingIdentity.newBuilder().setUid(c.uid()).setPid(c.pid())
        .setUserHandle(android.os.UserHandle.getUserHandleForUid(c.uid())).build();
  }

  /** Callers met so far, by uid: whose package a calling uid is (RemoteProviders' grants, PackageManager). */
  private static final Map<Integer, Caller> callers = new ConcurrentHashMap<>();

  /** The package of a uid that has called or been called here, or null. */
  static String packageOf(int uid) {
    Caller c = callers.get(uid);
    return c == null ? null : c.pkg();
  }

  /** Records another app's uid, and tells this app's PackageManager whose it is (getPackagesForUid, getNameForUid). */
  private static void known(Caller c) {
    if (c.pkg().isEmpty() || c.uid() == android.os.Process.myUid() || callers.putIfAbsent(c.uid(), c) != null) return;
    try {
      var pm = org.robolectric.Shadows.shadowOf(org.robolectric.RuntimeEnvironment.getApplication().getPackageManager());
      pm.setPackagesForUid(c.uid(), c.pkg());
      pm.setNameForUid(c.uid(), c.pkg());
    } catch (RuntimeException e) {
      // No PackageManager to tell (a check without an app): the uid is still known here.
    }
  }

  // ---------------------------------------------------------------- a proxy

  /** A binder in another instance (BinderProxy). */
  static final class Proxy implements IBinder {
    final int port, handle;
    final long key;
    private final List<DeathRecipient> recipients = new ArrayList<>();
    private volatile boolean dead;

    Proxy(int port, long key, int handle) {
      this.port = port;
      this.key = key;
      this.handle = handle;
    }

    @Override
    public boolean transact(int code, Parcel data, Parcel reply, int flags) throws RemoteException {
      if (dead) throw new android.os.DeadObjectException();
      try {
        return call(this, code, data, reply, flags);
      } catch (IOException e) {
        die();
        throw new android.os.DeadObjectException("the app at binder port " + port + " is gone");
      }
    }

    @Override
    public String getInterfaceDescriptor() throws RemoteException {
      Parcel data = Parcel.obtain(), reply = Parcel.obtain();
      try {
        transact(INTERFACE_TRANSACTION, data, reply, 0);
        return reply.readString();
      } finally {
        data.recycle();
        reply.recycle();
      }
    }

    @Override
    public boolean pingBinder() {
      if (dead) return false;
      try {
        link.connect(port, key);
        return true;
      } catch (IOException e) {
        return false;
      }
    }

    @Override
    public boolean isBinderAlive() {
      return !dead;
    }

    @Override
    public IInterface queryLocalInterface(String descriptor) {
      return null;  // never local: AIDL's asInterface then makes its Proxy over this
    }

    @Override
    public void dump(FileDescriptor fd, String[] args) {}

    @Override
    public void dumpAsync(FileDescriptor fd, String[] args) {}

    @Override
    public void shellCommand(FileDescriptor in, FileDescriptor out, FileDescriptor err, String[] args,
        android.os.ShellCallback callback, android.os.ResultReceiver result) {}

    @Override
    public void linkToDeath(DeathRecipient recipient, int flags) throws RemoteException {
      if (dead) throw new android.os.DeadObjectException();
      try {
        link.connect(port, key);  // a connection to watch
      } catch (IOException e) {
        throw new android.os.DeadObjectException();
      }
      synchronized (recipients) {
        recipients.add(recipient);
      }
      if (dead) {  // died meanwhile: die() may have taken the list before the add
        synchronized (recipients) {
          recipients.remove(recipient);
        }
        throw new android.os.DeadObjectException();
      }
    }

    @Override
    public boolean unlinkToDeath(DeathRecipient recipient, int flags) {
      synchronized (recipients) {
        return recipients.remove(recipient);
      }
    }

    void die() {
      if (dead) return;
      dead = true;
      List<DeathRecipient> told;
      synchronized (recipients) {
        told = new ArrayList<>(recipients);
        recipients.clear();
      }
      for (DeathRecipient r : told) {
        link.pool.execute(() -> {
          try {
            r.binderDied(this);
          } catch (Throwable e) {
            System.err.println("[apksim] binderDied threw: " + e);
          }
        });
      }
    }

    @Override
    public String toString() {
      return "BinderProxy{apksim port " + port + " handle " + handle + "}";
    }
  }

  // ---------------------------------------------------------------- Parcels

  private static final byte T_NULL = 0, T_INT = 1, T_LONG = 2, T_FLOAT = 3, T_DOUBLE = 4, T_STRING = 5, T_BYTES = 6,
      T_BINDER = 7, T_GAP = 8, T_OBJECT = 9, T_BOOL = 10, T_BYTE = 11, T_SHORT = 12, T_CHAR = 13,
      T_FILE = 14, T_INTS = 15;

  private static Field nativePtr, registry, data, dataSize, itemSize, itemValue;
  private static Method getNativeObject, writeItem;
  private static Constructor<?> newItem;

  private static synchronized void reflect() throws ReflectiveOperationException {
    if (writeItem != null) return;
    nativePtr = Parcel.class.getDeclaredField("mNativePtr");
    nativePtr.setAccessible(true);
    Class<?> shadow = Class.forName("org.robolectric.shadows.ShadowParcel", true, Parcel.class.getClassLoader());
    registry = shadow.getDeclaredField("NATIVE_BYTE_BUFFER_REGISTRY");
    registry.setAccessible(true);
    Class<?> buffer = Class.forName("org.robolectric.shadows.ShadowParcel$ByteBuffer", true, shadow.getClassLoader());
    Class<?> item = Class.forName("org.robolectric.shadows.ShadowParcel$ByteBuffer$FakeEncodedItem", true, shadow.getClassLoader());
    data = buffer.getDeclaredField("data");
    data.setAccessible(true);
    dataSize = buffer.getDeclaredField("dataSize");
    dataSize.setAccessible(true);
    itemSize = item.getDeclaredField("sizeBytes");
    itemSize.setAccessible(true);
    itemValue = item.getDeclaredField("value");
    itemValue.setAccessible(true);
    newItem = item.getDeclaredConstructor(int.class, Object.class);
    newItem.setAccessible(true);
    writeItem = buffer.getDeclaredMethod("writeItem", item);
    writeItem.setAccessible(true);
    Object reg = registry.get(null);
    getNativeObject = reg.getClass().getMethod("getNativeObject", long.class);
  }

  private static Object buffer(Parcel p) throws ReflectiveOperationException {
    reflect();
    return getNativeObject.invoke(registry.get(null), nativePtr.getLong(p));
  }

  /** A Parcel's whole contents as bytes, binders as references to their endpoints. */
  static byte[] encode(Parcel p) {
    try {
      Object buf = buffer(p);
      Object items = data.get(buf);
      int size = dataSize.getInt(buf);
      ByteArrayOutputStream bytes = new ByteArrayOutputStream();
      DataOutputStream o = new DataOutputStream(bytes);
      String refused = null;
      int pos = 0;
      while (pos < size) {
        Object it = Array.get(items, pos);
        if (it == null) {
          int n = 0;
          while (pos + n < size && Array.get(items, pos + n) == null) n++;
          o.writeByte(T_GAP);  // never written (setDataSize past the end): zeros, as ShadowParcel reads them
          o.writeInt(n);
          pos += n;
          continue;
        }
        int n = itemSize.getInt(it);
        int ints = 0;  // an int array's (a Bitmap's pixels): four bytes each, not an item each
        while (pos + 4 * ints < size && plainInt(Array.get(items, pos + 4 * ints))) ints++;
        if (ints > 8) {
          o.writeByte(T_INTS);
          o.writeInt(ints);
          for (int i = 0; i < ints; i++) o.writeInt((Integer) itemValue.get(Array.get(items, pos + 4 * i)));
          pos += 4 * ints;
          continue;
        }
        o.writeByte(T_OBJECT + 100);  // an item: its size, then its value
        o.writeInt(n);
        Object v = itemValue.get(it);
        RemoteFds.Ref file = RemoteFds.marked(it);
        if (file == null) {
          write(o, v);
        } else if (file.path() == null) {
          // A made-up transit id leaves an uncloseable ParcelFileDescriptor in the receiver.
          // Finish walking the Parcel so later descriptors' local duplicates are released too.
          refused = file == RemoteFds.NONE ? "a bare descriptor" : "a deleted or closed file";
          RemoteFds.sent(v);
        } else {  // a ParcelFileDescriptor: the other app opens the same file
          o.writeByte(T_FILE);
          o.writeUTF(file.path());
          o.writeUTF(file.mode());
          o.writeLong(file.position());
          RemoteFds.sent(v);
        }
        pos += Math.max(n, 1);
      }
      if (refused != null) throw new IllegalArgumentException("a ParcelFileDescriptor of " + refused + " cannot go to another app");
      o.flush();
      return bytes.toByteArray();
    } catch (IOException | ReflectiveOperationException e) {
      throw new IllegalStateException("cannot send this Parcel to another app: " + e, e);
    }
  }

  private static boolean plainInt(Object item) throws IllegalAccessException {
    return item != null && itemSize.getInt(item) == 4 && itemValue.get(item) instanceof Integer && RemoteFds.marked(item) == null;
  }

  private static void write(DataOutputStream o, Object v) throws IOException {
    if (v == null) o.writeByte(T_NULL);
    else if (v instanceof Integer i) {
      o.writeByte(T_INT);
      o.writeInt(i);
    } else if (v instanceof Long l) {
      o.writeByte(T_LONG);
      o.writeLong(l);
    } else if (v instanceof Float f) {
      o.writeByte(T_FLOAT);
      o.writeFloat(f);
    } else if (v instanceof Double d) {
      o.writeByte(T_DOUBLE);
      o.writeDouble(d);
    } else if (v instanceof Boolean z) {
      o.writeByte(T_BOOL);
      o.writeBoolean(z);
    } else if (v instanceof Byte b) {
      o.writeByte(T_BYTE);
      o.writeByte(b);
    } else if (v instanceof Short s) {
      o.writeByte(T_SHORT);
      o.writeShort(s);
    } else if (v instanceof Character c) {
      o.writeByte(T_CHAR);
      o.writeChar(c);
    } else if (v instanceof String s) {
      o.writeByte(T_STRING);
      byte[] b = s.getBytes(java.nio.charset.StandardCharsets.UTF_8);
      o.writeInt(b.length);
      o.write(b);
    } else if (v instanceof byte[] b) {
      o.writeByte(T_BYTES);
      o.writeInt(b.length);
      o.write(b);
    } else if (v instanceof IBinder b) {
      o.writeByte(T_BINDER);
      if (b instanceof Proxy p) {
        o.writeInt(p.port);
        o.writeLong(p.key);
        o.writeInt(p.handle);
      } else {
        o.writeInt(link.port());
        o.writeLong(link.key());
        o.writeInt(export(b));
      }
    } else if (v instanceof FileDescriptor) {
      throw new IllegalArgumentException("a bare file descriptor cannot go to another app (docs/multi-app.md)");
    } else if (v instanceof Serializable) {
      o.writeByte(T_OBJECT);
      ByteArrayOutputStream b = new ByteArrayOutputStream();
      try (ObjectOutputStream oos = new ObjectOutputStream(b)) {
        oos.writeObject(v);
      }
      o.writeInt(b.size());
      b.writeTo(o);
    } else {
      throw new IllegalArgumentException("a " + v.getClass().getName() + " in a Parcel cannot go to another app");
    }
  }

  /** Marks the item a ParcelFileDescriptor wrote at AT with its file ({@link RemoteFds}): a copy of the item, as items compare by identity. */
  static void mark(Parcel p, int at, RemoteFds.Ref ref) {
    try {
      Object buf = buffer(p);
      Object items = data.get(buf);
      if (at < 0 || at >= Array.getLength(items)) return;
      Object it = Array.get(items, at);
      if (it == null) return;
      Object copy = newItem.newInstance(itemSize.getInt(it), itemValue.get(it));
      for (int i = at; i < Array.getLength(items) && Array.get(items, i) == it; i++) Array.set(items, i, copy);  // every byte of it
      RemoteFds.mark(copy, ref);
    } catch (ReflectiveOperationException | RuntimeException e) {
      // Unmarked: it stays a number, which only this app can read.
    }
  }

  /** Fills an empty Parcel from bytes {@link #encode} wrote, its position at the start. */
  static void decode(byte[] bytes, Parcel p) {
    try {
      Object buf = buffer(p);
      DataInputStream in = new DataInputStream(new ByteArrayInputStream(bytes));
      while (in.available() > 0) {
        byte kind = in.readByte();
        int n = in.readInt();
        if (kind == T_INTS) {
          for (int i = 0; i < n; i++) writeItem.invoke(buf, newItem.newInstance(4, in.readInt()));
          continue;
        }
        Object v = kind == T_GAP ? new byte[n] : read(in, p);
        writeItem.invoke(buf, newItem.newInstance(n, v));
      }
      p.setDataPosition(0);
    } catch (IOException | ReflectiveOperationException e) {
      throw new IllegalStateException("cannot read a Parcel from another app: " + e, e);
    }
  }

  private static Object read(DataInputStream in, Parcel parcel) throws IOException {
    byte t = in.readByte();
    switch (t) {
      case T_NULL:
        return null;
      case T_INT:
        return in.readInt();
      case T_LONG:
        return in.readLong();
      case T_FLOAT:
        return in.readFloat();
      case T_DOUBLE:
        return in.readDouble();
      case T_BOOL:
        return in.readBoolean();
      case T_BYTE:
        return in.readByte();
      case T_SHORT:
        return in.readShort();
      case T_CHAR:
        return in.readChar();
      case T_STRING: {
        byte[] b = new byte[in.readInt()];
        in.readFully(b);
        return new String(b, java.nio.charset.StandardCharsets.UTF_8);
      }
      case T_BYTES: {
        byte[] b = new byte[in.readInt()];
        in.readFully(b);
        return b;
      }
      case T_FILE:
        int id = RemoteFds.open(in.readUTF(), in.readUTF(), in.readLong());
        ShadowSimParcel.holdTransit(parcel, parcel.dataPosition(), id);
        return id;
      case T_BINDER:
        return get(in.readInt(), in.readLong(), in.readInt());
      case T_OBJECT: {
        byte[] b = new byte[in.readInt()];
        in.readFully(b);
        try (ObjectInputStream ois = new ObjectInputStream(new ByteArrayInputStream(b))) {
          ois.setObjectInputFilter(VALUES);
          return ois.readObject();
        } catch (ClassNotFoundException e) {
          throw new IOException(e);
        }
      }
      default:
        throw new IOException("unknown Parcel value tag " + t);
    }
  }
}
