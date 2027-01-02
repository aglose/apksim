package dev.apksim.art;

import dev.apksim.BinderLink;
import dev.apksim.BinderLink.Wire;
import dev.apksim.art.Vm.Obj;
import java.awt.image.BufferedImage;
import java.io.*;
import java.nio.file.Files;
import java.nio.file.LinkOption;
import java.nio.file.Path;
import java.nio.file.SecureDirectoryStream;
import java.nio.file.attribute.BasicFileAttributeView;
import java.security.SecureRandom;
import java.util.*;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.TimeUnit;
import javax.imageio.ImageIO;

/**
 * Binders of other processes ({@link ArtProcesses}): a proxy for each, and what a Parcel holds as bytes. The connections
 * are {@link BinderLink}'s, as the default engine's, with calls that come back run on the thread that waits for them.
 */
final class ArtBinders implements AutoCloseable {
  // What a Parcel holds by reference, on the wire.
  private static final int TAG_BINDER = 1, TAG_MESSENGER = 2, TAG_PFD_FILE = 3, TAG_PFD_PIPE = 4,
      TAG_PENDING_INTENT = 5, TAG_BITMAP = 6, TAG_MEDIA_TOKEN = 7, TAG_FROZEN = 8,
      TAG_ASSET_FD = 9, TAG_CHAR_SEQ_ARRAY = 10, TAG_APP = 11;
  private static final String APP = "Landroid/content/pm/ApplicationInfo;";
  private static final int INTERFACE = '_' << 24 | 'N' << 16 | 'T' << 8 | 'F';

  private static Path binderDirectory() {
    String dir = System.getProperty("apksim.art.binderDir");
    return dir == null ? null : Path.of(dir);
  }

  private final Vm vm;
  private final BinderLink<Obj> link = new BinderLink<>(true, binderDirectory()) {
    @Override protected Caller self() { return new Caller(Processes.uid(vm), Processes.pid(), vm.framework.context.pkg); }
    @Override protected Answer serve(Obj b, int handle, int code, int flags, byte[] payload, Caller who) {
      return ArtBinders.this.serve(b, handle, code, flags, payload, who);
    }
    @Override protected void dispatch(Runnable task) { callback(task); }
    @Override protected void died(int port) { ArtBinders.this.died(port); }
    @Override protected void stream(long token, Wire s, DataInputStream in) throws IOException {
      Descriptors.End end = pipes.remove(token);
      if (end == null) throw new IOException("no such pipe");
      try (end) {
        // The frame receipt must not overtake this claim on the separate stream socket.
        s.getOutputStream().write(1);
        pump(s, end);
      }
    }
  };
  private volatile boolean closed;
  private final Map<Long, Obj> proxies = new HashMap<>();
  /** Ends of this process's pipes on their way to another, by the number it asks for them with. */
  private final Map<Long, Descriptors.End> pipes = new ConcurrentHashMap<>();
  private final SecureRandom random = new SecureRandom();

  ArtBinders(Vm vm) { this.vm = vm; }

  /** What stands behind an IBinder of another process. */
  final class Proxy {
    final Obj peer;
    final int port;
    final long remoteKey;
    final int handle;
    private volatile boolean dead;
    private final List<Object> recipients = new ArrayList<>();
    private final List<Runnable> hostRecipients = new ArrayList<>();

    Proxy(Obj peer, int port, long remoteKey, int handle) {
      this.peer = peer;
      this.port = port;
      this.remoteKey = remoteKey;
      this.handle = handle;
    }

    boolean isAlive() { return !dead; }

    /** Whether the process can be reached. From then on its end is told. */
    boolean ping() {
      if (dead) return false;
      try {
        link.connect(port, remoteKey);
        return !dead;
      } catch (IOException e) {
        die();
        return false;
      }
    }

    String descriptor() {
      try (Parcels reply = new Parcels()) {
        if (!transact(INTERFACE, new Parcels(), reply, 0)) return null;
        reply.setPosition(0);
        return reply.readString();
      }
    }

