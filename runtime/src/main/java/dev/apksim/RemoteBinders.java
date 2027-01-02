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
import java.nio.file.Files;
import java.nio.file.Path;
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
 * closed before anything is read from it. Frames are capped (binder's own limit is 1 MB a transaction).
 * The connections themselves are {@link BinderLink}'s, which the ART engine uses too.
 *
 * <p>Each side of a connection says who it is first (its uid, pid and package), so a call served here runs with the
 * caller's identity, as a device's binder driver gives it: {@code Binder.getCallingUid()} and {@code getCallingPid()}
 * on the binder thread answer the other app's, and this app's PackageManager names the package behind that uid
 * ({@code getPackagesForUid}, {@code getNameForUid}). An app's uid is Robolectric's, a random one from 10000 to 19999
 * fixed when its process starts, as an app's is on a device (two apps with the same one would see each other as
 * themselves; one in ten thousand for two apps).
 *
 * <p>A Parcel goes as its bytes, then the binders and files in it with their places ({@link ParcelBuffer}).
 * A ParcelFileDescriptor is an int {@link RemoteFds} marked with its file, which the other app opens again (or, for
 * bare/unlinked descriptors when a {@link DescriptorTransport} has a channel for the peer, passes out-of-band); a bare
 * file descriptor is not carried, and the other app reads null (docs/multi-app.md "Not done yet").
 */
final class RemoteBinders {
  private static volatile DescriptorTransport descriptorTransport;

  /** Registers (or clears with null) the optional out-of-band file-descriptor transport. */
  static void setDescriptorTransport(DescriptorTransport transport) {
    descriptorTransport = transport;
  }

