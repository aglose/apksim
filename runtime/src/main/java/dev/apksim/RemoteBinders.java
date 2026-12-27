package dev.apksim;

import android.os.IBinder;
import android.os.IInterface;
import android.os.Parcel;
import android.os.RemoteException;
import java.io.BufferedInputStream;
import java.io.BufferedOutputStream;
import java.io.ByteArrayInputStream;
import java.io.ByteArrayOutputStream;
import java.io.DataInputStream;
import java.io.DataOutputStream;
import java.io.EOFException;
import java.io.FileDescriptor;
import java.io.IOException;
import java.io.ObjectInputStream;
import java.io.ObjectOutputStream;
import java.io.Serializable;
import java.lang.reflect.Array;
import java.lang.reflect.Constructor;
import java.lang.reflect.Field;
import java.lang.reflect.Method;
import java.net.InetAddress;
import java.net.ServerSocket;
import java.net.Socket;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.IdentityHashMap;
import java.util.List;
import java.util.Map;
import java.util.concurrent.CompletableFuture;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.ExecutionException;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.atomic.AtomicInteger;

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
 * Serializable value is read with a filter that admits only JDK value classes.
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
  private static final int TX = 1, REPLY = 2;
  private static final int OK = 0, FAILED = 1, NO_HANDLE = 2, EXCEPTION = 3;
  /** The largest frame read: past it the connection is closed (a stray client's bytes, not a transaction). */
  private static final int MAX_FRAME = 16 << 20;
  private static final long KEY = new java.security.SecureRandom().nextLong();
  private static final java.io.ObjectInputFilter VALUES = java.io.ObjectInputFilter.Config.createFilter(
      "maxdepth=20;maxrefs=100000;maxbytes=" + MAX_FRAME + ";java.lang.*;java.util.*;java.math.*;java.time.*;!*");

  private static ServerSocket server;
  private static final Map<Integer, IBinder> exported = new ConcurrentHashMap<>();
  private static final Map<IBinder, Integer> handles = new IdentityHashMap<>();
  private static final AtomicInteger nextHandle = new AtomicInteger(1);
  /** Connections by the endpoint port they reach (made here to call out). */
  private static final Map<Integer, Conn> out = new ConcurrentHashMap<>();
  /** Proxies by endpoint and handle: the same remote binder is the same proxy, as with BinderProxy. */
  private static final Map<Long, Proxy> proxies = new HashMap<>();
  private static final ExecutorService pool = Executors.newCachedThreadPool(r -> {
    Thread t = new Thread(r, "apksim-binder");
    t.setDaemon(true);
    return t;
  });

  private RemoteBinders() {}

  /** This instance's endpoint port, starting it if needed. */
  static synchronized int port() throws IOException {
    if (server == null) {
      server = new ServerSocket(0, 50, InetAddress.getLoopbackAddress());
      ServerSocket s = server;
      Thread t = new Thread(() -> {
        while (true) {
          try {
            Socket c = s.accept();
            pool.execute(() -> admit(c));
          } catch (IOException e) {
            return;
          }
        }
      }, "apksim-binder-accept");
      t.setDaemon(true);
      t.start();
    }
    return server.getLocalPort();
  }

  /** This instance's endpoint as other instances reach it: "PORT:KEY". */
  static String endpoint() throws IOException {
    return port() + ":" + Long.toHexString(KEY);
  }

  /** A connection from another instance, once it has sent this endpoint's key; any other is closed. */
  private static void admit(Socket c) {
    try {
      c.setSoTimeout(5000);
      DataInputStream in = new DataInputStream(c.getInputStream());
      long key = in.readLong();
      if (!java.security.MessageDigest.isEqual(longBytes(key), longBytes(KEY))) throw new IOException("wrong key");
      Caller who = Caller.read(in);
      c.setSoTimeout(0);
      Conn conn = new Conn(c, -1, 0);
      conn.peer = who;
      conn.start();
    } catch (IOException e) {
      try {
        c.close();
      } catch (IOException ignored) {
        // Closed.
      }
    }
  }

  private static byte[] longBytes(long v) {
    return java.nio.ByteBuffer.allocate(8).putLong(v).array();
  }

  /** The handle another instance reaches a local binder by. */
  static int export(IBinder b) throws IOException {
    port();
    synchronized (handles) {
      Integer h = handles.get(b);
      if (h != null) return h;
      int n = nextHandle.getAndIncrement();
      handles.put(b, n);
      exported.put(n, b);
      return n;
    }
  }

  /** The binder another instance exported as HANDLE from its ENDPOINT ("PORT:KEY", from {@link #endpoint}). */
  static IBinder get(String endpoint, int handle) throws IOException {
    int colon = endpoint.indexOf(':');
    if (colon < 0) throw new IOException("not a binder endpoint: " + endpoint);
    return get(Integer.parseInt(endpoint.substring(0, colon)), Long.parseUnsignedLong(endpoint.substring(colon + 1), 16), handle);
  }

  private static IBinder get(int port, long key, int handle) throws IOException {
    if (port == port() && key == KEY) {
      IBinder b = exported.get(handle);
      if (b != null) return b;
    }
    synchronized (proxies) {
      return proxies.computeIfAbsent(((long) port << 32) | (handle & 0xffffffffL), k -> new Proxy(port, key, handle));
    }
  }

  private static Conn connect(int port, long key) throws IOException {
    Conn c = out.get(port);
    if (c != null && !c.closed) return c;
    synchronized (out) {
      c = out.get(port);
      if (c != null && !c.closed) return c;
      Socket s = new Socket(InetAddress.getLoopbackAddress(), port);
      c = new Conn(s, port, key);
      out.put(port, c);
      c.start();
      return c;
    }
  }

  // ---------------------------------------------------------------- a connection

  /** One connection: calls and replies in both directions, framed; one reader thread. */
  private static final class Conn {
    final Socket socket;
    final int port;  // the endpoint it reaches, or -1 for one accepted here
    final DataOutputStream os;
    final DataInputStream is;
    final Map<Integer, CompletableFuture<Object[]>> waiting = new ConcurrentHashMap<>();
    final AtomicInteger nextTx = new AtomicInteger(1);
    /** One-way calls run one at a time, in the order they came, as a device runs them per binder node. */
    final ExecutorService oneway = Executors.newSingleThreadExecutor(r -> {
      Thread t = new Thread(r, "apksim-binder-oneway");
      t.setDaemon(true);
      return t;
    });
    volatile boolean closed;
    /** Who is at the other end: their calls run with this identity. */
    volatile Caller peer;

    /** KEY: the endpoint's key, sent first on a connection made here (0 for one accepted here, already admitted). */
    Conn(Socket s, int port, long key) throws IOException {
      this.socket = s;
      this.port = port;
      s.setTcpNoDelay(true);
      os = new DataOutputStream(new BufferedOutputStream(s.getOutputStream(), 1 << 16));
      is = new DataInputStream(new BufferedInputStream(s.getInputStream(), 1 << 16));
      // A connection made here opens with the key and who this is; one accepted here answers with who this is (the
      // other side reads it before anything else, in read).
      if (port >= 0) os.writeLong(key);
      Caller.SELF.write(os);
      os.flush();
    }

    void start() {
      Thread t = new Thread(this::read, "apksim-binder-reader");
      t.setDaemon(true);
      t.start();
    }

    void send(int type, int tx, int a, int b, int c, byte[] payload) throws IOException {
      synchronized (os) {
        os.writeByte(type);
        os.writeInt(tx);
        os.writeInt(a);
        os.writeInt(b);
        os.writeInt(c);
        os.writeInt(payload.length);
        os.write(payload);
        os.flush();
      }
    }

    private void read() {
      try {
        if (peer == null) peer = Caller.read(is);
        while (true) {
          int type = is.readByte();
          int tx = is.readInt(), a = is.readInt(), b = is.readInt(), c = is.readInt();
          int length = is.readInt();
          if (length < 0 || length > MAX_FRAME) throw new IOException("a frame of " + length + " bytes");
          byte[] payload = new byte[length];
          is.readFully(payload);
          if (type == REPLY) {
            CompletableFuture<Object[]> f = waiting.remove(tx);
            if (f != null) f.complete(new Object[] {a, payload});
          } else {
            int handle = a, code = b, flags = c;
            Runnable call = () -> serve(tx, handle, code, flags, payload);
            if ((flags & IBinder.FLAG_ONEWAY) != 0) oneway.execute(call);
            else pool.execute(call);
          }
        }
      } catch (IOException | RuntimeException | OutOfMemoryError e) {
        close();  // (a waiting call is then told its other side is gone, not left waiting)
      }
    }

    private void serve(int tx, int handle, int code, int flags, byte[] payload) {
      boolean oneWay = (flags & IBinder.FLAG_ONEWAY) != 0;
      IBinder b = exported.get(handle);
      int status;
      byte[] answer = new byte[0];
      if (b == null) {
        status = NO_HANDLE;
      } else {
        Parcel data = Parcel.obtain(), reply = oneWay ? null : Parcel.obtain();
        try {
          decode(payload, data);
          // The caller's identity for the call, as the binder driver sets it (Binder.getCallingUid/Pid).
          Caller who = peer;
          org.robolectric.shadows.ShadowBinder.CallingIdentity before = who == null ? null
              : org.robolectric.shadows.ShadowBinder.setCallingIdentityForCurrentThread(who.identity());
          try {
            status = b.transact(code, data, reply, flags) ? OK : FAILED;
          } finally {
            if (who != null) org.robolectric.shadows.ShadowBinder.setCallingIdentityForCurrentThread(before);
          }
          if (reply != null) answer = encode(reply);
        } catch (Throwable e) {
          // ShadowBinder already writes an app's exception into the reply, as a device does. What escapes is a
          // RemoteException of the service's own (a dead callback) or a Parcel this cannot carry: logged here, and the
          // caller gets a RemoteException rather than an empty reply read as zeros.
          System.err.println("[apksim] binder call " + code + " to handle " + handle + " threw: " + e);
          status = EXCEPTION;
        } finally {
          data.recycle();
          if (reply != null) reply.recycle();
        }
      }
      if (oneWay) return;
      try {
        send(REPLY, tx, status, 0, 0, answer);
      } catch (IOException e) {
        close();
      }
    }

    /** A call out: its reply, or a dead connection. */
    boolean call(int handle, int code, Parcel data, Parcel reply, int flags) throws RemoteException {
      byte[] payload = encode(data);
      boolean oneWay = (flags & IBinder.FLAG_ONEWAY) != 0;
      int tx = nextTx.getAndIncrement();
      CompletableFuture<Object[]> f = oneWay ? null : new CompletableFuture<>();
      if (f != null) waiting.put(tx, f);
      try {
        if (closed) throw new IOException("closed");
        send(TX, tx, handle, code, flags, payload);
      } catch (IOException e) {
        waiting.remove(tx);
        close();
        throw new android.os.DeadObjectException("the app at binder port " + port + " is gone");
      }
      if (f == null) return true;
      Object[] r;
      try {
        r = f.get();
      } catch (InterruptedException e) {
        Thread.currentThread().interrupt();
        throw new android.os.DeadObjectException("interrupted waiting for a binder reply");
      } catch (ExecutionException e) {
        throw new android.os.DeadObjectException("the app at binder port " + port + " is gone");
      }
      int status = (Integer) r[0];
      if (status == NO_HANDLE) throw new android.os.DeadObjectException("binder handle " + handle + " is gone");
      if (status == EXCEPTION) throw new RemoteException("the call " + code + " failed in the app at binder port " + port);
      if (reply != null && ((byte[]) r[1]).length > 0) decode((byte[]) r[1], reply);
      return status == OK;
    }

    void close() {
      if (closed) return;
      closed = true;
      try {
        socket.close();
      } catch (IOException ignored) {
        // Already closed.
      }
      oneway.shutdown();
      for (CompletableFuture<Object[]> f : waiting.values()) f.completeExceptionally(new EOFException());
      waiting.clear();
      if (port >= 0) {
        out.remove(port, this);
        died(port);
      }
    }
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

  /** One side of a connection: its uid, pid and package. */
  record Caller(int uid, int pid, String pkg) {
    static final Caller SELF = new Caller(android.os.Process.myUid(), android.os.Process.myPid(), ownPackage());

    private static String ownPackage() {
      try {
        return org.robolectric.RuntimeEnvironment.getApplication().getPackageName();
      } catch (RuntimeException e) {
        String p = System.getProperty("apksim.package");
        return p == null ? "" : p;
      }
    }

    void write(DataOutputStream o) throws IOException {
      o.writeInt(uid);
      o.writeInt(pid);
      o.writeUTF(pkg);
    }

    static Caller read(DataInputStream in) throws IOException {
      Caller c = new Caller(in.readInt(), in.readInt(), in.readUTF());
      known(c);
      return c;
    }

    org.robolectric.shadows.ShadowBinder.CallingIdentity identity() {
      return org.robolectric.shadows.ShadowBinder.CallingIdentity.newBuilder().setUid(uid).setPid(pid)
          .setUserHandle(android.os.UserHandle.getUserHandleForUid(uid)).build();
    }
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
        return connect(port, key).call(handle, code, data, reply, flags);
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
        connect(port, key);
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
        connect(port, key);  // a connection to watch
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
        pool.execute(() -> {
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
        o.writeInt(port());
        o.writeLong(KEY);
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
        Object v = kind == T_GAP ? new byte[n] : read(in);
        writeItem.invoke(buf, newItem.newInstance(n, v));
      }
      p.setDataPosition(0);
    } catch (IOException | ReflectiveOperationException e) {
      throw new IllegalStateException("cannot read a Parcel from another app: " + e, e);
    }
  }

  private static Object read(DataInputStream in) throws IOException {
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
        return RemoteFds.open(in.readUTF(), in.readUTF(), in.readLong());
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
