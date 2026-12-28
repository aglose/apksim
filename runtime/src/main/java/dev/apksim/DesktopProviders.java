package dev.apksim;

import android.app.Application;
import android.content.AttributionSource;
import android.content.ContentProvider;
import android.content.ContentProviderOperation;
import android.content.ContentProviderResult;
import android.content.ContentResolver;
import android.content.ContentValues;
import android.content.Context;
import android.content.Intent;
import android.content.OperationApplicationException;
import android.content.pm.PackageInfo;
import android.content.pm.PackageManager;
import android.content.pm.PackageParser;
import android.content.pm.ProviderInfo;
import android.content.res.AssetFileDescriptor;
import android.database.Cursor;
import android.net.Uri;
import android.os.Bundle;
import android.os.CancellationSignal;
import android.os.ParcelFileDescriptor;
import android.os.PatternMatcher;
import android.os.Process;
import android.os.UserHandle;
import java.io.FileNotFoundException;
import java.lang.reflect.Field;
import java.lang.reflect.Method;
import java.util.ArrayList;
import java.util.Comparator;
import java.util.List;
import java.util.Map;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.CopyOnWriteArrayList;
import org.robolectric.shadows.ShadowBinder;
import org.robolectric.shadows.ShadowContentResolver;

/**
 * In-JVM ContentProvider registry, guest provider installation, cross-app access control, calling identity/attribution
 * propagation, and URI permission grants for shared-JVM desktop mode.
 */
@SuppressWarnings("deprecation")
public final class DesktopProviders {
  static final class ProviderRecord {
    final String ownerPkg;
    final ProviderInfo info;
    final ContentProvider provider;

    ProviderRecord(String ownerPkg, ProviderInfo info, ContentProvider provider) {
      this.ownerPkg = ownerPkg;
      this.info = info;
      this.provider = provider;
    }
  }

  private record Grant(String ownerPkg, String granteePkg, Uri uri, int mode, boolean prefix) {
    boolean covers(Uri u) {
      if (uri.equals(u)) return true;
      if (!prefix) return false;
      String base = uri.toString(), s = u.toString();
      return s.startsWith(base.endsWith("/") ? base : base + "/");
    }
  }

  private static final Map<String, ProviderRecord> PROVIDERS = new ConcurrentHashMap<>();
  private static final List<Grant> GRANTS = new CopyOnWriteArrayList<>();
  private static final Method SET_CALLING_ATTRIBUTION;
  private static final Field SHADOW_PROVIDERS_FIELD;

  static {
    Method m = null;
    try {
      m = ContentProvider.class.getDeclaredMethod("setCallingAttributionSource", AttributionSource.class);
      m.setAccessible(true);
    } catch (ReflectiveOperationException ignored) {
      // Best-effort attribution propagation.
    }
    SET_CALLING_ATTRIBUTION = m;

    Field f = null;
    try {
      f = ShadowContentResolver.class.getDeclaredField("providers");
      f.setAccessible(true);
    } catch (ReflectiveOperationException ignored) {
      // Best-effort cleanup on clear().
    }
    SHADOW_PROVIDERS_FIELD = f;
  }

  private DesktopProviders() {}

  // ---------------------------------------------------------------- registration & installation

  /** Tracks primary's already-installed providers so Guest -> Primary calls are enforced symmetrically. */
  static void registerPrimaryProviders(DesktopIpc.AppEntry entry) {
    if (entry == null || entry.app == null) return;
    List<ProviderInfo> infos = new ArrayList<>();
    if (entry.parsed != null && entry.parsed.providers != null) {
      for (PackageParser.Provider p : entry.parsed.providers) {
        if (p.info != null && p.info.enabled && p.info.authority != null) infos.add(p.info);
      }
    } else {
      try {
        PackageInfo pi = entry.app.getPackageManager().getPackageInfo(entry.pkg, PackageManager.GET_PROVIDERS);
        if (pi.providers != null) {
          for (ProviderInfo info : pi.providers) {
            if (info.enabled && info.authority != null) infos.add(info);
          }
        }
      } catch (PackageManager.NameNotFoundException ignored) {
        return;
      }
    }
    for (ProviderInfo info : infos) {
      for (String auth : info.authority.split(";")) {
        if (auth.isEmpty()) continue;
        ContentProvider cp = ShadowContentResolver.getProvider(Uri.parse("content://" + auth));
        if (cp != null && !(cp instanceof RemoteProviders.Remote)) {
          PROVIDERS.put(auth, new ProviderRecord(entry.pkg, info, cp));
        }
      }
    }
  }