    boolean transact(int code, Parcels data, Parcels reply, int flags) {
      if (!ping()) throw deadError();
      Frame frame;
      try { frame = frame(data); }
      catch (IOException e) { throw Platform.error(vm, "Landroid/os/RemoteException;", e.getMessage()); }
      try (BinderLink.Answer r = link.call(port, remoteKey, handle, code, flags, frame.bytes, frame.release)) {
        if ((flags & BinderLink.ONEWAY) != 0) return true;
        if (r.status() == BinderLink.NO_HANDLE) throw deadError();
        if (r.status() == BinderLink.EXCEPTION)
          throw Platform.error(vm, "Landroid/os/RemoteException;", "the call " + code + " failed in the other process");
        if (reply != null && r.data().length > 0) {
          try { decode(r.data(), reply); }
          catch (IOException e) { throw Platform.error(vm, "Landroid/os/RemoteException;", e.getMessage()); }
        }
        return r.status() == BinderLink.OK;
      } catch (IOException e) { throw deadError(); }
      catch (InterruptedException e) { throw new AssertionError(e); } // a nested link waits on
    }

    void linkToDeath(Object recipient) {
      Objects.requireNonNull(recipient);
      boolean gone = !ping();
      if (!gone) synchronized (this) { if (!(gone = dead)) recipients.add(recipient); }
      if (gone) throw deadError();
    }

    boolean unlinkToDeath(Object recipient) {
      synchronized (this) { if (recipients.remove(recipient)) return true; }
      if (dead) return false;
      throw new Vm.Thrown(new NoSuchElementException("Death link does not exist"));
    }

    /** As linkToDeath, for the engine. Runs at once when the process is gone already. */
    void linkHostDeath(Runnable onDeath) {
      boolean gone = !ping();
      if (!gone) synchronized (this) { if (!(gone = dead)) hostRecipients.add(onDeath); }
      if (gone) run(onDeath);
    }

    void unlinkHostDeath(Runnable onDeath) {
      synchronized (this) { hostRecipients.remove(onDeath); }
    }

    private void die() {
      List<Object> guest;
      List<Runnable> host;
      synchronized (this) {
        if (dead) return;
        dead = true;
        guest = new ArrayList<>(recipients);
        recipients.clear();
        host = new ArrayList<>(hostRecipients);
        hostRecipients.clear();
      }
      for (Runnable r : host) run(r);
      for (Object r : guest) run(() -> {
        String signature = "(" + Binders.IBINDER + ")V";
        if (vm.hasMethod(r, "binderDied", signature)) vm.call(r, "binderDied", signature, peer);
        else vm.call(r, "binderDied", "()V");
      });
    }

    private void run(Runnable told) {
      Thread t = new Thread(() -> callback(() -> {
        try { told.run(); }
        catch (Throwable e) { if (!closed) System.err.println("[apksim] a death recipient threw: " + e); }
      }), "apksim-binder-died"); // not the pool: at the end of a run it takes nothing more
      t.setDaemon(true);
      t.start();
    }

    private Vm.Thrown deadError() {
      return Platform.error(vm, "Landroid/os/DeadObjectException;", "the process at binder port " + port + " is gone");
    }
  }

  private void died(int port) {
    List<Obj> dead = new ArrayList<>();
    synchronized (proxies) {
      for (Obj o : proxies.values()) if (((Proxy) o.data).port == port) dead.add(o);
      proxies.values().removeAll(dead);
    }
    for (Obj o : dead) ((Proxy) o.data).die();
  }

