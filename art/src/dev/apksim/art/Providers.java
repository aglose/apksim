package dev.apksim.art;

import dev.apksim.ArtManifest.Info;
import dev.apksim.ArtManifest.Kind;
import dev.apksim.art.Vm.Obj;
import java.io.ByteArrayInputStream;
import java.io.FileNotFoundException;
import java.io.IOException;
import java.util.ArrayList;
import java.util.Comparator;
import java.util.HashMap;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.Objects;

/** ContentProvider startup, ContentResolver and ContentProviderClient. An app reaches its own providers and the guest's media. */
final class Providers {
  static final String PROVIDER = "Landroid/content/ContentProvider;", RESOLVER = "Landroid/content/ContentResolver;";
  static final String CLIENT = "Landroid/content/ContentProviderClient;", VALUES = "Landroid/content/ContentValues;";
  private static final String S = "Ljava/lang/String;", U = GuestUri.TYPE, B = "Landroid/os/Bundle;", SIGNAL = "Landroid/os/CancellationSignal;";
  private static final String CURSOR = "Landroid/database/Cursor;", PFD = Descriptors.PFD, ASSET = Descriptors.ASSET;
  private static final String INFO = "Landroid/content/pm/ProviderInfo;", CONTEXT = "Landroid/content/Context;";
  private static final String QUERY = "(" + U + "[" + S + S + "[" + S + S + ")" + CURSOR;
  private static final String QUERY_BUNDLE = "(" + U + "[" + S + B + SIGNAL + ")" + CURSOR;

  /** The device's own collections and who may read them. They are empty: it has no contacts, appointments, calls or messages. */
  private static final Map<String, String> PERSONAL = Map.of("com.android.contacts", "android.permission.READ_CONTACTS", "com.android.calendar", "android.permission.READ_CALENDAR",
      "call_log", "android.permission.READ_CALL_LOG", "sms", "android.permission.READ_SMS", "mms", "android.permission.READ_SMS", "mms-sms", "android.permission.READ_SMS");

  private record State(Obj context, Obj info) {}
  private final Map<String, Obj> running = new HashMap<>(); // by class name
  private final Map<String, Integer> persisted = new LinkedHashMap<>(), granted = new HashMap<>();

  synchronized List<Obj> all() { return new ArrayList<>(running.values()); }

  static Providers of(Vm vm) { return vm.state(Providers.class, v -> new Providers()); }

  /** What a picker's answer lets the app keep. */
  synchronized void grant(Intents answer) {
    if ((answer.flags & 0x40) == 0) return; // PERSISTABLE
    grant(answer.data, answer.flags);
    if (answer.clip != null) for (Obj item : ((Clips.Clip) answer.clip.data).items())
      grant(GuestUri.of(((Clips.Item) item.data).uri()), answer.flags);
  }

  private void grant(GuestUri uri, int flags) {
    if (uri == null) return;
    // The intent has one set of flags for every file. Only the device's files can be written in a mixed pick.
    int modes = flags & (SystemApps.PICKED.equals(uri.authority()) ? 1 : 3);
    granted.merge(uri.text(), modes, (x, y) -> x | y);
  }

  /** Before Application.onCreate: every enabled provider of this process, highest initOrder first. */
  static void start(Vm vm) {
    var manifest = vm.framework.manifest;
    if (manifest == null) return;
    String current = Processes.name(vm);
    List<Info> own = new ArrayList<>();
    for (Info info : manifest.components(Kind.PROVIDER))
      if (Packages.of(vm).enabled(info) && info.process().equals(current)) own.add(info);
    own.sort(Comparator.comparingInt(i -> -i.number("initOrder", 0)));
    for (Info info : own) create(vm, info);
  }

  private static Obj create(Vm vm, Info info) {
    Providers all = of(vm);
    Obj provider = Factory.make(vm, Kind.PROVIDER, info.name(), null);
    synchronized (all) { all.running.put(info.name(), provider); }
    vm.call(provider, "attachInfo", "(" + CONTEXT + INFO + ")V", vm.framework.app, Packages.info(vm, info, 0x80));
    return provider;
  }

  /** Only a multiprocess provider can be made on demand outside its declared process. */
  private static boolean local(Vm vm, Info info) {
    return info.process().equals(Processes.name(vm)) || info.flag("multiprocess", false);
  }