  /**
   * Instantiates and attaches all enabled providers declared by guest package {@code pkg} (sorted by {@code initOrder}
   * descending) before {@code Application.onCreate()}, registering them in both {@link ShadowContentResolver} and
   * {@link DesktopProviders}.
   */
  /** After `restart`: a guest's providers again, if a crash took them away. */
  static void reinstallGuestProviders(String pkg) {
    for (ProviderRecord r : PROVIDERS.values()) {
      if (r.ownerPkg.equals(pkg)) return;
    }
    installGuestProviders(pkg);
  }

  public static void installGuestProviders(String pkg) {
    DesktopIpc.AppEntry entry = DesktopIpc.entry(pkg);
    if (entry == null || entry.parsed == null || entry.parsed.providers == null || entry.app == null) return;
    List<ProviderInfo> ordered = new ArrayList<>();
    for (PackageParser.Provider p : entry.parsed.providers) {
      if (p.info != null && p.info.enabled && p.info.authority != null) ordered.add(p.info);
    }
    ordered.sort(Comparator.comparingInt((ProviderInfo p) -> p.initOrder).reversed());
    String mainProcess = entry.parsed.applicationInfo != null && entry.parsed.applicationInfo.processName != null
        ? entry.parsed.applicationInfo.processName : pkg;
    for (ProviderInfo info : ordered) {
      if (!AppProcesses.on && !info.multiprocess && info.processName != null && !info.processName.equals(mainProcess)) {
        for (String auth : info.authority.split(";")) {
          if (!auth.isEmpty()) ShadowContentResolver.registerProviderInternal(auth, null);
        }
        continue;
      }
      try {
        DesktopIpc.withPackage(pkg, () -> {
          ContentProvider provider = entry.factory != null
              ? entry.factory.instantiateProvider(entry.loader, info.name)
              : Class.forName(info.name, true, entry.loader).asSubclass(ContentProvider.class).getDeclaredConstructor().newInstance();
          provider.attachInfo(entry.app, info);
          for (String auth : info.authority.split(";")) {
            if (auth.isEmpty()) continue;
            ShadowContentResolver.registerProviderInternal(auth, provider);
            PROVIDERS.put(auth, new ProviderRecord(pkg, info, provider));
          }
          return null;
        });
      } catch (Throwable e) {
        String failures = System.getProperty("apksim.providerFailures", TestActivities.testRun() ? "fail" : "log");
        Throwable cause = e instanceof java.lang.reflect.InvocationTargetException ite && ite.getCause() != null
            ? ite.getCause() : e;
        if ("log".equals(failures)) {
          System.err.println("[apksim] guest content provider " + pkg + "/" + info.name + ": " + cause);
        } else {
          throw new IllegalStateException("guest content provider " + pkg + "/" + info.name + " failed at start", cause);
        }
      }
    }
  }

  static ProviderRecord lookup(String authority) {
    if (authority == null) return null;
    return PROVIDERS.get(authority);
  }

  static ProviderRecord lookup(Uri uri) {
    if (uri == null || !ContentResolver.SCHEME_CONTENT.equals(uri.getScheme())) return null;
    return lookup(uri.getAuthority());
  }

  // ---------------------------------------------------------------- URI grants

