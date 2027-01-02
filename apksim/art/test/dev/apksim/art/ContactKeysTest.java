package dev.apksim.art;

import java.nio.file.Path;
import java.util.Arrays;
import java.util.List;
import java.util.Map;
import java.util.Objects;

/** Lookup, permissions on each call, owner visibility, snapshots and per-VM isolation. */
public final class ContactKeysTest {
  private static final String READ = "android.permission.READ_CONTACTS", WRITE = "android.permission.WRITE_CONTACTS";
  private static final String S = "Ljava/lang/String;", LIST = "Ljava/util/List;";
  private static final String GET = "(" + S + S + ")" + ContactKeys.SELF, PUT = "(" + S + S + "[B)Z";
  private static final String CONTACT = "(" + S + S + S + ")" + ContactKeys.CONTACT;

  private static void expect(Object want, Object got) {
    if (!Objects.deepEquals(want, got)) throw new AssertionError("expected " + want + ", got " + got);
  }

  private static void fails(Vm vm, String error, Runnable action) {
    try { action.run(); throw new AssertionError("expected " + error); }
    catch (Vm.Thrown t) { if (!vm.isInstance(t.value, "Ljava/lang/" + error + ";")) throw t; }
  }

  private static Object service(Vm vm) {
    var app = vm.allocate(Contexts.TYPE);
    var type = new Vm.Type(ContactKeys.TYPE);
    expect("contact_keys", vm.call(app, "getSystemServiceName", "(Ljava/lang/Class;)" + S, type));
    Object manager = vm.call(app, "getSystemService", "(" + S + ")Ljava/lang/Object;", "contact_keys");
    if (manager == null) throw new AssertionError("manager missing");
    expect(manager, vm.call(app, "getSystemService", "(Ljava/lang/Class;)Ljava/lang/Object;", type));
    return manager;
  }

  private static void redacted(Vm vm, Object key) {
    expect(null, vm.call(key, "getDeviceId", "()" + S));
    expect(null, vm.call(key, "getKeyValue", "()[B"));
    expect(-1L, vm.call(key, "getTimeUpdated", "()J"));
    expect(vm.framework.context.pkg, vm.call(key, "getOwnerPackageName", "()" + S));
    expect("account", vm.call(key, "getAccountId", "()" + S));
  }