  /** Also used when another process asks this one for a provider binder. */
  static Obj findLocal(Vm vm, String authority) {
    if (TestStorageProvider.handles(vm, authority)) return TestStorageProvider.provider(vm, authority);
    Info info = Packages.provider(vm, authority);
    if (info == null) return SystemApps.provider(vm, authority);
    if (!Packages.of(vm).enabled(info) || !local(vm, info)) return null;
    Providers all = of(vm);
    synchronized (all) {
      Obj known = all.running.get(info.name());
      if (known != null) return known;
    }
    return create(vm, info);
  }

  private static Info remoteInfo(Vm vm, String authority) {
    Info info = Packages.provider(vm, authority);
    return info != null && Packages.of(vm).enabled(info) && !local(vm, info) ? info : null;
  }

  private static Obj remote(Vm vm, String authority) {
    if (vm.processes == null) return null;
    Info info = remoteInfo(vm, authority);
    return info == null ? null : vm.processes.remoteProvider(info.process(), authority);
  }

  static String type(Vm vm, GuestUri uri) {
    Obj remote = remote(vm, uri.authority());
    if (remote != null) return (String) vm.processes.invokeRemoteProvider(remote, "getType", new Object[]{GuestUri.peer(uri)});
    Obj provider = findLocal(vm, uri.authority());
    if (provider != null) return (String) vm.call(provider, "getType", "(" + U + ")" + S, GuestUri.peer(uri));
    return "media".equals(uri.authority()) ? GuestMedia.type(vm, uri) : null;
  }

  /** A local clip supplies text through its asset descriptor. Other addresses are pasted as they are. */
  static Object text(Vm vm, Obj peer) {
    GuestUri uri = GuestUri.of(peer);
    try {
      Object asset;
      switch (String.valueOf(uri.scheme())) {
        case "content" -> asset = typedAsset(vm, uri, new Object[]{peer, "text/*", null});
        case "file" -> asset = asset(vm, peer, "r");
        case "android.resource" -> { return ""; }
        default -> { return uri.text(); }
      }
      if (asset == null) return "";
      try { // The provider may share only a slice of the file.
        Object in = vm.call(asset, "createInputStream", "()Ljava/io/FileInputStream;");
        return new String((byte[]) vm.call(in, "readAllBytes", "()[B"), java.nio.charset.StandardCharsets.UTF_8);
      } finally { vm.call(asset, "close", "()V"); }
    } catch (Vm.Thrown e) { return ""; }
  }

  static Object call(Vm vm, String owner, String method, Obj self, Object[] a) {
    if (owner.equals(PROVIDER)) return provider(vm, method, self, a);
    if (self == null) return statics(vm, method, a);
    if (owner.equals(CLIENT)) return client(vm, method, self, a);
    return resolver(vm, method, a);
  }

  private static Vm.Thrown absent(String message) { return new Vm.Thrown(new FileNotFoundException(message)); }