  static void grantUriPermission(Context caller, String toPackage, Uri uri, int modeFlags) {
    modeFlags &= Intent.FLAG_GRANT_READ_URI_PERMISSION | Intent.FLAG_GRANT_WRITE_URI_PERMISSION;
    if (toPackage == null || modeFlags == 0 || uri == null || !ContentResolver.SCHEME_CONTENT.equals(uri.getScheme())
        || uri.getAuthority() == null) {
      return;
    }
    String callerPkg = DesktopIpc.callerPackage(caller);
    ProviderRecord rec = lookup(uri.getAuthority());
    if (rec == null) {
      RemoteProviders.grant(caller, toPackage, uri, modeFlags);
      return;
    }
    if (callerPkg == null || (!callerPkg.equals(rec.ownerPkg) && !hasGrant(rec.ownerPkg, callerPkg, uri, modeFlags))) {
      throw new SecurityException("Permission Denial: " + callerPkg + " cannot grant URI " + uri + " owned by " + rec.ownerPkg);
    }
    if (!isGrantable(rec.info, uri)) {
      throw new SecurityException("Provider " + rec.info.packageName + "/" + rec.info.name
          + " does not allow granting of Uri permissions (uri " + uri + ")");
    }
    GRANTS.add(new Grant(rec.ownerPkg, toPackage, uri, modeFlags, false));
  }

  static void revokeUriPermission(Context caller, Uri uri, int modeFlags) {
    revokeUriPermission(caller, null, uri, modeFlags);
  }

  static void revokeUriPermission(Context caller, String targetPackage, Uri uri, int modeFlags) {
    modeFlags &= Intent.FLAG_GRANT_READ_URI_PERMISSION | Intent.FLAG_GRANT_WRITE_URI_PERMISSION;
    if (uri == null || modeFlags == 0) return;
    String callerPkg = DesktopIpc.callerPackage(caller);
    ProviderRecord rec = uri.getAuthority() == null ? null : lookup(uri.getAuthority());
    if (rec == null) {
      RemoteProviders.revoke(caller, targetPackage, uri, modeFlags);
      return;
    }
    String base = uri.toString();
    String prefixBase = base.endsWith("/") ? base : base + "/";
    List<Grant> gone = new ArrayList<>();
    List<Grant> replacements = new ArrayList<>();
    for (Grant g : GRANTS) {
      if (!rec.ownerPkg.equals(g.ownerPkg())) continue;
      if (callerPkg != null && !callerPkg.equals(rec.ownerPkg) && !callerPkg.equals(g.granteePkg())) continue;
      if (targetPackage != null && !targetPackage.equals(g.granteePkg())) continue;
      String s = g.uri().toString();
      if (!s.equals(base) && !s.startsWith(prefixBase)) continue;
      gone.add(g);
      int left = g.mode() & ~modeFlags;
      if (left != 0) replacements.add(new Grant(g.ownerPkg(), g.granteePkg(), g.uri(), left, g.prefix()));
    }
    if (!gone.isEmpty()) {
      GRANTS.removeAll(gone);
      if (!replacements.isEmpty()) GRANTS.addAll(replacements);
    }
  }

  static void grantForIntent(String callerPkg, String targetPkg, Intent intent) {
    if (intent == null || callerPkg == null || targetPkg == null || callerPkg.equals(targetPkg)) return;
    Application callerApp = DesktopIpc.appOf(callerPkg);
    try {
      if (callerApp != null) intent.migrateExtraStreamToClipData(callerApp);
    } catch (RuntimeException ignored) {
      // Extras of a class unreadable here still leave data/ClipData intact.
    }
    int mode = intent.getFlags() & (Intent.FLAG_GRANT_READ_URI_PERMISSION | Intent.FLAG_GRANT_WRITE_URI_PERMISSION);
    if (mode == 0) return;
    boolean prefix = (intent.getFlags() & Intent.FLAG_GRANT_PREFIX_URI_PERMISSION) != 0;
    for (Uri u : RemoteProviders.uris(intent)) {
      if (u == null || !ContentResolver.SCHEME_CONTENT.equals(u.getScheme()) || u.getAuthority() == null) continue;
      ProviderRecord rec = lookup(u.getAuthority());
      if (rec == null) continue;
      boolean allowedCaller = callerPkg.equals(rec.ownerPkg) || hasGrant(rec.ownerPkg, callerPkg, u, mode);
      if (allowedCaller && isGrantable(rec.info, u)) {
        GRANTS.add(new Grant(rec.ownerPkg, targetPkg, u, mode, prefix));
      }
    }
  }

