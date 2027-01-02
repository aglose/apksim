package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import java.nio.ByteBuffer;
import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.Map;
import java.util.Objects;

/** One app's in-memory contact keys. Lookup strings and key bytes are opaque, with no host address book. */
final class ContactKeys {
  private static final String BASE = "Landroid/provider/E2eeContactKeysManager";
  static final String TYPE = BASE + ";", SELF = BASE + "$E2eeSelfKey;", CONTACT = BASE + "$E2eeContactKey;";
  private static final String S = "Ljava/lang/String;", LIST = "Ljava/util/List;";
  private static final int MAX_BYTES = 5000;

  // Each VM has one owner. Only self keys have a null lookup.
  private record Id(String lookup, String device, String account) {}
  private final Map<Id, Key> keys = new LinkedHashMap<>();

  // An immutable snapshot. ByteBuffer supplies value equality and never escapes into the guest.
  private record Key(String device, String account, String owner, long updated, ByteBuffer bytes,
                     int local, int remote) implements Vm.Data {
    Obj peer(boolean contact, boolean redact) {
      Obj obj = new Obj(contact ? CONTACT : SELF);
      obj.data = redact ? new Key(null, account, owner, -1, null, local, remote) : this;
      return obj;
    }

    @Override public String toString() { return "E2eeKey@" + Integer.toHexString(hashCode()); }
  }

  private static void need(Vm vm, String permission) {
    if (vm.framework.context.permission(permission) != 0)
      throw new Vm.Thrown(new SecurityException("requires " + permission));
  }

  static Object call(Vm vm, String owner, String method, Obj self, Object[] args) {
    if (owner.equals(TYPE)) {
      if (method.equals("getMaxKeySizeBytes()I")) return MAX_BYTES;
      return vm.state(ContactKeys.class, unused -> new ContactKeys()).manager(vm, method, args);
    }
    if (self == null || !(self.data instanceof Key key)) return Platform.MISSING;
    return switch (method) {
      case "getDeviceId()" + S -> key.device;
      case "getAccountId()" + S -> key.account;
      case "getOwnerPackageName()" + S -> key.owner;
      case "getTimeUpdated()J" -> key.updated;
      case "getKeyValue()[B" -> key.bytes == null ? null : key.bytes.array().clone();
      case "getRemoteVerificationState()I" -> key.remote;
      case "getLocalVerificationState()I" -> owner.equals(CONTACT) ? key.local : Platform.MISSING;
      case "getDisplayName()" + S, "getEmailAddress()" + S, "getPhoneNumber()" + S ->
          owner.equals(CONTACT) ? null : Platform.MISSING;
      case "describeContents()I" -> 0;
      default -> Platform.MISSING;
    };
  }

  private static String text(Object value) {
    if (value == null) throw new Vm.Thrown(new NullPointerException());
    return (String) value;
  }

  private static Id id(Object[] a, boolean contact) {
    return contact ? new Id(text(a[0]), text(a[1]), text(a[2])) : new Id(null, text(a[0]), text(a[1]));
  }

  private synchronized Object manager(Vm vm, String method, Object[] a) {
    boolean contact = !method.contains("E2eeSelfKey");
    switch (method) {
      case "getAllE2eeSelfKeys()" + LIST, "getOwnerE2eeSelfKeys()" + LIST,
           "getAllE2eeContactKeys(" + S + ")" + LIST, "getOwnerE2eeContactKeys(" + S + ")" + LIST -> {
        String lookup = contact ? text(a[0]) : null;
        need(vm, "android.permission.READ_CONTACTS");
        var result = new ArrayList<Obj>();
        // Android strips device ID, timestamp and bytes on the all-apps view, even for our own entries.
        boolean redact = method.startsWith("getAll");
        keys.forEach((id, key) -> {
          if (Objects.equals(id.lookup, lookup)) result.add(key.peer(contact, redact));
        });
        return result;
      }
      case "getE2eeSelfKey(" + S + S + ")" + SELF, "getE2eeContactKey(" + S + S + S + ")" + CONTACT -> {
        Id id = id(a, contact);
        need(vm, "android.permission.READ_CONTACTS");
        Key key = keys.get(id);
        return key == null ? null : key.peer(contact, false);
      }
      case "updateOrInsertE2eeSelfKey(" + S + S + "[B)Z", "updateOrInsertE2eeContactKey(" + S + S + S + "[B)V" -> {
        byte[] bytes = (byte[]) a[a.length - 1];
        if (bytes == null) throw new Vm.Thrown(new NullPointerException());
        if (bytes.length == 0 || bytes.length > MAX_BYTES)
          throw new Vm.Thrown(new IllegalArgumentException("invalid key length " + bytes.length));
        Id id = id(a, contact);
        need(vm, "android.permission.WRITE_CONTACTS");
        ByteBuffer value = ByteBuffer.wrap(bytes.clone());
        Key old = keys.get(id);
        boolean same = old != null && old.bytes.equals(value);
        // Verification of a previous value never carries over to a replacement.
        keys.put(id, new Key(id.device, id.account, vm.framework.context.pkg, vm.currentTimeMillis(), value,
            same ? old.local : 0, same ? old.remote : 0));
        return contact ? null : 1;
      }
      case "removeE2eeSelfKey(" + S + S + ")Z", "removeE2eeContactKey(" + S + S + S + ")Z" -> {
        Id id = id(a, contact);
        need(vm, "android.permission.WRITE_CONTACTS");
        return keys.remove(id) == null ? 0 : 1;
      }
      case "updateE2eeSelfKeyRemoteVerificationState(" + S + S + "I)Z",
           "updateE2eeContactKeyLocalVerificationState(" + S + S + S + "I)Z",
           "updateE2eeContactKeyRemoteVerificationState(" + S + S + S + "I)Z",
           "updateE2eeSelfKeyRemoteVerificationState(" + S + S + S + "I)Z",
           "updateE2eeContactKeyLocalVerificationState(" + S + S + S + S + "I)Z",
           "updateE2eeContactKeyRemoteVerificationState(" + S + S + S + S + "I)Z" -> {
        int state = (int) a[a.length - 1];
        if (state < 0 || state > 2) throw new Vm.Thrown(new IllegalArgumentException("invalid verification state"));
        Id id = id(a, contact);
        boolean explicitOwner = a.length == (contact ? 5 : 4);
        String owner = explicitOwner ? text(a[a.length - 2]) : vm.framework.context.pkg;
        need(vm, "android.permission.WRITE_CONTACTS");
        if (explicitOwner) need(vm, "android.permission.WRITE_VERIFICATION_STATE_E2EE_CONTACT_KEYS");
        Key old = keys.get(id);
        if (old == null || !owner.equals(old.owner)) return 0;
        boolean local = method.contains("LocalVerificationState");
        keys.put(id, new Key(old.device, old.account, old.owner, old.updated, old.bytes,
            local ? state : old.local, local ? old.remote : state));
        return 1;
      }
      default -> { return Platform.MISSING; }
    }
  }
}