  private static Object provider(Vm vm, String method, Obj self, Object[] a) {
    if (self == null) return Platform.MISSING;
    State state = self.data instanceof State s ? s : null;
    switch (method) {
      case "<init>()V" -> { return null; }
      case "attachInfo(" + CONTEXT + INFO + ")V" -> {
        if (state == null) {
          self.data = new State((Obj) a[0], (Obj) a[1]);
          vm.call(self, "onCreate", "()Z");
        }
        return null;
      }
      case "getContext()" + CONTEXT -> { return state == null ? null : state.context; }
      case "requireContext()" + CONTEXT -> {
        if (state == null) throw new Vm.Thrown(new IllegalStateException("Cannot find context from the provider."));
        return state.context;
      }
      case "getCallingPackage()" + S, "getCallingPackageUnchecked()" + S -> { return vm.framework.context.pkg; }
      case "getCallingAttributionTag()" + S -> { return null; }
      case "getReadPermission()" + S -> { return state == null || state.info == null ? null : Beans.value(state.info, "readPermission", S); }
      case "getWritePermission()" + S -> { return state == null || state.info == null ? null : Beans.value(state.info, "writePermission", S); }
      case "query(" + U + "[" + S + S + "[" + S + S + SIGNAL + ")" + CURSOR -> {
        return vm.call(self, "query", QUERY, a[0], a[1], a[2], a[3], a[4]);
      }
      case "query" + QUERY_BUNDLE -> {
        Map<String, Object> args = Extras.values((Obj) a[2]);
        String order = (String) args.get("android:query-arg-sql-sort-order");
        if (order == null && args.get("android:query-arg-sort-columns") instanceof String[] columns) {
          order = String.join(", ", columns);
          Object direction = args.get("android:query-arg-sort-direction");
          if (direction instanceof Integer d) order += d == 0 ? " ASC" : " DESC";
        }
        return vm.call(self, "query", "(" + U + "[" + S + S + "[" + S + S + SIGNAL + ")" + CURSOR, a[0], a[1],
            args.get("android:query-arg-sql-selection"), args.get("android:query-arg-sql-selection-args"), order, a[3]);
      }
      case "insert(" + U + VALUES + B + ")" + U -> { return vm.call(self, "insert", "(" + U + VALUES + ")" + U, a[0], a[1]); }
      case "update(" + U + VALUES + B + ")I" -> {
        Map<String, Object> args = Extras.values((Obj) a[2]);
        return vm.call(self, "update", "(" + U + VALUES + S + "[" + S + ")I", a[0], a[1],
            args.get("android:query-arg-sql-selection"), args.get("android:query-arg-sql-selection-args"));
      }
      case "delete(" + U + B + ")I" -> {
        Map<String, Object> args = Extras.values((Obj) a[1]);
        return vm.call(self, "delete", "(" + U + S + "[" + S + ")I", a[0],
            args.get("android:query-arg-sql-selection"), args.get("android:query-arg-sql-selection-args"));
      }
      case "bulkInsert(" + U + "[" + VALUES + ")I" -> {
        Object[] rows = (Object[]) a[1];
        for (Object row : rows) vm.call(self, "insert", "(" + U + VALUES + ")" + U, a[0], row);
        return rows.length;
      }
      case "applyBatch(Ljava/util/ArrayList;)[Landroid/content/ContentProviderResult;" -> {
        return vm.callStatic("Landroid/content/ContentProviderOperation;", "all", "(" + PROVIDER + "Ljava/util/ArrayList;)[Landroid/content/ContentProviderResult;", self, a[0]);
      }
      case "applyBatch(" + S + "Ljava/util/ArrayList;)[Landroid/content/ContentProviderResult;" -> {
        return vm.call(self, "applyBatch", "(Ljava/util/ArrayList;)[Landroid/content/ContentProviderResult;", a[1]);
      }
      case "call(" + S + S + S + B + ")" + B -> { return vm.call(self, "call", "(" + S + S + B + ")" + B, a[1], a[2], a[3]); }
      case "call(" + S + S + B + ")" + B, "getStreamTypes(" + U + S + ")[" + S, "getTypeAnonymous(" + U + ")" + S,
           "canonicalize(" + U + ")" + U, "uncanonicalize(" + U + ")" + U -> { return null; }
      case "refresh(" + U + B + SIGNAL + ")Z" -> { return 0; }
      case "openFile(" + U + S + ")" + PFD -> { throw absent("No files supported by provider at " + GuestUri.of(a[0]).text()); }
      case "openFile(" + U + S + SIGNAL + ")" + PFD -> { return vm.call(self, "openFile", "(" + U + S + ")" + PFD, a[0], a[1]); }
      case "openAssetFile(" + U + S + ")" + ASSET -> {
        return Descriptors.asset((Obj) vm.call(self, "openFile", "(" + U + S + ")" + PFD, a[0], a[1]), 0, -1);
      }
      case "openAssetFile(" + U + S + SIGNAL + ")" + ASSET -> { return vm.call(self, "openAssetFile", "(" + U + S + ")" + ASSET, a[0], a[1]); }
      case "openTypedAssetFile(" + U + S + B + ")" + ASSET -> {
        if (a[1].equals("*/*")) return vm.call(self, "openAssetFile", "(" + U + S + ")" + ASSET, a[0], "r");
        String base = (String) vm.call(self, "getType", "(" + U + ")" + S, a[0]);
        if (base == null || !fits(base, (String) a[1])) throw absent("Can't open " + GuestUri.of(a[0]).text() + " as type " + a[1]);
        return vm.call(self, "openAssetFile", "(" + U + S + ")" + ASSET, a[0], "r");
      }
      case "openTypedAssetFile(" + U + S + B + SIGNAL + ")" + ASSET -> {
        return vm.call(self, "openTypedAssetFile", "(" + U + S + B + ")" + ASSET, a[0], a[1], a[2]);
      }
      // Called at process events the guest never sees as a provider: shutdown for tests, memory and configuration changes.
      case "shutdown()V", "onLowMemory()V", "onTrimMemory(I)V", "onConfigurationChanged(Landroid/content/res/Configuration;)V" -> { return null; }
    }
    return Platform.MISSING;
  }