  private static boolean isGrantable(ProviderInfo info, Uri uri) {
    if (info.grantUriPermissions) return true;
    PatternMatcher[] patterns = info.uriPermissionPatterns;
    if (patterns == null || patterns.length == 0) return false;
    String path = uri.getPath();
    if (path == null) return false;
    for (PatternMatcher pm : patterns) {
      if (pm != null && pm.match(path)) return true;
    }
    return false;
  }

  private static boolean hasGrant(String ownerPkg, String granteePkg, Uri uri, int mode) {
    if (granteePkg == null || uri == null) return false;
    for (Grant g : GRANTS) {
      if (!ownerPkg.equals(g.ownerPkg()) || !granteePkg.equals(g.granteePkg())) continue;
      if ((g.mode() & mode) != mode) continue;
      if (g.covers(uri)) return true;
    }
    return false;
  }

  private static boolean hasAnyGrantForAuthority(String ownerPkg, String granteePkg, String authorityList) {
    if (granteePkg == null || authorityList == null) return false;
    String[] auths = authorityList.split(";");
    for (Grant g : GRANTS) {
      if (!ownerPkg.equals(g.ownerPkg()) || !granteePkg.equals(g.granteePkg())) continue;
      String ga = g.uri().getAuthority();
      if (ga == null) continue;
      for (String a : auths) {
        if (a.equals(ga)) return true;
      }
    }
    return false;
  }

  // ---------------------------------------------------------------- enforcement & invocation

  static void checkAccess(ProviderRecord rec, String callerPkg, Uri uri, boolean write) {
    if (callerPkg != null && callerPkg.equals(rec.ownerPkg)) return;
    int mode = write ? Intent.FLAG_GRANT_WRITE_URI_PERMISSION : Intent.FLAG_GRANT_READ_URI_PERMISSION;
    String perm = write ? rec.info.writePermission : rec.info.readPermission;
    if (callerPkg != null) {
      if (rec.info.exported && (perm == null || DesktopIpc.holdsPermission(callerPkg, perm))) return;
      if (hasGrant(rec.ownerPkg, callerPkg, uri, mode)) return;
    }
    throw new SecurityException("Permission Denial: " + (write ? "writing " : "reading ") + rec.info.name
        + " uri " + uri + " from " + callerPkg
        + (perm != null ? " requires " + perm + "," : "") + " or grantUriPermission()");
  }

  static void checkReachable(ProviderRecord rec, String callerPkg, Uri uri) {
    if (callerPkg != null && callerPkg.equals(rec.ownerPkg)) return;
    if (rec.info.exported) return;
    if (hasAnyGrantForAuthority(rec.ownerPkg, callerPkg, rec.info.authority)) return;
    throw new SecurityException("Permission Denial: opening provider " + rec.info.name
        + " from " + callerPkg + " that is not exported");
  }

  static void checkMode(ProviderRecord rec, String callerPkg, Uri uri, String mode) {
    boolean write = mode != null && (mode.contains("w") || mode.contains("a") || mode.contains("t"));
    boolean read = mode == null || mode.contains("r") || !write;
    if (read) checkAccess(rec, callerPkg, uri, false);
    if (write) checkAccess(rec, callerPkg, uri, true);
  }

  static void checkBatch(ProviderRecord rec, String callerPkg, List<ContentProviderOperation> ops) {
    if (callerPkg != null && callerPkg.equals(rec.ownerPkg)) return;
    if (ops == null || ops.isEmpty()) {
      checkReachable(rec, callerPkg, null);
      return;
    }
    for (ContentProviderOperation op : ops) {
      boolean readOnly = op.isReadOperation();
      checkAccess(rec, callerPkg, op.getUri(), !readOnly);
    }
  }

  static <T> T invoke(ProviderRecord rec, String callerPkg, DesktopIpc.ThrowingSupplier<T> call) throws Exception {
    int callerUid = DesktopIpc.uidOf(callerPkg);
    if (callerUid < 0) callerUid = Process.myUid();
    ShadowBinder.CallingIdentity callerId = ShadowBinder.CallingIdentity.newBuilder()
        .setUid(callerUid)
        .setPid(Process.myPid())
        .setUserHandle(UserHandle.getUserHandleForUid(callerUid))
        .build();
    ShadowBinder.CallingIdentity prevId = ShadowBinder.setCallingIdentityForCurrentThread(callerId);
    Object prevAttr = setCallingAttribution(rec.provider, callerUid, callerPkg);
    try {
      return DesktopIpc.withPackage(rec.ownerPkg, call);
    } finally {
      restoreCallingAttribution(rec.provider, prevAttr);
      ShadowBinder.setCallingIdentityForCurrentThread(prevId);
    }
  }

