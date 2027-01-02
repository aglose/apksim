package dev.apksim;

import java.io.BufferedReader;
import java.io.IOException;
import java.util.ArrayList;
import java.util.Collection;
import java.util.LinkedHashMap;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.function.Function;
import java.util.function.Predicate;
import java.util.function.ToIntFunction;

/**
 * The permissions that a manifest declares, with their groups and trees: an app's or the platform's own. And what the system says
 * about them to an ordinary app that adb installed, from PermissionService of android-17.0.0_r1, for the PackageManager of both engines.
 */
public final class PermissionTable implements Axml.Visitor {
  /** In the flags of every PermissionInfo that the system gives out. */
  public static final int INSTALLED = 1 << 30;
  private static final int HARD = 1 << 2, SOFT = 1 << 3, IMMUTABLE = 1 << 4, DANGEROUS = 1, SIGNATURE = 2, PRIVILEGED = 0x10, VENDOR = 0x8000;
  private static final int SDK = 37, TREE_LIMIT = 32768, ALLOWLISTS = 7, SYSTEM_LIST = 1;
  private static final String ALLOWLISTER = "android.permission.WHITELIST_RESTRICTED_PERMISSIONS";

  /** A permission or a group. Label, icon and description are resources or 0, and {@code text} is a label that is written out. */
  public record Item(String name, String group, int level, int priority, int flags, int label, int icon, int description, String text) {
    /** Before Android 8 an app was told the flags of the level for signature permissions alone. */
    public int level(int targetSdk) { return targetSdk < 26 && (level & 15) != SIGNATURE ? level & 15 : level; }
  }

  public final Map<String, Item> permissions = new LinkedHashMap<>(), groups = new LinkedHashMap<>();
  public final Set<String> trees = new LinkedHashSet<>();
  private final ToIntFunction<String> number;
  private boolean platform;

  /** To be told of a manifest's tags. {@code number} reads an attribute that is no text, or null for 0. */
  public PermissionTable(ToIntFunction<String> number) { this.number = number; }

  /** From a manifest whose numbers are written out. */
  public PermissionTable(byte[] manifest) {
    this(PermissionTable::plain);
    Axml.parse(manifest, Integer.MAX_VALUE, false, this);
  }

  /** The platform's, as scripts/art-framework-table.py lists them. */
  public PermissionTable(BufferedReader list) throws IOException {
    this(PermissionTable::plain);
    Map<String, Item> into = permissions;
    for (String line; (line = list.readLine()) != null; ) {
      if (line.equals("groups")) into = groups;
      if (!line.startsWith(" ")) continue;
      String[] part = line.strip().split(" ");
      into.put(part[0], new Item(part[0], part[1].equals("-") ? null : part[1], level(plain(part[2])), plain(part[3]), plain(part[4]),
          plain(part[5]), plain(part[6]), plain(part[7]), null));
    }
  }

  private static int plain(String value) {
    try {
      return value == null ? 0 : value.startsWith("@0x") ? Integer.parseUnsignedInt(value.substring(3), 16) : Long.decode(value).intValue();
    } catch (NumberFormatException notANumber) {
      return 0;
    }
  }

  private static int resource(String value) { return value != null && value.startsWith("@0x") ? plain(value) : 0; }

  @Override
  public void startTag(String tag, Map<String, String> attrs) {
    String name = attrs.get("android:name");
    if (tag.equals("manifest")) platform = "android".equals(attrs.get("package"));
    if (name == null || !tag.startsWith("permission")) return;
    name = name.trim();
    if (tag.equals("permission-tree")) trees.add(name);
    if (!tag.equals("permission") && !tag.equals("permission-group")) return;
    String last = attrs.get("android:maxSdkVersion"), group = attrs.get("android:permissionGroup"), label = attrs.get("android:label");
    if (last != null && number.applyAsInt(last) < SDK) return;
    int level = number.applyAsInt(attrs.get("android:protectionLevel"));
    int flags = number.applyAsInt(attrs.get(tag.equals("permission") ? "android:permissionFlags" : "android:permissionGroupFlags"));
    if (!platform || (level & 15) != DANGEROUS) flags &= ~(HARD | SOFT);
    (tag.equals("permission") ? permissions : groups).put(name, new Item(name, group == null || resource(group) != 0 ? null : group, level(level),
        number.applyAsInt(attrs.get("android:priority")), flags, resource(label), resource(attrs.get("android:icon")),
        resource(attrs.get("android:description")), resource(label) != 0 ? null : label));
  }