  private static boolean fits(String type, String wanted) {
    return wanted.equals(type) || wanted.endsWith("/*") && type.startsWith(wanted.substring(0, wanted.length() - 1));
  }

  private static Object statics(Vm vm, String method, Object[] a) {
    return switch (method) {
      // Account sync does not run in the guest: no accounts, no sync adapters.
      case "getSyncAdapterTypes()[Landroid/content/SyncAdapterType;" -> Interpreter.newArray(vm, "[Landroid/content/SyncAdapterType;", 0);
      case "getMasterSyncAutomatically()Z", "getSyncAutomatically(Landroid/accounts/Account;" + S + ")Z",
           "isSyncActive(Landroid/accounts/Account;" + S + ")Z" -> 0;
      case "isSyncPending(Landroid/accounts/Account;" + S + ")Z" -> { syncStats(vm); yield 0; }
      case "getCurrentSyncs()Ljava/util/List;" -> { syncStats(vm); yield new ArrayList<>(); }
      case "requestSync(Landroid/content/SyncRequest;)V", "cancelSync(Landroid/content/SyncRequest;)V" -> {
        if (a[0] == null) throw new Vm.Thrown(new NullPointerException("request"));
        yield null;
      }
      // A status listener is taken and never called.
      case "addStatusChangeListener(ILandroid/content/SyncStatusObserver;)Ljava/lang/Object;" -> {
        if (a[1] == null) throw new Vm.Thrown(new IllegalArgumentException("you passed in a null callback"));
        yield vm.allocate("Ljava/lang/Object;");
      }
      case "removeStatusChangeListener(Ljava/lang/Object;)V" -> {
        if (a[0] == null) throw new Vm.Thrown(new IllegalArgumentException("you passed in a null handle"));
        yield null;
      }
      default -> Platform.MISSING;
    };
  }

  private static void syncStats(Vm vm) {
    if (vm.framework.context.permission("android.permission.READ_SYNC_STATS") != 0)
      throw new Vm.Thrown(new SecurityException("no permission to read the sync stats"));
  }

  private record RemoteClient(String authority, Obj binder) {}

  private static Obj client(Vm vm, Object[] a) {
    String authority = a[0] instanceof String s ? s : GuestUri.of(a[0]).authority();
    Obj remote = remote(vm, authority);
    if (remote != null) {
      Obj out = new Obj(CLIENT);
      out.data = new RemoteClient(authority, remote);
      return out;
    }
    Obj provider = findLocal(vm, authority);
    if (provider == null) return null;
    Obj out = new Obj(CLIENT);
    out.data = provider;
    return out;
  }

  /** PROVIDER's call, whose Bundle and answer are not shared with a plugin in the guest. */
  private static Object ask(Vm vm, Obj provider, String signature, Object... a) {
    GuestPlugins.Installed plugins = vm.framework.guestPlugins;
    if (plugins == null) return vm.call(provider, "call", signature, a);
    Obj reader = vm.loaders.defining(provider.type);
    Object[] own = a.clone();
    own[a.length - 1] = plugins.crossing((Obj) a[a.length - 1], reader);
    return plugins.crossing((Obj) vm.call(provider, "call", signature, own), reader);
  }