  private BinderLink.Answer serve(Obj binder, int handle, int code, int flags, byte[] payload, BinderLink.Caller who) {
    boolean oneWay = (flags & BinderLink.ONEWAY) != 0;
    Parcels data = new Parcels(), reply = oneWay ? null : new Parcels();
    Binders.CallingIdentity before = Binders.setCallingIdentity(who.uid(), who.pid());
    try {
      decode(payload, data);
      boolean ok;
      try {
        ok = (int) vm.call(binder, "transact", "(I" + Parcels.TYPE + Parcels.TYPE + "I)Z", code, Parcels.peer(vm, data),
            reply == null ? null : Parcels.peer(vm, reply), flags) != 0;
      } catch (Throwable e) {
        // As Binder.execTransact: the caller gets the kinds of exception that a Parcel can hold.
        Throwable t = vm.bridge.toGuest(e);
        if (reply == null || !(t instanceof Vm.Thrown thrown) || !vm.isInstance(thrown.value, "Ljava/lang/RuntimeException;")) throw t;
        reply.close();
        reply = new Parcels();
        reply.writeExceptionObj(vm, thrown.value);
        ok = true;
      }
      int status = ok ? BinderLink.OK : BinderLink.FAILED;
      if (reply == null) return new BinderLink.Answer(status, null);
      Frame frame = frame(reply);
      return new BinderLink.Answer(status, frame.bytes, frame.release);
    } catch (Throwable e) {
      if (!closed) System.err.println("[apksim] binder call " + code + " to handle " + handle + " threw: " + e);
      return new BinderLink.Answer(BinderLink.EXCEPTION, null);
    } finally {
      data.close();
      if (reply != null) reply.close();
      Binders.restoreCallingIdentity(before);
    }
  }

  String endpoint() throws IOException { return link.endpoint(); }
  int export(Obj binder) throws IOException { return link.export(binder); }

  Obj get(String endpoint, int handle) throws IOException {
    int colon = endpoint.indexOf(':');
    return get(Integer.parseInt(endpoint.substring(0, colon)), Long.parseUnsignedLong(endpoint.substring(colon + 1), 16), handle);
  }

  private Obj get(int port, long key, int handle) throws IOException {
    Obj own = link.own(port, key, handle);
    if (own != null) return own;
    synchronized (proxies) {
      return proxies.computeIfAbsent((long) port << 32 | handle & 0xffffffffL, k -> {
        Obj made = vm.allocate(Binders.BINDER);
        made.data = new Proxy(made, port, key, handle);
        return made;
      });
    }
  }

  // Tracking the live connections alone misses one-way work still draining after a disconnect,
  // and a reentrant call may be running on its original caller instead of the pool.
  private final Set<Thread> callbacks = new HashSet<>();
  private boolean retiring;

  void callback(Runnable task) {
    Thread thread = Thread.currentThread();
    boolean outer;
    synchronized (callbacks) {
      if (retiring) return;
      outer = callbacks.add(thread);
    }
    try {
      task.run();
    } finally {
      if (outer) synchronized (callbacks) {
        callbacks.remove(thread);
        if (callbacks.isEmpty()) callbacks.notifyAll();
      }
    }
  }

  void interruptCallbacks() {
    synchronized (callbacks) {
      retiring = true;
      for (Thread thread : callbacks) thread.interrupt();
    }
  }

  boolean awaitCallbacks(long deadline) throws InterruptedException {
    link.pool.shutdownNow(); // close() has stopped admission and closed the connections
    synchronized (callbacks) {
      while (!callbacks.isEmpty()) {
        long left = deadline - System.nanoTime();
        if (left <= 0) return false;
        TimeUnit.NANOSECONDS.timedWait(callbacks, left);
      }
    }
    return link.pool.awaitTermination(deadline - System.nanoTime(), TimeUnit.NANOSECONDS);
  }

  @Override public void close() {
    closed = true;
    link.close();
    for (long token : pipes.keySet()) discardPipe(token);
    // A child can die without closing its listener. The hub closes last, after stopping its children.
    if (vm.processes != null && !vm.processes.isOther()) removeSockets(false);
  }

  /** If a killed hub cannot run its shutdown hook, a surviving Mac child gets one last chance. */
  static void parentLost() {
    long owner = Long.getLong("apksim.art.binderOwner", -1L);
    if (owner <= 1 || owner == ProcessHandle.current().pid()) return;
    // EOF can precede reparenting to launchd. A failed connection alone is not proof of death.
    for (int attempt = 0; attempt < 10; attempt++) {
      if (ProcessHandle.current().parent().map(ProcessHandle::pid).orElse(-1L) == 1) {
        removeSockets(true);
        return;
      }
      java.util.concurrent.locks.LockSupport.parkNanos(TimeUnit.MILLISECONDS.toNanos(2));
    }
  }