  /** As PermissionInfo.fixProtectionLevel. */
  public static int level(int level) {
    if (level == 3) level = SIGNATURE | PRIVILEGED; // signatureOrSystem
    return (level & PRIVILEGED) == 0 ? level & ~VENDOR : level;
  }

  /**
   * The groups a phone puts the platform's permissions in. The manifest does not say: the app that asks for permissions does
   * (PermissionMapping of android-17.0.0_r1). Not here: Android XR's, and HEALTH, whose permissions are another app's.
   */
  private static final Map<String, List<String>> PLATFORM_GROUPS = new LinkedHashMap<>();

  private static void group(String group, String... names) {
    PLATFORM_GROUPS.put("android.permission-group." + group, java.util.Arrays.stream(names).map(n -> n.contains(".") ? n : "android.permission." + n).toList());
  }

  static {
    group("CONTACTS", "READ_CONTACTS", "WRITE_CONTACTS", "GET_ACCOUNTS");
    group("CALENDAR", "READ_CALENDAR", "WRITE_CALENDAR");
    group("SMS", "SEND_SMS", "RECEIVE_SMS", "READ_SMS", "RECEIVE_MMS", "RECEIVE_WAP_PUSH", "READ_CELL_BROADCASTS");
    group("STORAGE", "READ_EXTERNAL_STORAGE", "WRITE_EXTERNAL_STORAGE");
    group("READ_MEDIA_AURAL", "READ_MEDIA_AUDIO");
    group("READ_MEDIA_VISUAL", "READ_MEDIA_IMAGES", "READ_MEDIA_VIDEO", "ACCESS_MEDIA_LOCATION", "READ_MEDIA_VISUAL_USER_SELECTED");
    group("LOCATION", "ACCESS_FINE_LOCATION", "ACCESS_COARSE_LOCATION", "ACCESS_BACKGROUND_LOCATION");
    group("NEARBY_DEVICES", "BLUETOOTH_ADVERTISE", "BLUETOOTH_CONNECT", "BLUETOOTH_SCAN", "UWB_RANGING", "NEARBY_WIFI_DEVICES", "RANGING",
        "ACCESS_LOCAL_NETWORK");
    group("CALL_LOG", "READ_CALL_LOG", "WRITE_CALL_LOG", "PROCESS_OUTGOING_CALLS");
    group("PHONE", "READ_PHONE_STATE", "READ_PHONE_NUMBERS", "CALL_PHONE", "com.android.voicemail.permission.ADD_VOICEMAIL", "USE_SIP",
        "ANSWER_PHONE_CALLS", "ACCEPT_HANDOVER");
    group("MICROPHONE", "RECORD_AUDIO", "RECORD_BACKGROUND_AUDIO");
    group("ACTIVITY_RECOGNITION", "ACTIVITY_RECOGNITION");
    group("CAMERA", "CAMERA", "BACKGROUND_CAMERA");
    group("NOTIFICATIONS", "POST_NOTIFICATIONS");
  }

  /** PackageManager.getPlatformPermissionsForGroup. */
  public static List<String> inGroup(String group) { return new ArrayList<>(PLATFORM_GROUPS.getOrDefault(group, List.of())); }

  /** PackageManager.getGroupOfPlatformPermission. */
  public static String groupOf(String permission) {
    for (var each : PLATFORM_GROUPS.entrySet()) if (each.getValue().contains(permission)) return each.getKey();
    return null;
  }