  private static Object client(Vm vm, String method, Obj self, Object[] a) {
    boolean isRemote = vm.processes != null && self.data instanceof RemoteClient;
    switch (method) {
      case "close()Z", "release()Z" -> { boolean open = self.data != null; self.data = null; return open ? 1 : 0; }
      case "close()V" -> { self.data = null; return null; }
      case "getLocalContentProvider()" + PROVIDER -> { return isRemote ? null : self.data; }
    }
    if (self.data == null) throw new Vm.Thrown(new IllegalStateException("client is closed"));
    int open = method.indexOf('(');
    String name = method.substring(0, open);
    if (isRemote) {
      RemoteClient c = (RemoteClient) self.data;
      // ContentProviderClient already knows the authority that ContentResolver takes as an argument.
      if (name.equals("call") && a.length == 3) a = new Object[]{c.authority, a[0], a[1], a[2]};
      if (name.equals("applyBatch") && a.length == 1) a = new Object[]{c.authority, a[0]};
      return vm.processes.invokeRemoteProvider(c.binder, name, a);
    }
    return switch (name) {
      case "query", "insert", "update", "delete", "bulkInsert", "getType", "getStreamTypes", "canonicalize", "uncanonicalize", "refresh",
          "openFile", "openAssetFile", "applyBatch" -> vm.call(self.data, name, method.substring(open), a);
      case "call" -> ask(vm, (Obj) self.data, method.substring(open), a);
      case "openTypedAssetFile", "openTypedAssetFileDescriptor" -> vm.call(self.data, "openTypedAssetFile", method.substring(open), a);
      default -> Platform.MISSING;
    };
  }

  /** A parcel descriptor for a content, file or resource address. */
  private static Obj open(Vm vm, Object peer, String mode) {
    Obj asset = asset(vm, peer, mode);
    if (asset == null) throw absent("Provider returned null for " + GuestUri.of(peer).text());
    return (Obj) vm.call(asset, "getParcelFileDescriptor", "()" + PFD);
  }

  private static Obj asset(Vm vm, Object peer, String mode) {
    GuestUri uri = GuestUri.of(Objects.requireNonNull(peer));
    String scheme = Objects.toString(uri.scheme(), "");
    switch (scheme) {
      case "file" -> { return Descriptors.asset(Descriptors.open(vm, vm.storage.file(uri.path()), Descriptors.parse(mode)), 0, -1); }
      case "content" -> {
        Obj remote = remote(vm, uri.authority());
        if (remote != null)
          return (Obj) vm.processes.invokeRemoteProvider(remote, "openAssetFile", new Object[]{peer, mode});
        Obj provider = findLocal(vm, uri.authority());
        if (provider != null)
          return (Obj) vm.call(provider, "openAssetFile", "(" + U + S + SIGNAL + ")" + ASSET, peer, mode, null);
        if ("media".equals(uri.authority())) {
          return GuestMedia.openAsset(vm, uri, mode);
        }
        throw absent("No content provider: " + uri.text());
      }
      default -> throw absent("Not a file or content address: " + uri.text());
    }
  }

  private static Object typedAsset(Vm vm, GuestUri uri, Object[] a) {
    Obj remote = remote(vm, uri.authority());
    if (remote != null) return vm.processes.invokeRemoteProvider(remote, "openTypedAssetFile", a);
    Obj provider = findLocal(vm, uri.authority());
    if (provider != null) return vm.call(provider, "openTypedAssetFile", "(" + U + S + B + SIGNAL + ")" + ASSET, a[0], a[1], a[2], null);
    if ("media".equals(uri.authority()) && !"*/*".equals(a[1])) {
      String type = GuestMedia.type(vm, uri);
      if (type == null || !fits(type, (String) a[1])) throw absent("Can't open " + uri.text() + " as type " + a[1]);
    }
    return asset(vm, a[0], "r");
  }

  private static Object input(Vm vm, Object peer) {
    GuestUri uri = GuestUri.of(Objects.requireNonNull(peer, "uri"));
    if ("android.resource".equals(uri.scheme())) {
      if (!vm.framework.context.pkg.equals(uri.authority())) throw absent("No package found for authority: " + uri.text());
      List<String> path = uri.segments();
      int id = 0;
      if (path.size() == 1) {
        try { id = Integer.parseInt(path.get(0)); } catch (NumberFormatException e) { throw absent("Single path segment is not a resource ID: " + uri.text()); }
      } else if (path.size() == 2) id = vm.resources.identifier(path.get(1), path.get(0), uri.authority());
      if (id == 0) throw absent("No resource found for: " + uri.text());
      return vm.call(vm.framework.context.instance("Landroid/content/res/Resources;"), "openRawResource", "(I)Ljava/io/InputStream;", id);
    }
    Obj asset = asset(vm, peer, "r");
    return asset == null ? null : vm.call(asset, "createInputStream", "()Ljava/io/FileInputStream;");
  }

