package dev.apksim.art;

import dev.apksim.art.GuestFiles.Cursor;
import dev.apksim.art.Vm.Obj;
import java.io.IOException;
import java.security.MessageDigest;
import java.security.NoSuchAlgorithmException;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.HashSet;
import java.util.HexFormat;
import java.util.LinkedHashMap;
import java.util.Map;
import java.util.Objects;
import java.util.Set;

/** One guest's BlobStoreManager. Access flags describe a session but never share bytes between guests. */
final class Blobs {
  static final String MANAGER = "Landroid/app/blob/BlobStoreManager;", SESSION = "Landroid/app/blob/BlobStoreManager$Session;",
      HANDLE = "Landroid/app/blob/BlobHandle;";
  private static final String S = "Ljava/lang/String;", TEXT = "Ljava/lang/CharSequence;", PFD = Descriptors.PFD;
  private static final HexFormat HEX = HexFormat.of();

  private record Handle(String digest, String label, long expiry, String tag) implements Vm.Data {}
  private record Grant(String pkg, String certificate) {}
  private static final class Session {
    final long id;
    final Obj handle;
    final Cursor file;
    final Set<Grant> grants = new HashSet<>();
    boolean everyone, sameSignature;
    Session(long id, Obj handle, Cursor file) { this.id = id; this.handle = handle; this.file = file; }
  }

  /** Closing one handle leaves the session available to other opens until commit or abandonment. */
  private static final class OpenSession {
    final Session session;
    boolean closed;
    OpenSession(Session session) { this.session = session; }
  }

  private long nextId;
  private final Map<Long, Session> sessions = new HashMap<>();
  private final Map<Obj, Cursor> blobs = new HashMap<>();
  private final Map<Obj, Long> leases = new LinkedHashMap<>();

  static Object call(Vm vm, String owner, String method, Obj self, Object[] a) {
    if (owner.equals(HANDLE)) {
      if (method.equals("createWithSha256([B" + TEXT + "J" + S + ")" + HANDLE)) {
        byte[] digest = (byte[]) Objects.requireNonNull(a[0]);
        String label = Framework.text(a[1]), tag = (String) a[3];
        long expiry = (long) a[2];
        if (digest.length == 0 || label.isEmpty() || label.length() > 100 || expiry < 0 ||
            tag == null || tag.isEmpty() || tag.length() > 128) throw Gfx.illegal("Invalid blob handle");
        Obj handle = vm.allocate(HANDLE);
        handle.data = new Handle(HEX.formatHex(digest), label, expiry, tag);
        return handle;
      }
      if (self == null || !(self.data instanceof Handle h)) return Platform.MISSING;
      return switch (method) {
        case "getLabel()" + TEXT -> h.label;
        case "getTag()" + S -> h.tag;
        case "getExpiryTimeMillis()J" -> h.expiry;
        case "getSha256Digest()[B" -> HEX.parseHex(h.digest);
        case "describeContents()I" -> 0;
        default -> Platform.MISSING;
      };
    }
    if (self == null) return Platform.MISSING;
    Blobs store = vm.state(Blobs.class, guest -> new Blobs());
    try {
      if (owner.equals(MANAGER)) return store.manager(vm, method, a);
      if (!(self.data instanceof OpenSession opened)) return Platform.MISSING;
      if (method.equals("commit(Ljava/util/concurrent/Executor;Ljava/util/function/Consumer;)V")) {
        Object executor = Objects.requireNonNull(a[0]), consumer = Objects.requireNonNull(a[1]);
        Object result = Interpreter.boxed(store.commit(vm, opened) ? 0 : 1);
        Tasks.execute(vm, executor, () -> vm.call(consumer, "accept", "(Ljava/lang/Object;)V", result));
        return null;
      }
      return store.session(vm, opened, method, a);
    } catch (IOException e) { throw new Vm.Thrown(e); }
  }

  private Session find(long id) {
    Session s = sessions.get(id);
    if (s == null) throw new Vm.Thrown(new SecurityException("Session not found: " + id));
    return s;
  }

  private Cursor blob(Obj handle) {
    Cursor file = blobs.get(Objects.requireNonNull(handle));
    if (file == null) throw new Vm.Thrown(new SecurityException("Blob unavailable"));
    return file;
  }

  private long quota() throws IOException {
    long bytes = 300L << 20;
    for (Obj handle : leases.keySet()) bytes -= blob(handle).size();
    return Math.max(0, bytes);
  }

  private static boolean expired(long expiry, long now) { return expiry != 0 && expiry <= now; }