  static <T> T invokeUnchecked(ProviderRecord rec, String callerPkg, DesktopIpc.ThrowingSupplier<T> call) {
    try {
      return invoke(rec, callerPkg, call);
    } catch (RuntimeException e) {
      throw e;
    } catch (Error e) {
      throw e;
    } catch (Exception e) {
      throw new RuntimeException(e);
    }
  }

  /** ContentProvider.call across apps: each side gets the other's Bundle as a copy in its own classes ({@link DesktopBinders#copyBundle}). */
  static Bundle call(ProviderRecord rec, String callerPkg, String authority, String method, String arg, Bundle extras) {
    Bundle sent = DesktopBinders.copyBundle(extras, callerPkg, rec.ownerPkg);
    Bundle answer = invokeUnchecked(rec, callerPkg, () -> authority == null
        ? rec.provider.call(method, arg, sent) : rec.provider.call(authority, method, arg, sent));
    return DesktopBinders.copyBundle(answer, rec.ownerPkg, callerPkg);
  }

  private static Object setCallingAttribution(ContentProvider provider, int uid, String pkg) {
    if (SET_CALLING_ATTRIBUTION == null || pkg == null) return null;
    try {
      AttributionSource source = new AttributionSource.Builder(uid).setPackageName(pkg).build();
      return new Object[] {SET_CALLING_ATTRIBUTION.invoke(provider, source)};
    } catch (ReflectiveOperationException | RuntimeException e) {
      return null;
    }
  }

  private static void restoreCallingAttribution(ContentProvider provider, Object prev) {
    if (SET_CALLING_ATTRIBUTION == null || prev == null) return;
    try {
      SET_CALLING_ATTRIBUTION.invoke(provider, ((Object[]) prev)[0]);
    } catch (ReflectiveOperationException | RuntimeException ignored) {
      // Leave as set.
    }
  }

  // ---------------------------------------------------------------- per-caller guarding wrapper

  /**
   * Returns a per-caller guarding {@link ContentProvider} wrapper so {@code acquireProvider},
   * {@code acquireUnstableProvider}, {@code openFileDescriptor}, and {@code ContentProviderClient} enforce cross-app
   * access checks, calling identity, and {@code DesktopIpc.withPackage(ownerPkg, ...)} on every operation.
   */
  static ContentProvider guarded(ProviderRecord rec, String callerPkg) {
    GuardedProvider gp = new GuardedProvider(rec, callerPkg);
    ProviderInfo wrapperInfo = new ProviderInfo(rec.info);
    // Allow Transport to forward into GuardedProvider's methods where grant-aware checks run.
    wrapperInfo.exported = true;
    wrapperInfo.readPermission = null;
    wrapperInfo.writePermission = null;
    gp.attachInfo(rec.provider.getContext(), wrapperInfo);
    return gp;
  }

  static final class GuardedProvider extends ContentProvider {
    private final ProviderRecord rec;
    private final String callerPkg;

    GuardedProvider(ProviderRecord rec, String callerPkg) {
      this.rec = rec;
      this.callerPkg = callerPkg;
    }

    /** The caller's Bundle, as the provider gets it. */
    private Bundle sent(Bundle b) {
      return DesktopBinders.copyBundle(b, callerPkg, rec.ownerPkg);
    }

    @Override
    public boolean onCreate() {
      return true;
    }

    /** Required for Robolectric-instrumented ContentProvider subclasses compiled outside Robolectric. */
    public Object $$robo$getData() {
      try {
        return ContentProvider.class.getDeclaredField("__robo_data__").get(this);
      } catch (ReflectiveOperationException e) {
        return null;
      }
    }