  private static void removeSockets(boolean orphaned) {
    Path dir = binderDirectory();
    if (dir == null) return;
    try {
      // Only this launch's original directory, never a replacement or a link.
      var attrs = Files.readAttributes(dir, "unix:ino,isDirectory,fileKey", LinkOption.NOFOLLOW_LINKS);
      if (!Boolean.TRUE.equals(attrs.get("isDirectory"))
          || !attrs.get("ino").equals(Long.getLong("apksim.art.binderInode"))) return;
      try (var files = Files.newDirectoryStream(dir, "[0-9]*")) {
        // Keep an orphan's unlinks relative to the open directory, even if the path changes.
        // Older Mac JDKs lack this API. Leave recovery to the hub there.
        SecureDirectoryStream<Path> opened = files instanceof SecureDirectoryStream<Path> s ? s : null;
        if (opened == null && orphaned) return;
        if (opened != null && !opened.getFileAttributeView(BasicFileAttributeView.class)
            .readAttributes().fileKey().equals(attrs.get("fileKey"))) return;
        for (Path file : files) {
          if (!file.getFileName().toString().matches("[1-9][0-9]{0,9}")) continue;
          try {
            int mode = (int) Files.getAttribute(file, "unix:mode", LinkOption.NOFOLLOW_LINKS);
            if ((mode & 0170000) != 0140000) continue; // S_IFSOCK
            if (opened != null) opened.deleteFile(file.getFileName());
            else Files.deleteIfExists(file);
          } catch (java.nio.file.NoSuchFileException ignored) {} // a sibling got there first
        }
      }
      if (orphaned && attrs.get("fileKey").equals(Files.getAttribute(dir, "basic:fileKey", LinkOption.NOFOLLOW_LINKS)))
        Files.deleteIfExists(dir);
    } catch (IOException ignored) {
      // The directory may already be gone or still contain a file we must leave alone.
    }
  }

  // ---------------------------------------------------------------- pipes

  /** Carries a pipe's bytes between its end here and the socket to the process that has the other, until one closes. */
  private static void pump(Wire s, Descriptors.End end) {
    try (s; end) {
      // The transport waits for data and space even when a guest duplicate has O_NONBLOCK.
      byte[] bytes = new byte[8192];
      if (end instanceof Descriptors.Source source) {
        OutputStream out = s.getOutputStream();
        for (int n; (n = source.relayRead(bytes)) >= 0;) out.write(bytes, 0, n);
      } else if (end instanceof Descriptors.Sink sink) {
        InputStream in = s.getInputStream();
        for (int n; (n = in.read(bytes)) >= 0;) sink.relayWrite(bytes, n);
      }
    } catch (IOException ignored) {
      // Nobody reads any more: the end closes, and who writes to it is told.
    }
  }

  /** This process's descriptor for the end of a pipe that is in another. */
  private Obj openPipe(int port, long key, long token, boolean reads) throws IOException {
    Wire s = link.openStream(port, key, token);
    Descriptors.End[] ends = Descriptors.pipe();
    Descriptors.End relay = ends[reads ? 1 : 0];
    Obj local = null;
    try {
      if (s.getInputStream().read() != 1) throw new IOException("pipe was not claimed");
      local = Descriptors.wrapEnd(vm, ends[reads ? 0 : 1]);
      link.pool.execute(() -> pump(s, relay));
      return local;
    } catch (IOException | RuntimeException | Error failure) {
      if (local != null) Descriptors.release(vm, local);
      try (s; relay) { throw failure; }
    }
  }

  // ---------------------------------------------------------------- Parcel wire encoding

  private record Frame(byte[] bytes, Runnable release) {}

  /** The stream handler takes ownership by removing its token. All other copies belong to this frame,
   * including descriptors inside a pending intent. BinderLink retires them on receipt or disconnect. */
  private Frame frame(Parcels p) throws IOException {
    List<Long> tokens = new ArrayList<>();
    try {
      byte[] bytes = encode(p, tokens);
      if (bytes.length > BinderLink.MAX_FRAME)
        throw Platform.error(vm, "Landroid/os/TransactionTooLargeException;", "data parcel size " + bytes.length + " bytes");
      return new Frame(bytes, tokens.isEmpty() ? null : () -> tokens.forEach(this::discardPipe));
    } catch (Throwable failure) {
      tokens.forEach(this::discardPipe);
      throw failure;
    }
  }