  private static Object resolver(Vm vm, String method, Object[] a) {
    int open = method.indexOf('(');
    String name = method.substring(0, open), signature = method.substring(open);
    GuestUri uri = a.length > 0 && signature.startsWith("(" + U) ? GuestUri.of(Objects.requireNonNull(a[0], "uri")) : null;
    switch (name) {
      case "query" -> {
        Obj remote = remote(vm, uri.authority());
        if (remote != null) return vm.processes.invokeRemoteProvider(remote, "query", a);
        Obj provider = findLocal(vm, uri.authority());
        if (provider != null) {
          if (signature.equals(QUERY)) return vm.call(provider, name, "(" + U + "[" + S + S + "[" + S + S + SIGNAL + ")" + CURSOR, a[0], a[1], a[2], a[3], a[4], null);
          return vm.call(provider, name, signature, a);
        }
        if ("media".equals(uri.authority())) return GuestMedia.query(vm, a.length == 6 ? java.util.Arrays.copyOf(a, 5) : a);
        String wanted = PERSONAL.get(uri.authority());
        if (wanted == null) return null; // as a phone answers for an authority nobody has
        if (vm.framework.context.permission(wanted) != 0)
          throw new Vm.Thrown(new SecurityException("Permission Denial: opening provider of " + uri.authority() + " requires " + wanted));
        Object[] columns = a[1] == null ? new Object[]{"_id"} : (Object[]) a[1];
        Object[] names = (Object[]) Interpreter.newArray(vm, "[" + S, columns.length);
        System.arraycopy(columns, 0, names, 0, columns.length);
        return vm.construct("Landroid/database/MatrixCursor;", "([" + S + ")V", (Object) names);
      }
      case "insert", "delete", "update", "bulkInsert" -> {
        Obj remote = remote(vm, uri.authority());
        if (remote != null) return vm.processes.invokeRemoteProvider(remote, name, a);
        Obj provider = findLocal(vm, uri.authority());
        if (provider != null) return vm.call(provider, name, signature, a);
        if ("media".equals(uri.authority())) {
          return switch (name) {
            case "insert" -> GuestMedia.insert(vm, a);
            case "update" -> GuestMedia.update(vm, a);
            case "delete" -> GuestMedia.delete(vm, a);
            case "bulkInsert" -> {
              Object[] values = (Object[]) a[1];
              int n = 0;
              for (Object v : values) { if (GuestMedia.insert(vm, new Object[]{a[0], v}) != null) n++; }
              yield n;
            }
            default -> Platform.MISSING;
          };
        }
        throw new Vm.Thrown(new IllegalArgumentException("Unknown URL " + uri.text()));
      }
      case "getType" -> { return "android.resource".equals(uri.scheme()) || !"content".equals(uri.scheme()) ? null : type(vm, uri); }
      case "getStreamTypes" -> {
        Obj remote = remote(vm, uri.authority());
        if (remote != null) return vm.processes.invokeRemoteProvider(remote, name, a);
        Obj provider = findLocal(vm, uri.authority());
        return provider == null ? null : vm.call(provider, name, signature, a);
      }
      case "canonicalize", "uncanonicalize", "refresh" -> {
        Obj remote = remote(vm, uri.authority());
        if (remote != null) return vm.processes.invokeRemoteProvider(remote, name, a);
        Obj provider = findLocal(vm, uri.authority());
        return provider == null ? name.equals("refresh") ? (Object) 0 : null : vm.call(provider, name, signature, a);
      }
      case "call" -> {
        boolean byUri = uri != null;
        String authority = byUri ? uri.authority() : (String) a[0];
        Obj remote = remote(vm, authority);
        if (remote != null) return vm.processes.invokeRemoteProvider(remote, "call", a);
        Obj provider = findLocal(vm, authority);
        if (provider == null) {
          // The authority exists, but in single-process mode there is no process to answer the call.
          if (vm.processes == null && remoteInfo(vm, authority) != null) return null;
          if ("media".equals(authority)) return GuestMedia.call(vm, (String) a[1], (String) a[2], (Obj) a[3]);
          throw new Vm.Thrown(new IllegalArgumentException("Unknown authority " + authority));
        }
        return ask(vm, provider, "(" + S + S + S + B + ")" + B, authority, a[1], a[2], a[3]);
      }
      case "applyBatch" -> {
        Obj remote = remote(vm, (String) a[0]);
        if (remote != null) return vm.processes.invokeRemoteProvider(remote, "applyBatch", a);
        Obj provider = findLocal(vm, (String) a[0]);
        if (provider == null) throw new Vm.Thrown(new IllegalArgumentException("Unknown authority " + a[0]));
        return vm.call(provider, "applyBatch", "(" + S + "Ljava/util/ArrayList;)[Landroid/content/ContentProviderResult;", a[1]);
      }
      case "openInputStream" -> { return input(vm, a[0]); }
      case "loadThumbnail" -> {
        Obj full = null;
        GuestUri thumbUri = GuestUri.of(Objects.requireNonNull(a[0], "uri"));
        String mime = "content".equals(thumbUri.scheme()) && "media".equals(thumbUri.authority()) ? GuestMedia.type(vm, thumbUri) : null;
        if (mime != null && mime.startsWith("video/")) {
          String videoPath = GuestMedia.path(vm, thumbUri);
          if (videoPath == null) throw new Vm.Thrown(new java.io.FileNotFoundException("No video at " + thumbUri.text()));
          Obj mmr = vm.construct("Landroid/media/MediaMetadataRetriever;");
          try {
            vm.call(mmr, "setDataSource", "(Ljava/lang/String;)V", videoPath);
            full = (Obj) vm.call(mmr, "getFrameAtTime", "(J)Landroid/graphics/Bitmap;", 0L);
          } finally {
            vm.call(mmr, "release", "()V");
          }
        } else {
          full = (Obj) vm.callStatic("Landroid/graphics/BitmapFactory;", "decodeStream", "(Ljava/io/InputStream;)Landroid/graphics/Bitmap;", input(vm, a[0]));
        }
        if (full == null) throw new Vm.Thrown(new java.io.IOException("Failed to create image decoder: " + a[0]));
        var image = Bitmaps.image(full);
        int reqW = Math.max(1, (int) vm.call(a[1], "getWidth", "()I"));
        int reqH = Math.max(1, (int) vm.call(a[1], "getHeight", "()I"));
        double scale = Math.min(1.0, Math.min((double) reqW / image.getWidth(), (double) reqH / image.getHeight()));
        int tw = Math.max(1, (int) Math.round(image.getWidth() * scale));
        int th = Math.max(1, (int) Math.round(image.getHeight() * scale));
        return scale >= 1.0 ? full : Bitmaps.peer(vm, Bitmaps.scaled(image, tw, th, true));
      }
      case "openOutputStream" -> {
        Obj asset = asset(vm, a[0], a.length > 1 ? (String) a[1] : "w");
        return asset == null ? null : vm.call(asset, "createOutputStream", "()Ljava/io/FileOutputStream;");
      }
      case "openFileDescriptor", "openFile" -> { return open(vm, a[0], (String) a[1]); }
      case "openAssetFileDescriptor", "openAssetFile" -> { return asset(vm, a[0], (String) a[1]); }
      case "openTypedAssetFileDescriptor", "openTypedAssetFile" -> { return typedAsset(vm, uri, a); }
      case "acquireContentProviderClient", "acquireUnstableContentProviderClient" -> { return client(vm, a); }
      case "takePersistableUriPermission", "releasePersistableUriPermission" -> {
        Providers all = of(vm);
        synchronized (all) {
          int modes = (int) a[1] & 3;
          if (name.startsWith("take")) {
            int offered = all.granted.getOrDefault(uri.text(), 0);
            if ((offered & modes) != modes || modes == 0)
              throw new Vm.Thrown(new SecurityException("No persistable permission grants found for UID 10000 and Uri " + uri.text()));
            all.persisted.merge(uri.text(), modes, (x, y) -> x | y);
          } else {
            int left = all.persisted.getOrDefault(uri.text(), 0) & ~modes;
            if (left == 0) all.persisted.remove(uri.text());
            else all.persisted.put(uri.text(), left);
          }
        }
        return null;
      }
      case "getPersistedUriPermissions", "getOutgoingPersistedUriPermissions" -> {
        List<Object> out = new ArrayList<>();
        Providers all = of(vm);
        if (name.startsWith("getPersisted")) synchronized (all) {
          all.persisted.forEach((text, modes) -> {
            Obj entry = Beans.make(vm, "Landroid/content/UriPermission;", "uri", GuestUri.parse(text), "readPermission", modes & 1,
                "writePermission", modes >> 1, "persistedTime", System.currentTimeMillis());
            out.add(entry);
          });
        }
        return out;
      }
    }
    return Platform.MISSING;
  }
}