  private static void check(Vm vm) {
    var grants = vm.framework.context.permissions;
    Object manager = service(vm);
    for (String query : List.of("getAllE2eeSelfKeys", "getOwnerE2eeSelfKeys"))
      fails(vm, "SecurityException", () -> vm.call(manager, query, "()" + LIST));
    grants.setGranted(List.of(READ));
    for (String query : List.of("getAllE2eeSelfKeys", "getOwnerE2eeSelfKeys"))
      expect(List.of(), vm.call(manager, query, "()" + LIST));
    byte[] value = {1, 2, 3};
    Runnable insert = () -> expect(1, vm.call(manager, "updateOrInsertE2eeSelfKey", PUT, "device", "account", value));
    fails(vm, "SecurityException", insert);
    expect(null, vm.call(manager, "getE2eeSelfKey", GET, "device", "account"));
    grants.setGranted(List.of(WRITE));
    expect(5000, vm.callStatic(ContactKeys.TYPE, "getMaxKeySizeBytes", "()I"));
    for (int size : List.of(0, 5001))
      fails(vm, "IllegalArgumentException", () -> vm.call(manager, "updateOrInsertE2eeSelfKey", PUT, "device", "account", new byte[size]));
    fails(vm, "NullPointerException", () -> vm.call(manager, "updateOrInsertE2eeSelfKey", PUT, "device", null, value));
    insert.run();
    value[0] = 7;
    fails(vm, "SecurityException", () -> vm.call(manager, "getE2eeSelfKey", GET, "device", "account"));
    grants.setGranted(List.of(READ, WRITE));
    Object first = vm.call(manager, "getE2eeSelfKey", GET, "device", "account");
    expect("device", vm.call(first, "getDeviceId", "()" + S));
    expect(List.of(first), vm.call(manager, "getOwnerE2eeSelfKeys", "()" + LIST));
    redacted(vm, ((List<?>) vm.call(manager, "getAllE2eeSelfKeys", "()" + LIST)).get(0));
    Arrays.fill((byte[]) vm.call(first, "getKeyValue", "()[B"), (byte) 0);
    expect(new byte[]{1, 2, 3}, vm.call(first, "getKeyValue", "()[B"));
    String verify = "updateE2eeSelfKeyRemoteVerificationState";
    String signature = "(" + S + S + "I)Z";
    fails(vm, "IllegalArgumentException", () -> vm.call(manager, verify, signature, "device", "account", 3));
    fails(vm, "SecurityException", () -> vm.call(manager, verify, "(" + S + S + S + "I)Z",
        "device", "account", vm.framework.context.pkg, 2));
    expect(0, vm.call(manager, verify, signature, "device", "missing", 2));
    expect(1, vm.call(manager, verify, signature, "device", "account", 2));
    Object verified = vm.call(manager, "getE2eeSelfKey", GET, "device", "account");
    expect(2, vm.call(verified, "getRemoteVerificationState", "()I"));
    expect(0, vm.call(first, "getRemoteVerificationState", "()I"));
    insert.run();
    Object replaced = vm.call(manager, "getE2eeSelfKey", GET, "device", "account");
    expect(0, vm.call(replaced, "getRemoteVerificationState", "()I"));
    expect(value, vm.call(replaced, "getKeyValue", "()[B"));

    vm.call(manager, "updateOrInsertE2eeContactKey", "(" + S + S + S + "[B)V", "lookup", "device", "account", new byte[5000]);
    expect(1, vm.call(manager, "updateE2eeContactKeyLocalVerificationState", "(" + S + S + S + "I)Z", "lookup", "device", "account", 1));
    Object contact = vm.call(manager, "getE2eeContactKey", CONTACT, "lookup", "device", "account");
    expect(1, vm.call(contact, "getLocalVerificationState", "()I"));
    expect(0, vm.call(contact, "getRemoteVerificationState", "()I"));
    expect(5000, ((byte[]) vm.call(contact, "getKeyValue", "()[B")).length);
    expect(null, vm.call(manager, "getE2eeContactKey", CONTACT, "other", "device", "account"));
    expect(List.of(contact), vm.call(manager, "getOwnerE2eeContactKeys", "(" + S + ")" + LIST, "lookup"));
    redacted(vm, ((List<?>) vm.call(manager, "getAllE2eeContactKeys", "(" + S + ")" + LIST, "lookup")).get(0));
    for (int result : List.of(1, 0))
      expect(result, vm.call(manager, "removeE2eeContactKey", "(" + S + S + S + ")Z", "lookup", "device", "account"));
    grants.setGranted(List.of(READ));
    fails(vm, "SecurityException", () -> vm.call(manager, "removeE2eeSelfKey", "(" + S + S + ")Z", "device", "account"));
    expect(List.of(replaced), vm.call(manager, "getOwnerE2eeSelfKeys", "()" + LIST));
  }

  public static void main(String[] args) throws Exception {
    var apk = Apk.read(Path.of("testapks/manifest-fixture/manifest-fixture.apk"));
    for (String name : List.of(READ, WRITE)) apk.manifest().startTag("uses-permission", Map.of("android:name", name));
    // Leave a self key in each VM. A second launch of the same package must start empty.
    for (int i = 0; i < 2; i++) {
      Vm vm = new Vm(apk.files(), apk.manifest().packageName());
      try (Database db = vm.framework.database; GuestThreads threads = vm.threads) {
        vm.networkAllowed = vm.network = false;
        vm.framework.manifest = apk.manifest();
        check(vm);
      }
    }
    System.out.println("ContactKeysTest: passed");
  }
}