  private void discardPipe(long token) {
    Descriptors.End end = pipes.remove(token);
    if (end != null) try { end.close(); } catch (IOException ignored) {}
  }

  /** Include nested side objects as in a real transaction, without keeping a stream claim alive. */
  int frameSize(Parcels p) throws IOException {
    List<Long> tokens = new ArrayList<>();
    try { return encode(p, tokens).length; }
    finally { tokens.forEach(this::discardPipe); }
  }

  /** Standalone parcel bytes have no connection to own a stream. */
  byte[] encode(Parcels p) throws IOException { return encode(p, null); }

  private byte[] encode(Parcels p, List<Long> tokens) throws IOException {
    ByteArrayOutputStream baos = new ByteArrayOutputStream(Math.max(64, p.rawSize() + 16));
    DataOutputStream dos = new DataOutputStream(baos);
    byte[] raw = p.rawBytes();
    dos.writeInt(raw.length);
    dos.write(raw);
    TreeMap<Integer, Object> objs = p.sideObjects();
    dos.writeInt(objs.size());
    for (var entry : objs.entrySet()) {
      dos.writeInt(entry.getKey());
      encodeSideObject(dos, entry.getValue(), tokens);
    }
    dos.flush();
    return baos.toByteArray();
  }

  private void encodeSideObject(DataOutputStream dos, Object value, List<Long> tokens) throws IOException {
    if (value instanceof Parcels.Held h) value = h.descriptor();
    if (value instanceof Obj obj) {
      boolean sender = obj.type.equals(PendingIntents.SENDER);
      if (sender || obj.type.equals(PendingIntents.TYPE)) {
        PendingIntents.Token t = PendingIntents.of(obj);
        dos.writeByte(TAG_PENDING_INTENT);
        dos.writeBoolean(sender);
        dos.writeUTF(t.key.kind());
        dos.writeInt(t.key.code());
        dos.writeInt(t.key.flags());
        dos.writeInt(t.intents.length);
        for (Obj intent : t.intents) {
          try (Parcels ip = new Parcels()) {
            Parcels.write(vm, Intents.TYPE, intent, ip, 0);
            byte[] ib = encode(ip, tokens);
            dos.writeInt(ib.length);
            dos.write(ib);
          }
        }
        return;
      }
      if (obj.type.equals(Binders.MESSENGER)) {
        dos.writeByte(TAG_MESSENGER);
        encodeBinderRef(dos, (Obj) obj.data);
        return;
      }
      if (vm.isInstance(obj, Binders.IBINDER)) {
        dos.writeByte(TAG_BINDER);
        encodeBinderRef(dos, obj);
        return;
      }
      if (obj.type.equals(Descriptors.PFD)) {
        encodePfd(dos, obj, tokens);
        return;
      }
      if (obj.type.equals(Descriptors.ASSET)) {
        dos.writeByte(TAG_ASSET_FD);
        Obj innerPfd = (Obj) vm.call(obj, "getParcelFileDescriptor", "()" + Descriptors.PFD);
        encodePfd(dos, innerPfd, tokens);
        dos.writeLong((long) vm.call(obj, "getStartOffset", "()J"));
        dos.writeLong((long) vm.call(obj, "getDeclaredLength", "()J"));
        return;
      }
      if (obj.type.equals(Bitmaps.TYPE) && obj.data instanceof BufferedImage img) {
        dos.writeByte(TAG_BITMAP);
        ByteArrayOutputStream png = new ByteArrayOutputStream();
        ImageIO.write(img, "png", png);
        byte[] bytes = png.toByteArray();
        dos.writeInt(bytes.length);
        dos.write(bytes);
        return;
      }
      if (obj.type.equals(APP) && vm.framework.context.pkg.equals(Beans.value(obj, "packageName", "Ljava/lang/String;"))) {
        dos.writeByte(TAG_APP); // the same in each of the app's processes (a notification's extras hold it)
        return;
      }
      if (obj.type.equals(MediaSessions.TOKEN)) {
        dos.writeByte(TAG_MEDIA_TOKEN);
        dos.writeUTF(MediaSessions.tokenTag(obj));
        return;
      }
    }
    if (value instanceof Object[] arr && vm.type(value).equals("[Ljava/lang/CharSequence;")) {
      dos.writeByte(TAG_CHAR_SEQ_ARRAY);
      dos.writeInt(arr.length);
      for (Object item : arr) {
        if (item == null) {
          dos.writeBoolean(false);
        } else {
          dos.writeBoolean(true);
          Parcels.Frozen f = Parcels.freezeObject(vm, item);
          dos.writeInt(f.kind());
          dos.writeInt(f.bytes().length);
          dos.write(f.bytes());
        }
      }
      return;
    }
    Parcels.Frozen f = Parcels.freezeObject(vm, value);
    dos.writeByte(TAG_FROZEN);
    dos.writeInt(f.kind());
    dos.writeInt(f.bytes().length);
    dos.write(f.bytes());
  }

