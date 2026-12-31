package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import java.io.IOException;
import java.nio.file.Path;
import java.security.MessageDigest;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.List;
import java.util.function.Consumer;

public final class BlobsTest {
  private static final String HANDLE = Blobs.HANDLE, PFD = Descriptors.PFD, SESSION = Blobs.SESSION;
  private static final byte[] DATA = {1, 2, 3, 4, 5};

  private static void check(boolean ok) { if (!ok) throw new AssertionError(); }

  private static void fails(Class<?> type, Runnable action) {
    try { action.run(); throw new AssertionError("expected " + type); }
    catch (Vm.Thrown t) { if (!type.isInstance(t.value)) throw t; }
  }

  private static Object handle(Vm vm, byte[] digest, long expiry) {
    return vm.callStatic(HANDLE, "createWithSha256", "([BLjava/lang/CharSequence;JLjava/lang/String;)" + HANDLE,
        digest, "label", expiry, "tag");
  }

  private static Obj target(String type, String method, Consumer<Object> action) {
    Obj result = new Obj(type);
    result.data = new Dynamic.Target() {
      public boolean matches(String key) { return key.equals(method); }
      public Object call(Vm vm, String key, Object[] words) { action.accept(words[1]); return null; }
    };
    return result;
  }

  private static void submit(Vm vm, Object session, List<Object> queue, List<Object> results) {
    String executor = "Ljava/util/concurrent/Executor;", consumer = "Ljava/util/function/Consumer;";
    vm.call(session, "commit", "(" + executor + consumer + ")V",
        target(executor, "execute(Ljava/lang/Runnable;)V", queue::add),
        target(consumer, "accept(Ljava/lang/Object;)V", results::add));
  }

  private static void commit(Vm vm, Object session, int expected) {
    List<Object> queue = new ArrayList<>(), results = new ArrayList<>();
    submit(vm, session, queue, results);
    check(results.isEmpty() && queue.size() == 1);
    vm.call(queue.get(0), "run", "()V");
    check(results.size() == 1 && Vm.ref(results.get(0)) != null);
    check(vm.call(results.get(0), "intValue", "()I").equals(expected));
    fails(IllegalStateException.class, () -> vm.call(session, "openWrite", "(JJ)" + PFD, 0L, 0L));
    vm.call(session, "close", "()V");
  }

  private static void fullStorage(Vm vm, Object manager, Object handle) throws IOException {
    Object dir = vm.call(vm.framework.app, "getFilesDir", "()Ljava/io/File;");
    long free = (long) vm.call(dir, "getUsableSpace", "()J");
    Object id = vm.call(manager, "createSession", "(" + HANDLE + ")J", handle);
    Object session = vm.call(manager, "openSession", "(J)" + SESSION, id);
    Object writer = Descriptors.stream(vm, vm.call(session, "openWrite", "(JJ)" + PFD, 0L, 0L), true);
    vm.call(writer, "write", "([BII)V", DATA, 0, DATA.length);
    vm.call(writer, "close", "()V");
    // A sparse guest file reserves the remaining quota without writing its contents.
    try (var filler = vm.storage.unnamed()) {
      filler.resize(free - DATA.length);
      check(vm.call(dir, "getUsableSpace", "()J").equals(0L));
      commit(vm, session, 1);
      // File and StatFs report whole blocks. Verify that exactly the five session bytes
      // became writable even though there is still less than a block of space.
      check(vm.call(dir, "getUsableSpace", "()J").equals(0L));
      filler.resize(free);
      try { filler.resize(free + 1); throw new AssertionError("exceeded the guest quota"); }
      catch (IOException expected) { check(expected.getMessage().contains("ENOSPC")); }
    }
    check(vm.call(dir, "getUsableSpace", "()J").equals(free));
    fails(SecurityException.class, () -> vm.call(manager, "openSession", "(J)" + SESSION, id));
    fails(SecurityException.class, () -> vm.call(manager, "openBlob", "(" + HANDLE + ")" + PFD, handle));
  }

  private static void read(Vm vm, Object parcel) {
    fails(IOException.class, () -> Descriptors.stream(vm, parcel, true));
    Object in = Descriptors.stream(vm, parcel, false);
    byte[] result = new byte[DATA.length];
    check(vm.call(in, "read", "([B)I", result).equals(DATA.length));
    check(Arrays.equals(DATA, result));
    vm.call(in, "close", "()V");
  }