  private synchronized Object manager(Vm vm, String method, Object[] a) throws IOException {
    long now = vm.currentTimeMillis();
    blobs.entrySet().removeIf(e -> {
      if (!expired(((Handle) e.getKey().data).expiry, now)) return false;
      e.getValue().close();
      return true;
    });
    leases.entrySet().removeIf(e -> expired(e.getValue(), now) || !blobs.containsKey(e.getKey()));
    switch (method) {
      case "createSession(" + HANDLE + ")J" -> {
        Obj handle = (Obj) Objects.requireNonNull(a[0]);
        if (sessions.size() >= 250) throw Platform.error(vm, "Landroid/os/LimitExceededException;", "Too many sessions");
        long id = ++nextId;
        sessions.put(id, new Session(id, handle, vm.storage.unnamed()));
        return id;
      }
      case "openSession(J)" + SESSION -> {
        Obj opened = vm.allocate(SESSION);
        opened.data = new OpenSession(find((long) a[0]));
        return opened;
      }
      case "abandonSession(J)V" -> discard(find((long) a[0]));
      case "openBlob(" + HANDLE + ")" + PFD -> { return open(vm, blob((Obj) a[0]), false, 0); }
      case "getRemainingLeaseQuotaBytes()J" -> { return quota(); }
      case "getLeasedBlobs()Ljava/util/List;" -> { return new ArrayList<>(leases.keySet()); }
      case "acquireLease(" + HANDLE + "I)V", "acquireLease(" + HANDLE + "IJ)V",
           "acquireLease(" + HANDLE + TEXT + ")V", "acquireLease(" + HANDLE + TEXT + "J)V" -> {
        Obj handle = (Obj) a[0];
        Cursor file = blob(handle);
        long expiry = a.length == 3 ? (long) a[2] : 0, end = ((Handle) handle.data).expiry;
        if (expiry < 0 || end != 0 && expiry > end) throw Gfx.illegal("Invalid lease expiry");
        if (!leases.containsKey(handle) && file.size() > quota())
          throw Platform.error(vm, "Landroid/os/LimitExceededException;", "Lease quota exceeded");
        leases.put(handle, expiry);
      }
      case "releaseLease(" + HANDLE + ")V" -> {
        blob((Obj) a[0]);
        leases.remove(a[0]);
      }
      default -> { return Platform.MISSING; }
    }
    return null;
  }

  /** Each open starts with a fresh offset. The parcel owns a duplicate, so closing it leaves the store intact. */
  private static Object open(Vm vm, Cursor file, boolean write, int offset) throws IOException {
    Cursor cursor;
    synchronized (vm.storage) { cursor = vm.storage.new Cursor(file, false, write); }
    try (cursor) {
      cursor.place[0] = offset;
      Obj fd = vm.allocate(Descriptors.JAVA);
      fd.data = cursor;
      return vm.callStatic(PFD, "dup", "(" + Descriptors.JAVA + ")" + PFD, fd);
    }
  }

  private Session check(OpenSession opened) {
    if (opened.closed) throw new Vm.Thrown(new IllegalStateException("Session closed"));
    Session s = opened.session;
    if (sessions.get(s.id) != s) throw new Vm.Thrown(new IllegalStateException("Session finished"));
    return s;
  }

  private void discard(Session s) {
    sessions.remove(s.id);
    s.file.close();
  }

  private synchronized Object session(Vm vm, OpenSession opened, String method, Object[] a) throws IOException {
    if (method.equals("close()V")) {
      opened.closed = true;
      return null;
    }
    Session s = check(opened);
    switch (method) {
      case "openWrite(JJ)" + PFD -> {
        long offset = (long) a[0], length = (long) a[1];
        if (offset < 0 || offset > Integer.MAX_VALUE) throw Gfx.illegal("Invalid write offset");
        if (length > s.file.size()) s.file.resize(length);
        return open(vm, s.file, true, (int) offset);
      }
      case "openRead()" + PFD -> { return open(vm, s.file, false, 0); }
      case "getSize()J" -> { return (long) s.file.size(); }
      case "abandon()V" -> discard(s);
      case "allowPublicAccess()V" -> s.everyone = true;
      case "isPublicAccessAllowed()Z" -> { return s.everyone ? 1 : 0; }
      case "allowSameSignatureAccess()V" -> s.sameSignature = true;
      case "isSameSignatureAccessAllowed()Z" -> { return s.sameSignature ? 1 : 0; }
      case "allowPackageAccess(" + S + "[B)V", "isPackageAccessAllowed(" + S + "[B)Z" -> {
        Grant grant = new Grant((String) Objects.requireNonNull(a[0]), HEX.formatHex((byte[]) Objects.requireNonNull(a[1])));
        if (method.startsWith("is")) return s.grants.contains(grant) ? 1 : 0;
        s.grants.add(grant);
      }
      default -> { return Platform.MISSING; }
    }
    return null;
  }

  /** Verify a private copy. A writer retained by the app cannot change the verified bytes. */
  private synchronized boolean commit(Vm vm, OpenSession opened) {
    Session s = check(opened);
    Handle handle = (Handle) s.handle.data;
    MessageDigest digest;
    try { digest = MessageDigest.getInstance("SHA-256"); }
    catch (NoSuchAlgorithmException impossible) { throw new AssertionError(impossible); }
    Cursor copy = vm.storage.unnamed();
    boolean accepted = false;
    try {
      byte[] bytes = new byte[8192];
      int size = (int) s.file.size(); // within the guest quota
      copy.resize(size);
      for (int at = 0; at < size; ) {
        int count = s.file.read(at, bytes, 0, Math.min(bytes.length, size - at));
        if (count < 0) return false;
        digest.update(bytes, 0, count);
        copy.write(at, bytes, 0, count);
        at += count;
      }
      if (expired(handle.expiry, vm.currentTimeMillis()) || !handle.digest.equals(HEX.formatHex(digest.digest()))) return false;
      Cursor previous = blobs.put(s.handle, copy);
      accepted = true;
      if (previous != null) previous.close();
      return true;
    } catch (IOException e) {
      // A failed verification copy is reported to the commit callback, like a digest mismatch.
      return false;
    } finally {
      discard(s);
      if (!accepted) copy.close();
    }
  }
}