  private void encodeBinderRef(DataOutputStream dos, Obj binder) throws IOException {
    if (binder == null) {
      dos.writeInt(0);
      dos.writeLong(0);
      dos.writeInt(0);
      return;
    }
    if (binder.data instanceof Proxy p) {
      dos.writeInt(p.port);
      dos.writeLong(p.remoteKey);
      dos.writeInt(p.handle);
    } else {
      int h = export(binder);
      dos.writeInt(link.port());
      dos.writeLong(link.key());
      dos.writeInt(h);
    }
  }

  private void encodePfd(DataOutputStream dos, Obj pfdObj, List<Long> tokens) throws IOException {
    if (!(pfdObj.data instanceof Descriptors.Fd fd) || fd.closed)
      throw new IOException("closed ParcelFileDescriptor");
    if (fd.input != null) {
      boolean readEnd = fd.input instanceof Descriptors.Source;
      long token = random.nextLong();
      if (tokens == null) throw new IOException("pipe needs a Binder transaction");
      tokens.add(token);
      pipes.put(token, fd.input.copy());
      dos.writeByte(TAG_PFD_PIPE);
      dos.writeInt(link.port());
      dos.writeLong(link.key());
      dos.writeLong(token);
      dos.writeBoolean(readEnd);
    } else {
      if (fd.socket != null) throw new IOException("Cannot transfer a socket through Binder");
      if (fd.file == null || fd.path == null) throw new IOException("Binder needs a named guest file");
      long offset = (long) vm.call(fd.file, "getFilePointer", "()J");
      dos.writeByte(TAG_PFD_FILE);
      dos.writeUTF(fd.path);
      dos.writeInt(Descriptors.mode((GuestFiles.Cursor) fd.file.data));
      dos.writeLong(offset);
    }
  }

  void decode(byte[] bytes, Parcels target) throws IOException {
    DataInputStream dis = new DataInputStream(new ByteArrayInputStream(bytes));
    int rawLen = dis.readInt();
    if (rawLen < 0 || rawLen > BinderLink.MAX_FRAME) throw new IOException("invalid parcel length: " + rawLen);
    byte[] raw = new byte[rawLen];
    dis.readFully(raw);
    int count = dis.readInt();
    if (count < 0 || count > 65536) throw new IOException("invalid side object count: " + count);
    Map<Integer, Object> objs = new TreeMap<>();
    // Until the whole reply decodes, the temporary table owns any descriptors opened here.
    try {
      for (int i = 0; i < count; i++) {
        int pos = dis.readInt();
        Object value = decodeSideObject(dis);
        boolean descriptor = value instanceof Obj o && (o.type.equals(Descriptors.PFD) || o.type.equals(Descriptors.ASSET));
        Object previous = objs.put(pos, descriptor ? new Parcels.Held(vm, (Obj) value) : value);
        if (previous instanceof Parcels.Held h) h.release();
      }
      target.restoreRaw(raw, objs);
    } catch (Throwable t) {
      Parcels.discard(objs);
      throw t;
    }
  }