  public static void main(String[] args) throws Exception {
    var manifest = Apk.read(Path.of("testapks/keyboard-fixture/keyboard-fixture.apk")).manifest();
    Vm vm = new Vm(List.of(), manifest.packageName());
    vm.networkAllowed = vm.network = false;
    vm.framework.manifest = manifest;
    vm.framework.launch(Framework.ACTIVITY);
    Object manager = vm.call(vm.framework.app, "getSystemService", "(Ljava/lang/String;)Ljava/lang/Object;", "blob_store");
    check(vm.isInstance(manager, Blobs.MANAGER));
    check(vm.call(vm.framework.app, "getSystemService", "(Ljava/lang/Class;)Ljava/lang/Object;", new Vm.Type(Blobs.MANAGER)) == manager);
    long quota = (long) vm.call(manager, "getRemainingLeaseQuotaBytes", "()J");
    check(quota > 0 && vm.call(manager, "getLeasedBlobs", "()Ljava/util/List;").equals(List.of()));

    byte[] digest = MessageDigest.getInstance("SHA-256").digest(DATA);
    long end = vm.currentTimeMillis() + 600000;
    Object h = handle(vm, digest, end), equivalent = handle(vm, digest.clone(), end);
    check(h.equals(equivalent));
    check(Arrays.equals(digest, (byte[]) vm.call(h, "getSha256Digest", "()[B")));
    fullStorage(vm, manager, h);
    Object id = vm.call(manager, "createSession", "(" + HANDLE + ")J", h);
    Object session = vm.call(manager, "openSession", "(J)" + SESSION, id);
    Object writer = Descriptors.stream(vm, vm.call(session, "openWrite", "(JJ)" + PFD, 0L, 5L), true);
    vm.call(writer, "write", "([BII)V", DATA, 0, 2);
    Object tail = Descriptors.stream(vm, vm.call(session, "openWrite", "(JJ)" + PFD, 2L, 0L), true);
    vm.call(tail, "write", "([BII)V", DATA, 2, 3);
    vm.call(tail, "close", "()V");
    check(vm.call(session, "getSize", "()J").equals(5L));
    read(vm, vm.call(session, "openRead", "()" + PFD));
    vm.call(session, "allowSameSignatureAccess", "()V");
    check(vm.call(session, "isSameSignatureAccessAllowed", "()Z").equals(1));
    check(vm.call(session, "isPublicAccessAllowed", "()Z").equals(0));
    Object peer = vm.call(manager, "openSession", "(J)" + SESSION, id);
    vm.call(session, "close", "()V");
    vm.call(session, "close", "()V");
    fails(IllegalStateException.class, () -> vm.call(session, "openWrite", "(JJ)" + PFD, 0L, 0L));
    fails(IllegalStateException.class, () -> vm.call(session, "allowPublicAccess", "()V"));
    fails(IllegalStateException.class, () -> vm.call(session, "abandon", "()V"));
    List<Object> queue = new ArrayList<>(), results = new ArrayList<>();
    fails(IllegalStateException.class, () -> submit(vm, session, queue, results));
    check(queue.isEmpty() && results.isEmpty());
    check(vm.call(peer, "getSize", "()J").equals(5L));
    Object reopened = vm.call(manager, "openSession", "(J)" + SESSION, id);
    check(vm.call(reopened, "isSameSignatureAccessAllowed", "()Z").equals(1));
    check(vm.call(reopened, "isPublicAccessAllowed", "()Z").equals(0));
    fails(IllegalStateException.class, () -> vm.call(session, "openRead", "()" + PFD));
    commit(vm, reopened, 0);
    fails(IllegalStateException.class, () -> vm.call(peer, "getSize", "()J"));
    vm.call(writer, "write", "(I)V", 99);
    vm.call(writer, "close", "()V");
    read(vm, vm.call(manager, "openBlob", "(" + HANDLE + ")" + PFD, equivalent));
    fails(SecurityException.class, () -> vm.call(manager, "openSession", "(J)" + SESSION, id));

    vm.call(manager, "acquireLease", "(" + HANDLE + "Ljava/lang/CharSequence;)V", h, "wanted");
    check(vm.call(manager, "getLeasedBlobs", "()Ljava/util/List;").equals(List.of(equivalent)));
    check(vm.call(manager, "getRemainingLeaseQuotaBytes", "()J").equals(quota - DATA.length));
    vm.call(manager, "releaseLease", "(" + HANDLE + ")V", equivalent);
    check(vm.call(manager, "getRemainingLeaseQuotaBytes", "()J").equals(quota));
    fails(IllegalArgumentException.class, () -> vm.call(manager, "acquireLease", "(" + HANDLE + "IJ)V", h, 1, end + 1));
    vm.call(manager, "acquireLease", "(" + HANDLE + "IJ)V", h, 1, end - 300000);
    vm.clockOffset = 400000;
    check(vm.call(manager, "getLeasedBlobs", "()Ljava/util/List;").equals(List.of()));
    read(vm, vm.call(manager, "openBlob", "(" + HANDLE + ")" + PFD, h));
    vm.clockOffset = 700000;
    fails(SecurityException.class, () -> vm.call(manager, "openBlob", "(" + HANDLE + ")" + PFD, h));

    Object wrong = handle(vm, new byte[32], 0);
    Object bad = vm.call(manager, "createSession", "(" + HANDLE + ")J", wrong);
    commit(vm, vm.call(manager, "openSession", "(J)" + SESSION, bad), 1);
    fails(SecurityException.class, () -> vm.call(manager, "openBlob", "(" + HANDLE + ")" + PFD, wrong));
    fails(SecurityException.class, () -> vm.call(manager, "acquireLease", "(" + HANDLE + "I)V", wrong, 1));
    Object abandoned = vm.call(manager, "createSession", "(" + HANDLE + ")J", wrong);
    vm.call(manager, "abandonSession", "(J)V", abandoned);
    fails(SecurityException.class, () -> vm.call(manager, "openSession", "(J)" + SESSION, abandoned));
    System.out.println("BlobsTest passed");
  }
}