    @Override
    public Cursor query(Uri uri, String[] projection, Bundle queryArgs, CancellationSignal cancellationSignal) {
      checkAccess(rec, callerPkg, uri, false);
      Bundle args = sent(queryArgs);
      return invokeUnchecked(rec, callerPkg, () -> rec.provider.query(uri, projection, args, cancellationSignal));
    }

    @Override
    public Cursor query(Uri uri, String[] projection, String selection, String[] selectionArgs, String sortOrder,
        CancellationSignal cancellationSignal) {
      checkAccess(rec, callerPkg, uri, false);
      return invokeUnchecked(rec, callerPkg,
          () -> rec.provider.query(uri, projection, selection, selectionArgs, sortOrder, cancellationSignal));
    }

    @Override
    public Cursor query(Uri uri, String[] projection, String selection, String[] selectionArgs, String sortOrder) {
      checkAccess(rec, callerPkg, uri, false);
      return invokeUnchecked(rec, callerPkg,
          () -> rec.provider.query(uri, projection, selection, selectionArgs, sortOrder));
    }

    @Override
    public String getType(Uri uri) {
      checkReachable(rec, callerPkg, uri);
      return invokeUnchecked(rec, callerPkg, () -> rec.provider.getType(uri));
    }

    @Override
    public Uri insert(Uri uri, ContentValues values) {
      checkAccess(rec, callerPkg, uri, true);
      return invokeUnchecked(rec, callerPkg, () -> rec.provider.insert(uri, values));
    }

    @Override
    public Uri insert(Uri uri, ContentValues values, Bundle extras) {
      checkAccess(rec, callerPkg, uri, true);
      Bundle sent = sent(extras);
      return invokeUnchecked(rec, callerPkg, () -> rec.provider.insert(uri, values, sent));
    }

    @Override
    public int bulkInsert(Uri uri, ContentValues[] values) {
      checkAccess(rec, callerPkg, uri, true);
      return invokeUnchecked(rec, callerPkg, () -> rec.provider.bulkInsert(uri, values));
    }

    @Override
    public int update(Uri uri, ContentValues values, String selection, String[] selectionArgs) {
      checkAccess(rec, callerPkg, uri, true);
      return invokeUnchecked(rec, callerPkg, () -> rec.provider.update(uri, values, selection, selectionArgs));
    }

    @Override
    public int update(Uri uri, ContentValues values, Bundle extras) {
      checkAccess(rec, callerPkg, uri, true);
      Bundle sent = sent(extras);
      return invokeUnchecked(rec, callerPkg, () -> rec.provider.update(uri, values, sent));
    }

    @Override
    public int delete(Uri uri, String selection, String[] selectionArgs) {
      checkAccess(rec, callerPkg, uri, true);
      return invokeUnchecked(rec, callerPkg, () -> rec.provider.delete(uri, selection, selectionArgs));
    }

    @Override
    public int delete(Uri uri, Bundle extras) {
      checkAccess(rec, callerPkg, uri, true);
      Bundle sent = sent(extras);
      return invokeUnchecked(rec, callerPkg, () -> rec.provider.delete(uri, sent));
    }

    @Override
    public Bundle call(String method, String arg, Bundle extras) {
      checkReachable(rec, callerPkg, null);
      return DesktopProviders.call(rec, callerPkg, null, method, arg, extras);
    }

    @Override
    public Bundle call(String authority, String method, String arg, Bundle extras) {
      checkReachable(rec, callerPkg, null);
      return DesktopProviders.call(rec, callerPkg, authority, method, arg, extras);
    }

    @Override
    public ContentProviderResult[] applyBatch(ArrayList<ContentProviderOperation> operations)
        throws OperationApplicationException {
      checkBatch(rec, callerPkg, operations);
      try {
        return invoke(rec, callerPkg, () -> rec.provider.applyBatch(operations));
      } catch (OperationApplicationException | RuntimeException e) {
        throw e;
      } catch (Exception e) {
        throw new RuntimeException(e);
      }
    }

    @Override
    public ContentProviderResult[] applyBatch(String authority, ArrayList<ContentProviderOperation> operations)
        throws OperationApplicationException {
      checkBatch(rec, callerPkg, operations);
      try {
        return invoke(rec, callerPkg, () -> rec.provider.applyBatch(authority, operations));
      } catch (OperationApplicationException | RuntimeException e) {
        throw e;
      } catch (Exception e) {
        throw new RuntimeException(e);
      }
    }