  /**
   * Refuses getWhitelistedRestrictedPermissions what it refuses an app that no installer's permission or record helps. The lists are empty for
   * what is left: another package than one {@code installed} knows, or no list at all.
   */
  public static void allowlist(String packageName, int lists, Predicate<String> installed) {
    if (packageName == null) throw new IllegalArgumentException("packageName cannot be null");
    if ((lists & ALLOWLISTS) != lists) {
      throw new IllegalArgumentException("Requested flags 0x" + Integer.toHexString(lists) + ", but only 0x" + ALLOWLISTS + " are allowed");
    }
    if (lists == 0 || !installed.test(packageName)) return;
    throw new SecurityException((lists & SYSTEM_LIST) != 0 ? "Querying system allowlist requires " + ALLOWLISTER
        : "Querying upgrade or installer allowlist requires being installer on record or " + ALLOWLISTER);
  }

  /** The same for addWhitelistedRestrictedPermission and removeWhitelistedRestrictedPermission, which change nothing when they return. */
  public static void allowlist(String packageName, String permission, Function<String, Item> known, int lists, boolean add, Predicate<String> installed) {
    if (permission == null) throw new IllegalArgumentException("permissionName cannot be null");
    Item item = known.apply(permission);
    if (item == null) return;
    if ((item.flags & (HARD | SOFT)) != 0 && (item.flags & IMMUTABLE) != 0) {
      throw new SecurityException("Cannot modify allowlist of an immutably restricted permission: " + permission);
    }
    allowlist(packageName, lists, installed);
    if (add && Integer.bitCount(lists) != 1) throw new IllegalArgumentException();
  }

  /** What setAutoRevokeWhitelisted and isAutoRevokeWhitelisted say of any package, to any app but its installer. */
  public static SecurityException autoRevoke(String packageName) {
    java.util.Objects.requireNonNull(packageName);
    return new SecurityException("Caller must either hold android.permission.WHITELIST_AUTO_REVOKE_PERMISSIONS or be the installer on record");
  }

  /** What an app with a permission tree in its manifest adds to it at run time. {@code I} is an engine's PermissionInfo. */
  public static final class Added<I> {
    private record One<I>(I info, int size) {}
    private final Map<String, One<I>> added = new LinkedHashMap<>();
    private final PermissionTable app;
    private final int uid;

    public Added(PermissionTable app, int uid) {
      this.app = app;
      this.uid = uid;
    }

    private void enforceTree(String name) {
      for (String tree : app.trees) if (name.startsWith(tree + ".")) return;
      throw new SecurityException("Calling UID " + uid + " is not allowed to add to or remove from the permission tree");
    }

    private void enforceDynamic(String name) {
      if (app.permissions.containsKey(name)) throw new SecurityException("Not allowed to modify non-dynamic permission " + name);
    }

    /** False when it was there, which {@code info} then replaces. {@code label} and {@code description}: those written out, or null. */
    public synchronized boolean add(String name, int labelRes, CharSequence label, CharSequence description, I info) {
      if (name == null) throw new IllegalArgumentException("permissionName cannot be null");
      if (labelRes == 0 && label == null) throw new SecurityException("Label must be specified in permission");
      enforceTree(name);
      int size = name.length() + (label == null ? 0 : label.length()) + (description == null ? 0 : description.length()), all = size;
      for (One<I> each : added.values()) all += each.size;
      for (Item each : app.permissions.values()) all += each.name.length() + (each.text == null ? 0 : each.text.length());
      if (all > TREE_LIMIT) throw new SecurityException("Permission tree size cap exceeded");
      enforceDynamic(name);
      return added.put(name, new One<>(info, size)) == null;
    }

    public synchronized void remove(String name) {
      enforceTree(java.util.Objects.requireNonNull(name));
      enforceDynamic(name);
      added.remove(name);
    }

    public synchronized I get(String name) {
      One<I> one = added.get(name);
      return one == null ? null : one.info;
    }

    public synchronized Collection<I> all() { return added.values().stream().map(One::info).toList(); }
  }
}