  private static final BinderLink<IBinder> link = new BinderLink<>(false) {
    @Override protected Caller self() { return Self.CALLER; }
    @Override protected void met(Caller c) { known(c); }
    @Override protected void died(int port) { RemoteBinders.died(port); }
    @Override protected Answer serve(IBinder b, int handle, int code, int flags, byte[] payload, Caller who) {
      return RemoteBinders.serve(b, handle, code, flags, payload, who, -1);
    }
    @Override protected Answer serve(IBinder b, int handle, int code, int flags, byte[] payload, Caller who, int peerPort) {
      return RemoteBinders.serve(b, handle, code, flags, payload, who, peerPort);
    }
    @Override protected Received received(byte[] payload, int peerPort, Caller peer) throws IOException {
      return RemoteBinders.receive(payload, peerPort, peer);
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

  private static BinderLink.Answer serve(IBinder b, int handle, int code, int flags, byte[] payload, Caller who, int peerPort) {
    Parcel data = Parcel.obtain(), reply = (flags & IBinder.FLAG_ONEWAY) != 0 ? null : Parcel.obtain();
    boolean replyOwnedByAnswer = false;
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
      if (reply == null) return new BinderLink.Answer(status, (byte[]) null);
      DescriptorTransport dt = descriptorTransport;
      if (dt != null && dt.hasChannel(peerPort, who)) {
        Parcel owned = reply;
        replyOwnedByAnswer = true;
        return new BinderLink.Answer(status, () -> encodeForWire(owned, peerPort, who, dt), owned::recycle);
      }
      return new BinderLink.Answer(status, encode(reply));
    } catch (Throwable e) {
      // ShadowBinder already writes an app's exception into the reply, as a device does. What escapes is a
      // RemoteException of the service's own (a dead callback) or a Parcel this cannot carry: logged here, and the
      // caller gets a RemoteException rather than an empty reply read as zeros.
      System.err.println("[apksim] binder call " + code + " to handle " + handle + " threw: " + e);
      return new BinderLink.Answer(BinderLink.EXCEPTION, (byte[]) null);
    } finally {
      data.recycle();
      if (reply != null && !replyOwnedByAnswer) reply.recycle();
    }
  }

  /** A call out: its reply, or a dead connection. */
  private static boolean call(Proxy to, int code, Parcel data, Parcel reply, int flags) throws RemoteException, IOException {
    link.connect(to.port, to.key);  // (an endpoint that cannot be reached is the caller's IOException)
    DescriptorTransport dt = descriptorTransport;
    BinderLink.Answer r;
    try {
      if (dt != null && dt.hasChannel(to.port, null)) {
        r = link.call(to.port, to.key, to.handle, code, flags, () -> encodeForWire(data, to.port, null, dt));
      } else {
        byte[] payload = encode(data);
        r = link.call(to.port, to.key, to.handle, code, flags, payload);
      }
    } catch (InterruptedException e) {
      Thread.currentThread().interrupt();
      throw new android.os.DeadObjectException("interrupted waiting for a binder reply");
    } catch (IOException e) {
      throw new android.os.DeadObjectException("the app at binder port " + to.port + " is gone");
    }
    boolean decoded = false;
    try {
      if ((flags & IBinder.FLAG_ONEWAY) != 0) return true;
      if (r.status() == BinderLink.NO_HANDLE) throw new android.os.DeadObjectException("binder handle " + to.handle + " is gone");
      if (r.status() == BinderLink.EXCEPTION) throw new RemoteException("the call " + code + " failed in the app at binder port " + to.port);
      if (reply != null && r.data().length > 0) {
        decoded = true;
        decode(r.data(), reply);
      }
      return r.status() == BinderLink.OK;
    } finally {
      if (!decoded) r.close();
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

  /**
   * What follows a Parcel's bytes, each at its place in them: a binder's endpoint, the file of a
   * ParcelFileDescriptor, a wire tag for a descriptor passed out-of-band ({@link DescriptorTransport}),
   * or (in-process only, after reader-thread receive) a local transit id.
   */
  private static final byte BINDER = 1, FILE = 2, PASSED_FD = 3, LOCAL_FD = 4;

  /** A Parcel's whole contents as bytes, binders as references to their endpoints. Never consults DescriptorTransport. */
  static byte[] encode(Parcel p) {
    try {
      return encodeForWire(p, -1, null, null);
    } catch (IOException e) {
      throw new IllegalStateException("cannot send this Parcel to another app: " + e, e);
    }
  }

  private record PendingFile(int at, String path, String mode, long position, int rawFd) {}

  /**
   * Encodes {@code p} for {@code (peerPort, peer)} using {@code dt} when non-null. Validates every
   * file descriptor entry before sending any out-of-band descriptor so a later refusal never leaves
   * a stray datagram on the channel, and releases transit duplicates only after all sends complete
   * so an {@code appendFrom}-duplicated descriptor stays open for every occurrence. Throws
   * {@link IOException} only if an out-of-band send fails or an error occurs after a descriptor was
   * already sent (so {@link BinderLink} closes the connection), and {@link IllegalArgumentException}
   * when a descriptor is refused before any send.
   */
  private static byte[] encodeForWire(Parcel p, int peerPort, Caller peer, DescriptorTransport dt) throws IOException {
    ParcelBuffer buf = ShadowSimParcel.buffer(p);
    boolean sentOutOfBand = false;
    try {
      boolean canPass = dt != null && dt.hasChannel(peerPort, peer);
      // Pass 1: validate every ParcelFileDescriptor entry before writing any out-of-band descriptor.
      List<PendingFile> pending = null;
      String refused = null;
      for (Map.Entry<Integer, ParcelBuffer.Sent> e : buf.files().entrySet()) {
        ParcelBuffer.Sent sent = e.getValue();
        RemoteFds.Ref file = sent.file;
        if (file == null) continue;  // no other apps here: only a number
        if (file.path() != null && (!canPass || Files.exists(Path.of(file.path())))) {
          if (pending == null) pending = new ArrayList<>();
          pending.add(new PendingFile(e.getKey(), file.path(), file.mode(), file.position(), -1));
        } else if (canPass && (file.path() != null || file == RemoteFds.NONE || file == RemoteFds.UNLINKED)) {
          int rawFd = RemoteFds.fdOfTransit(sent.id);
          if (rawFd < 0) {
            refused = "a deleted or closed file";
          } else {
            if (pending == null) pending = new ArrayList<>();
            pending.add(new PendingFile(e.getKey(), null, null, 0, rawFd));
          }
        } else {
          refused = file == RemoteFds.NONE ? "a bare descriptor" : "a deleted or closed file";
        }
      }
      if (refused != null) {
        throw new IllegalArgumentException("a ParcelFileDescriptor of " + refused + " cannot go to another app");
      }

      // Pass 2: serialize bytes, binders, and validated file descriptors.
      ByteArrayOutputStream bytes = new ByteArrayOutputStream();
      DataOutputStream o = new DataOutputStream(bytes);
      byte[] data = buf.bytes();
      o.writeInt(data.length);
      o.write(data);
      for (Map.Entry<Integer, Object> e : buf.objects().entrySet()) {
        if (!(e.getValue() instanceof IBinder b)) continue;  // a bare descriptor: the other app reads null
        o.writeByte(BINDER);
        o.writeInt(e.getKey());
        if (b instanceof Proxy proxy) {
          o.writeInt(proxy.port);
          o.writeLong(proxy.key);
          o.writeInt(proxy.handle);
        } else {
          o.writeInt(link.port());
          o.writeLong(link.key());
          o.writeInt(export(b));
        }
      }
      if (pending != null) {
        for (PendingFile pf : pending) {
          if (pf.path != null) {  // the other app opens the same file
            o.writeByte(FILE);
            o.writeInt(pf.at);
            o.writeUTF(pf.path);
            o.writeUTF(pf.mode);
            o.writeLong(pf.position);
          } else {
            int tag = dt.send(peerPort, peer, pf.rawFd);
            sentOutOfBand = true;
            o.writeByte(PASSED_FD);
            o.writeInt(pf.at);
            o.writeInt(tag);
          }
        }
      }
      o.flush();
      return bytes.toByteArray();
    } catch (IOException e) {
      throw e;
    } catch (Throwable e) {
      if (sentOutOfBand) throw new IOException("partial descriptor transfer", e);
      throw e;
    } finally {
      releaseTransitFiles(buf);
    }
  }

  private static void releaseTransitFiles(ParcelBuffer buf) {
    for (ParcelBuffer.Sent sent : buf.files().values()) {
      if (sent.file != null) RemoteFds.sent(sent.id);
    }
  }

  /**
   * Runs on the connection's single reader thread: drains any out-of-band descriptors in wire order
   * and rewrites their entries to local transit ids, returning a cleanup hook in case the frame is
   * discarded before {@link #decode} claims them.
   */
  private static BinderLink.Received receive(byte[] bytes, int peerPort, Caller peer) throws IOException {
    DescriptorTransport dt = descriptorTransport;
    if (dt == null || bytes.length == 0) return new BinderLink.Received(bytes, null);
    DataInputStream in = new DataInputStream(new ByteArrayInputStream(bytes));
    int size = in.readInt();
    if (size < 0 || size > in.available()) throw new IOException("a Parcel of " + size + " bytes in " + bytes.length);
    if (size == in.available()) return new BinderLink.Received(bytes, null);  // no trailing objects
    byte[] parcelData = in.readNBytes(size);
    ByteArrayOutputStream out = new ByteArrayOutputStream(bytes.length);
    DataOutputStream o = new DataOutputStream(out);
    o.writeInt(size);
    o.write(parcelData);
    List<Integer> receivedIds = null;
    try {
      while (in.available() > 0) {
        byte kind = in.readByte();
        int at = in.readInt();
        switch (kind) {
          case BINDER -> {
            o.writeByte(BINDER);
            o.writeInt(at);
            o.writeInt(in.readInt());
            o.writeLong(in.readLong());
            o.writeInt(in.readInt());
          }
          case FILE -> {
            o.writeByte(FILE);
            o.writeInt(at);
            o.writeUTF(in.readUTF());
            o.writeUTF(in.readUTF());
            o.writeLong(in.readLong());
          }
          case PASSED_FD -> {
            int tag = in.readInt();
            int rawFd = dt.receive(peerPort, peer, tag);
            int transitId = RemoteFds.adopt(rawFd);
            if (receivedIds == null) receivedIds = new ArrayList<>();
            receivedIds.add(transitId);
            o.writeByte(LOCAL_FD);
            o.writeInt(at);
            o.writeInt(transitId);
          }
          default -> throw new IOException("unknown Parcel object " + kind);
        }
      }
    } catch (Throwable e) {
      if (receivedIds != null) {
        for (int id : receivedIds) RemoteFds.sent(id);
      }
      throw e;
    }
    if (receivedIds == null) return new BinderLink.Received(bytes, null);
    List<Integer> toDiscard = receivedIds;
    return new BinderLink.Received(out.toByteArray(), () -> {
      for (int id : toDiscard) RemoteFds.sent(id);
    });
  }

  /** Fills a Parcel from bytes {@link #encode} wrote, its position at the start. */
  static void decode(byte[] bytes, Parcel p) {
    DataInputStream in = new DataInputStream(new ByteArrayInputStream(bytes));
    try {
      ParcelBuffer buf = ShadowSimParcel.buffer(p);
      int size = in.readInt();
      if (size < 0 || size > in.available()) throw new IOException("a Parcel of " + size + " bytes in " + bytes.length);
      buf.fill(in.readNBytes(size));
      while (in.available() > 0) {
        byte kind = in.readByte();
        int at = in.readInt();
        switch (kind) {
          case BINDER -> buf.placeBinder(at, get(in.readInt(), in.readLong(), in.readInt()));
          case FILE -> buf.placeFile(at, RemoteFds.open(in.readUTF(), in.readUTF(), in.readLong()));
          case LOCAL_FD -> {
            if (descriptorTransport == null) throw new IOException("unexpected local descriptor");
            buf.placeFile(at, in.readInt());
          }
          default -> throw new IOException("unknown Parcel object " + kind);
        }
      }
    } catch (IOException | RuntimeException e) {
      // Release any unclaimed LOCAL_FD transit ids remaining in the unread tail of this frame.
      try {
        drain:
        while (in.available() > 0) {
          byte kind = in.readByte();
          in.readInt();
          switch (kind) {
            case BINDER -> { in.readInt(); in.readLong(); in.readInt(); }
            case FILE -> { in.readUTF(); in.readUTF(); in.readLong(); }
            case LOCAL_FD -> RemoteFds.sent(in.readInt());
            default -> { break drain; }
          }
        }
      } catch (IOException ignored) {
      }
      if (e instanceof RuntimeException re) throw re;
      throw new IllegalStateException("cannot read a Parcel from another app: " + e, e);
    }
  }
}