  private Object decodeSideObject(DataInputStream dis) throws IOException {
    int tag = dis.readByte();
    return switch (tag) {
      case TAG_BINDER -> decodeBinderRef(dis);
      case TAG_MESSENGER -> {
        Obj binder = decodeBinderRef(dis);
        if (binder == null) yield null;
        Obj m = vm.allocate(Binders.MESSENGER);
        m.data = binder;
        yield m;
      }
      case TAG_PENDING_INTENT -> {
        boolean sender = dis.readBoolean();
        String kind = dis.readUTF();
        int code = dis.readInt(), flags = dis.readInt(), n = dis.readInt();
        if (n < 0 || n > 64) throw new IOException("invalid PendingIntent count");
        // Delivery finishes when the whole token is created. A later intent can still fail.
        try (Parcels ip = new Parcels()) {
          yield ip.readReply(() -> {
            Obj[] intents = new Obj[n];
            for (int i = 0; i < n; i++) {
              int len = dis.readInt();
              if (len < 0 || len > dis.available()) throw new IOException("invalid PendingIntent length");
              byte[] ib = new byte[len];
              dis.readFully(ib);
              decode(ib, ip);
              intents[i] = (Obj) ip.readPlatform(vm, Intents.TYPE);
              ip.close(); // drop this intent's side table before decoding the next
            }
            Obj made = PendingIntents.of(vm).fromRemote(kind, code, intents, flags);
            return sender ? PendingIntents.peer(made, PendingIntents.SENDER) : made;
          });
        }
      }
      case TAG_PFD_FILE -> {
        String path = dis.readUTF();
        int mode = dis.readInt();
        long offset = dis.readLong();
        yield Descriptors.reopen(vm, vm.storage.file(path), mode, offset);
      }
      case TAG_PFD_PIPE -> {
        int remotePort = dis.readInt();
        long remoteKey = dis.readLong(), token = dis.readLong();
        boolean readEnd = dis.readBoolean();
        yield openPipe(remotePort, remoteKey, token, readEnd);
      }
      case TAG_ASSET_FD -> {
        Obj pfd = (Obj) decodeSideObject(dis);
        try {
          yield Descriptors.asset(pfd, dis.readLong(), dis.readLong());
        } catch (Throwable t) {
          if (pfd != null) Descriptors.release(vm, pfd);
          throw t;
        }
      }
      case TAG_BITMAP -> {
        int len = dis.readInt();
        if (len < 0 || len > BinderLink.MAX_FRAME) throw new IOException("invalid bitmap size");
        byte[] png = new byte[len];
        dis.readFully(png);
        BufferedImage img = ImageIO.read(new ByteArrayInputStream(png));
        if (img == null) throw new IOException("corrupt bitmap in parcel");
        Bitmaps.Pixels pixels = new Bitmaps.Pixels(img.getWidth(), img.getHeight());
        var g = pixels.createGraphics();
        g.drawImage(img, 0, 0, null);
        g.dispose();
        yield Bitmaps.peer(vm, pixels);
      }
      case TAG_APP -> Packages.application(vm, 0x80);
      case TAG_MEDIA_TOKEN -> MediaSessions.remoteToken(vm, dis.readUTF());
      case TAG_CHAR_SEQ_ARRAY -> {
        int n = dis.readInt();
        Object arr = Interpreter.newArray(vm, "[Ljava/lang/CharSequence;", n);
        for (int i = 0; i < n; i++) {
          if (dis.readBoolean()) {
            int fk = dis.readInt(), fl = dis.readInt();
            byte[] fb = new byte[fl];
            dis.readFully(fb);
            Interpreter.arrayPut(vm, arr, i, Parcels.thawObject(vm, new Parcels.Frozen(fk, fb)));
          }
        }
        yield arr;
      }
      case TAG_FROZEN -> {
        int fk = dis.readInt(), fl = dis.readInt();
        if (fl < 0 || fl > BinderLink.MAX_FRAME) throw new IOException("invalid frozen object size");
        byte[] fb = new byte[fl];
        dis.readFully(fb);
        yield new Parcels.Frozen(fk, fb);
      }
      default -> throw new IOException("unknown parcel side object tag: " + tag);
    };
  }

  private Obj decodeBinderRef(DataInputStream dis) throws IOException {
    int remotePort = dis.readInt();
    long remoteKey = dis.readLong();
    int handle = dis.readInt();
    if (remotePort == 0 || handle == 0) return null;
    return get(remotePort, remoteKey, handle);
  }
}