    @Override
    public ParcelFileDescriptor openFile(Uri uri, String mode) throws FileNotFoundException {
      checkMode(rec, callerPkg, uri, mode);
      try {
        return invoke(rec, callerPkg, () -> rec.provider.openFile(uri, mode));
      } catch (FileNotFoundException | RuntimeException e) {
        throw e;
      } catch (Exception e) {
        throw new RuntimeException(e);
      }
    }

    @Override
    public ParcelFileDescriptor openFile(Uri uri, String mode, CancellationSignal signal) throws FileNotFoundException {
      checkMode(rec, callerPkg, uri, mode);
      try {
        return invoke(rec, callerPkg, () -> rec.provider.openFile(uri, mode, signal));
      } catch (FileNotFoundException | RuntimeException e) {
        throw e;
      } catch (Exception e) {
        throw new RuntimeException(e);
      }
    }

    @Override
    public AssetFileDescriptor openAssetFile(Uri uri, String mode) throws FileNotFoundException {
      checkMode(rec, callerPkg, uri, mode);
      try {
        return invoke(rec, callerPkg, () -> rec.provider.openAssetFile(uri, mode));
      } catch (FileNotFoundException | RuntimeException e) {
        throw e;
      } catch (Exception e) {
        throw new RuntimeException(e);
      }
    }

    @Override
    public AssetFileDescriptor openAssetFile(Uri uri, String mode, CancellationSignal signal) throws FileNotFoundException {
      checkMode(rec, callerPkg, uri, mode);
      try {
        return invoke(rec, callerPkg, () -> rec.provider.openAssetFile(uri, mode, signal));
      } catch (FileNotFoundException | RuntimeException e) {
        throw e;
      } catch (Exception e) {
        throw new RuntimeException(e);
      }
    }

    @Override
    public AssetFileDescriptor openTypedAssetFile(Uri uri, String mimeTypeFilter, Bundle opts) throws FileNotFoundException {
      checkAccess(rec, callerPkg, uri, false);
      try {
        Bundle sent = sent(opts);
        return invoke(rec, callerPkg, () -> rec.provider.openTypedAssetFile(uri, mimeTypeFilter, sent));
      } catch (FileNotFoundException | RuntimeException e) {
        throw e;
      } catch (Exception e) {
        throw new RuntimeException(e);
      }
    }

    @Override
    public AssetFileDescriptor openTypedAssetFile(Uri uri, String mimeTypeFilter, Bundle opts, CancellationSignal signal)
        throws FileNotFoundException {
      checkAccess(rec, callerPkg, uri, false);
      try {
        Bundle sent = sent(opts);
        return invoke(rec, callerPkg, () -> rec.provider.openTypedAssetFile(uri, mimeTypeFilter, sent, signal));
      } catch (FileNotFoundException | RuntimeException e) {
        throw e;
      } catch (Exception e) {
        throw new RuntimeException(e);
      }
    }
  }

  // ---------------------------------------------------------------- teardown & clear

  /** Revokes all ephemeral URI grants owned by or granted to {@code pkg}. */
  static void teardown(String pkg) {
    if (pkg == null) return;
    GRANTS.removeIf(g -> pkg.equals(g.ownerPkg()) || pkg.equals(g.granteePkg()));
  }

  @SuppressWarnings("unchecked")
  static void clear() {
    String primary = DesktopIpc.primaryPackage();
    if (SHADOW_PROVIDERS_FIELD != null) {
      try {
        Map<String, ContentProvider> shadowProviders = (Map<String, ContentProvider>) SHADOW_PROVIDERS_FIELD.get(null);
        if (shadowProviders != null) {
          for (Map.Entry<String, ProviderRecord> e : PROVIDERS.entrySet()) {
            if (!e.getValue().ownerPkg.equals(primary)) {
              shadowProviders.remove(e.getKey(), e.getValue().provider);
            }
          }
        }
      } catch (IllegalAccessException ignored) {
        // Best-effort cleanup.
      }
    }
    PROVIDERS.clear();
    GRANTS.clear();
  }
}
