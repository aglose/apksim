package dev.apksim;

import android.app.Application;
import android.content.ClipData;
import android.content.ContentProvider;
import android.content.ContentResolver;
import android.content.ContentValues;
import android.content.Context;
import android.content.Intent;
import android.content.res.AssetFileDescriptor;
import android.content.pm.ProviderInfo;
import android.database.Cursor;
import android.database.MatrixCursor;
import android.net.Uri;
import android.os.Binder;
import android.os.Bundle;
import android.os.CancellationSignal;
import android.os.IBinder;
import android.os.Parcel;
import android.os.ParcelFileDescriptor;
import android.os.Parcelable;
import android.os.RemoteException;
import java.io.FileNotFoundException;
import java.util.ArrayList;
import java.util.List;
import java.util.Map;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.CopyOnWriteArrayList;
import org.robolectric.Shadows;
import org.robolectric.shadows.ShadowContentResolver;

/**
 * Content providers across apps under `apksim os` (docs/multi-app.md phase 4), and URI grants.
 *
 * <p>The client's side: for each provider another app declares, this app's ContentResolver holds a {@link Remote}
 * under its authorities (and its PackageManager the ProviderInfo, for an app this one can see), so query, insert,
 * update, delete, getType, call, bulkInsert, applyBatch and the file opens (openInputStream, openFileDescriptor,
 * openAssetFileDescriptor) reach that app. The first use asks the system for the provider's binder
 * (RemoteServices.acquire), which starts the app in the background if it is not running, and waits for it, as
 * acquireProvider waits on a device; the binder is kept until that app ends, and the next use starts it again. A
 * Cursor comes back whole (its columns, rows and extras, as a MatrixCursor), not a window at a time; a file comes
 * back as a ParcelFileDescriptor of the same file (RemoteFds).
 *
 * <p>The provider's side: `system bind` for the made-up component RemoteServices.PROVIDER hands out a {@link Stub} for
 * the authority's provider, made (with its onCreate) on the main thread if it was not yet, and its calls run on binder
 * threads with the caller's identity (RemoteBinders), as on a device. Each call is checked as ContentProvider's
 * Transport checks it: an exported provider lets a caller through that holds its read or write permission (as the
 * caller's manifest asks for it), and any provider lets one through that holds a URI grant for the URI; anything else
 * is a SecurityException in the caller. A provider that is neither exported nor grantUriPermissions is refused
 * outright, as acquireProvider refuses it.
 *
 * <p>URI grants: an intent with FLAG_GRANT_READ_URI_PERMISSION or FLAG_GRANT_WRITE_URI_PERMISSION that leaves this app
 * for another (an activity, an explicit broadcast) grants that app its data and ClipData URIs (EXTRA_STREAM moved into
 * the ClipData as startActivity does) that belong to this app's providers; so does Context.grantUriPermission, and
 * revokeUriPermission takes them back. The app that owns the provider keeps the grants. FLAG_GRANT_PREFIX_URI_PERMISSION
 * grants the URIs under one. A granted URI also reaches an app the receiver cannot see (package visibility), as a
 * grant makes the granter visible on a device. Not done: grants handed on by an app that holds one (only the owner's
 * count), persistable grants kept across a restart, a provider's {@code <grant-uri-permission>} paths (a provider with
 * grantUriPermissions grants any of its URIs), signature permissions (an app holds what its manifest asks for), and
 * ContentObservers across apps (notifyChange reaches only the provider app's own observers).
 */
final class RemoteProviders {
  private static final int QUERY = 1, INSERT = 2, UPDATE = 3, DELETE = 4, GET_TYPE = 5, CALL = 6, OPEN = 7, BULK_INSERT = 8;
  private static final String DESCRIPTOR = "dev.apksim.IRemoteProvider";
  /** How long a call waits for the provider's app to start and hand its provider over. */
  private static final long ACQUIRE_MS = 20_000;

  private RemoteProviders() {}

  // ---------------------------------------------------------------- the client's side

  /** `system peer APK`: the providers of another app, reachable from this app's ContentResolver. */
  static void peer(Application app, SystemLink.Peer p, boolean visible) {
    var pm = Shadows.shadowOf(app.getPackageManager());
    for (SystemLink.PeerProvider decl : p.providers()) {
      Remote r = new Remote(p.pkg(), decl, visible);
      ProviderInfo info = new ProviderInfo();
      info.authority = String.join(";", decl.authorities());
      info.packageName = p.pkg();
      info.name = decl.className();
      info.exported = true;  // the provider's app checks each call; this one only forwards them
      info.enabled = true;
      info.applicationInfo = app.getApplicationInfo();
      r.attachInfo(app, info);
      for (String a : decl.authorities()) ShadowContentResolver.registerProviderInternal(a, r);
      if (visible && decl.exported()) {
        ProviderInfo shown = new ProviderInfo();
        shown.authority = info.authority;
        shown.packageName = p.pkg();
        shown.name = decl.className();
        shown.exported = true;
        shown.enabled = true;
        shown.grantUriPermissions = decl.grants();
        shown.readPermission = decl.readPermission();
        shown.writePermission = decl.writePermission();
        try {
          shown.applicationInfo = app.getPackageManager().getApplicationInfo(p.pkg(), 0);
          pm.addOrUpdateProvider(shown);
        } catch (Exception e) {
          // Not installed in this app's PackageManager: the resolver still reaches it.
        }
      }
    }
  }

  /** A provider of this app that another of its processes has (AppProcesses): that process is asked for it on first use. */
  static void ownElsewhere(Application app, ProviderInfo info) {
    List<String> authorities = List.of(info.authority.split(";"));
    Remote r = new Remote(app.getPackageName(), new SystemLink.PeerProvider(info.name, authorities, info.exported,
        info.grantUriPermissions, info.readPermission, info.writePermission), true);
    r.process = info.processName;
    r.attachInfo(app, info);
    for (String a : authorities) ShadowContentResolver.registerProviderInternal(a, r);
  }

  /** Whether the call being served is from another process of this app (AppProcesses). */
  private static boolean ownCaller() {
    return AppProcesses.on && Binder.getCallingUid() == android.os.Process.myUid();
  }

  /** This process's provider for AUTHORITY, for another of the app's processes: null when it has none. */
  static IBinder own(Application app, String authority) {
    ProviderInfo info = PickedFiles.AUTHORITY.equals(authority) ? PickedFiles.info(app) : app.getPackageManager().resolveContentProvider(authority, 0);
    ContentProvider cp = info == null ? null : ShadowContentResolver.getProvider(Uri.parse("content://" + authority));
    return cp == null || cp instanceof Remote ? null : stubs.computeIfAbsent(authority, a -> new Stub(cp, info));
  }

  /** URIs other apps granted this one (kept here only to reach an app this one cannot otherwise see). */
  private static final List<Grant> received = new CopyOnWriteArrayList<>();

  /** An intent another app sent here (an activity's, a broadcast): the URIs it grants. */
  static void received(Intent intent) {
    int mode = intent.getFlags() & (Intent.FLAG_GRANT_READ_URI_PERMISSION | Intent.FLAG_GRANT_WRITE_URI_PERMISSION);
    if (mode == 0) return;
    boolean prefix = (intent.getFlags() & Intent.FLAG_GRANT_PREFIX_URI_PERMISSION) != 0;
    for (Uri u : uris(intent)) received.add(new Grant(null, u, mode, prefix));
  }

  /** Another app's provider, as this app's ContentResolver holds it. */
  static final class Remote extends ContentProvider {
    final String pkg;
    final SystemLink.PeerProvider decl;
    final boolean visible;
    private IBinder binder;
    /** The process that has it, when it is this app's own provider in another process (AppProcesses); else null. */
    String process;

    Remote(String pkg, SystemLink.PeerProvider decl, boolean visible) {
      this.pkg = pkg;
      this.decl = decl;
      this.visible = visible;
    }

    @Override
    public boolean onCreate() {
      return true;
    }

    /**
     * Robolectric gives instrumented framework classes this accessor as a synthetic method, which javac does not see:
     * a subclass compiled here must declare it (as PickedFiles' provider does).
     */
    public Object $$robo$getData() {
      try {
        return ContentProvider.class.getDeclaredField("__robo_data__").get(this);
      } catch (ReflectiveOperationException e) {
        return null;
      }
    }

    /** The provider's binder, asked for on first use and again after its app ended; null if the app does not answer. */
    private IBinder binder(Uri uri) {
      if (process != null) {
        synchronized (this) {
          if (binder == null || !binder.isBinderAlive()) binder = AppProcesses.provider(process, decl.authorities().get(0));
          return binder;
        }
      }
      // As acquireProvider: an app this one cannot see has no providers for it, unless it granted one of their URIs
      // (a grant makes the granter visible), and one that is not exported is reached only by a holder of a grant of it.
      // Which URIs a grant covers is for the provider's app to check, call by call.
      boolean granted = grantedAny(received, null, decl.authorities());
      if (!visible && !granted) return null;
      if (!decl.exported() && !(decl.grants() && granted)) {
        throw new SecurityException("Permission Denial: opening provider " + decl.className() + " from " + getContext().getPackageName()
            + " that is not exported from " + pkg);
      }
      synchronized (this) {
        if (binder != null && binder.isBinderAlive()) return binder;
        String authority = decl.authorities().get(0);
        IBinder[] got = new IBinder[1];
        IBinder b = RemoteServices.acquire(pkg, authority, ACQUIRE_MS, () -> {
          synchronized (this) {
            if (binder == got[0]) binder = null;  // a late word about an older binding leaves a newer binder alone
          }
        });
        got[0] = b;
        if (b == null) System.err.println("[apksim] content provider " + authority + ": " + pkg + " did not hand it over");
        return binder = b;
      }
    }

    /** One call: null when the provider is unknown here, or its app went during the call (as a device's resolver). */
    private Parcel call(Uri uri, int code, Parcel data) {
      IBinder b = binder(uri);
      if (b == null) {
        data.recycle();
        // A provider this app cannot see is unknown to it: query and getType answer null, the rest throw, as a device's
        // ContentResolver does for an authority it cannot resolve. (One whose app did not answer is as one that died.)
        if (!visible && !grantedAny(received, null, decl.authorities()) && code != QUERY && code != GET_TYPE && code != OPEN) {
          throw new IllegalArgumentException("Unknown URL " + uri);
        }
        return null;
      }
      Parcel reply = Parcel.obtain();
      try {
        b.transact(code, data, reply, 0);
        reply.setDataPosition(0);
        reply.readException();  // the provider's SecurityException, IllegalArgumentException...
        return reply;
      } catch (RemoteException e) {
        reply.recycle();
        synchronized (this) {
          binder = null;
        }
        return null;
      } catch (RuntimeException e) {
        reply.recycle();
        throw e;
      } finally {
        data.recycle();
      }
    }

    private static Parcel request(Uri uri) {
      Parcel p = Parcel.obtain();
      p.writeInterfaceToken(DESCRIPTOR);
      p.writeString(uri.toString());
      return p;
    }

    @Override
    public Cursor query(Uri uri, String[] projection, Bundle queryArgs, CancellationSignal cancellationSignal) {
      Parcel data = request(uri);
      data.writeStringArray(projection);
      data.writeBundle(queryArgs);
      Parcel reply = call(uri, QUERY, data);
      if (reply == null) return null;
      try {
        return readCursor(reply);
      } finally {
        reply.recycle();
      }
    }

    @Override
    public Cursor query(Uri uri, String[] projection, String selection, String[] selectionArgs, String sortOrder,
        CancellationSignal cancellationSignal) {
      return query(uri, projection, ContentResolver.createSqlQueryBundle(selection, selectionArgs, sortOrder), cancellationSignal);
    }

    @Override
    public Cursor query(Uri uri, String[] projection, String selection, String[] selectionArgs, String sortOrder) {
      return query(uri, projection, selection, selectionArgs, sortOrder, null);
    }

    @Override
    public String getType(Uri uri) {
      Parcel reply = call(uri, GET_TYPE, request(uri));
      if (reply == null) return null;
      try {
        return reply.readString();
      } finally {
        reply.recycle();
      }
    }

    @Override
    public Uri insert(Uri uri, ContentValues values) {
      Parcel data = request(uri);
      writeValues(data, values);
      Parcel reply = call(uri, INSERT, data);
      if (reply == null) return null;
      try {
        String u = reply.readString();
        return u == null ? null : Uri.parse(u);
      } finally {
        reply.recycle();
      }
    }

    @Override
    public int bulkInsert(Uri uri, ContentValues[] values) {
      Parcel data = request(uri);
      data.writeInt(values.length);
      for (ContentValues v : values) writeValues(data, v);
      Parcel reply = call(uri, BULK_INSERT, data);
      if (reply == null) return 0;
      try {
        return reply.readInt();
      } finally {
        reply.recycle();
      }
    }

    @Override
    public int update(Uri uri, ContentValues values, String selection, String[] selectionArgs) {
      Parcel data = request(uri);
      writeValues(data, values);
      data.writeString(selection);
      data.writeStringArray(selectionArgs);
      Parcel reply = call(uri, UPDATE, data);
      if (reply == null) return -1;
      try {
        return reply.readInt();
      } finally {
        reply.recycle();
      }
    }

    @Override
    public int delete(Uri uri, String selection, String[] selectionArgs) {
      Parcel data = request(uri);
      data.writeString(selection);
      data.writeStringArray(selectionArgs);
      Parcel reply = call(uri, DELETE, data);
      if (reply == null) return -1;
      try {
        return reply.readInt();
      } finally {
        reply.recycle();
      }
    }

    @Override
    public Bundle call(String method, String arg, Bundle extras) {
      Uri uri = Uri.parse("content://" + decl.authorities().get(0));
      Parcel data = request(uri);
      data.writeString(method);
      data.writeString(arg);
      data.writeBundle(extras);
      Parcel reply = call(uri, CALL, data);
      if (reply == null) return null;
      try {
        return reply.readBundle(getContext().getClassLoader());
      } finally {
        reply.recycle();
      }
    }

    @Override
    public Bundle call(String authority, String method, String arg, Bundle extras) {
      return call(method, arg, extras);
    }

    @Override
    public AssetFileDescriptor openAssetFile(Uri uri, String mode) throws FileNotFoundException {
      Parcel data = request(uri);
      data.writeString(mode);
      Parcel reply = call(uri, OPEN, data);
      if (reply == null) throw new FileNotFoundException("No content provider: " + uri);
      try {
        if (reply.readInt() == 0) throw new FileNotFoundException(reply.readString());
        ParcelFileDescriptor pfd = ParcelFileDescriptor.CREATOR.createFromParcel(reply);
        long start = reply.readLong(), length = reply.readLong();
        return new AssetFileDescriptor(pfd, start, length);
      } finally {
        reply.recycle();
      }
    }

    @Override
    public ParcelFileDescriptor openFile(Uri uri, String mode) throws FileNotFoundException {
      return openAssetFile(uri, mode).getParcelFileDescriptor();
    }
  }

  // ---------------------------------------------------------------- the provider's side

  /** Stubs handed out, by authority: one per provider, whoever asks. */
  private static final Map<String, Stub> stubs = new ConcurrentHashMap<>();

  /** `system bind TOKEN INTENT` for RemoteServices.PROVIDER: this app's provider for AUTHORITY, for another app. */
  static String serve(Application app, int token, String authority) {
    String refused = null;
    ProviderInfo info = null;
    if (authority == null) refused = "no authority";
    else {
      info = app.getPackageManager().resolveContentProvider(authority, 0);
      if (info == null || !app.getPackageName().equals(info.packageName)) refused = "no provider " + authority + " in " + app.getPackageName();
      else if (!info.exported && !info.grantUriPermissions) refused = info.name + " is not exported";
    }
    if (refused == null) {
      ContentProvider cp = ShadowContentResolver.getProvider(Uri.parse("content://" + authority));
      if (cp == null || cp instanceof Remote) refused = "no provider " + authority;
      else {
        ProviderInfo pi = info;
        Stub stub = stubs.computeIfAbsent(authority, a -> new Stub(cp, pi));
        try {
          SystemLink.send("bound " + token + " " + RemoteBinders.endpoint() + " " + RemoteBinders.export(stub));
          return "ok";
        } catch (java.io.IOException e) {
          refused = e.toString();
        }
      }
    }
    SystemLink.send("unbound " + token);
    return Answers.failed("error: " + refused);
  }

  /** A provider of this app, as other apps call it (ContentProvider.Transport). */
  static final class Stub extends Binder {
    final ContentProvider provider;
    final ProviderInfo info;

    Stub(ContentProvider provider, ProviderInfo info) {
      this.provider = provider;
      this.info = info;
      attachInterface(null, DESCRIPTOR);
    }

    @Override
    protected boolean onTransact(int code, Parcel data, Parcel reply, int flags) throws RemoteException {
      if (code == INTERFACE_TRANSACTION) {
        reply.writeString(DESCRIPTOR);
        return true;
      }
      data.enforceInterface(DESCRIPTOR);
      Uri uri = Uri.parse(data.readString());
      String caller = ownCaller() ? info.packageName
          : RemoteBinders.packageOf(Binder.getCallingUid());
      Object before = callingAs(provider, caller);
      try {
        switch (code) {
          case QUERY -> {
            check(caller, uri, false);
            String[] projection = data.createStringArray();
            Bundle args = data.readBundle(provider.getContext().getClassLoader());
            Cursor c = provider.query(uri, projection, args, null);
            reply.writeNoException();
            writeCursor(reply, c);
          }
          case GET_TYPE -> {
            reachable(caller, uri);
            String type = provider.getType(uri);
            reply.writeNoException();
            reply.writeString(type);
          }
          case INSERT -> {
            check(caller, uri, true);
            Uri u = provider.insert(uri, readValues(data));
            reply.writeNoException();
            reply.writeString(u == null ? null : u.toString());
          }
          case BULK_INSERT -> {
            check(caller, uri, true);
            int n = data.readInt();
            ContentValues[] values = new ContentValues[n];
            for (int i = 0; i < n; i++) values[i] = readValues(data);
            int r = provider.bulkInsert(uri, values);
            reply.writeNoException();
            reply.writeInt(r);
          }
          case UPDATE -> {
            check(caller, uri, true);
            ContentValues v = readValues(data);
            int r = provider.update(uri, v, data.readString(), data.createStringArray());
            reply.writeNoException();
            reply.writeInt(r);
          }
          case DELETE -> {
            check(caller, uri, true);
            int r = provider.delete(uri, data.readString(), data.createStringArray());
            reply.writeNoException();
            reply.writeInt(r);
          }
          case CALL -> {
            reachable(caller, uri);
            String method = data.readString(), arg = data.readString();
            Bundle extras = data.readBundle(provider.getContext().getClassLoader());
            Bundle r = provider.call(uri.getAuthority(), method, arg, extras);
            reply.writeNoException();
            reply.writeBundle(r);
          }
          case OPEN -> {
            String mode = data.readString();
            check(caller, uri, mode.contains("w") || mode.contains("a") || mode.contains("t"));
            AssetFileDescriptor afd;
            try {
              afd = provider.openAssetFile(uri, mode);
            } catch (FileNotFoundException e) {
              reply.writeNoException();
              reply.writeInt(0);
              reply.writeString(String.valueOf(e.getMessage()));
              return true;
            }
            reply.writeNoException();
            if (afd == null) {
              reply.writeInt(0);
              reply.writeString("No file for " + uri);
              return true;
            }
            reply.writeInt(1);
            // Closed here once sent, as a device closes a descriptor written with PARCELABLE_WRITE_RETURN_VALUE.
            afd.getParcelFileDescriptor().writeToParcel(reply, Parcelable.PARCELABLE_WRITE_RETURN_VALUE);
            reply.writeLong(afd.getStartOffset());
            reply.writeLong(afd.getDeclaredLength());
          }
          default -> {
            return super.onTransact(code, data, reply, flags);
          }
        }
      } catch (RuntimeException e) {
        reply.setDataPosition(0);
        reply.setDataSize(0);
        reply.writeException(e);
      } finally {
        restoreCalling(provider, before);
      }
      return true;
    }

    /**
     * For the calls Transport does not check (getType, call): a provider that is not exported answers only an app that
     * holds a grant of it, as acquireProvider would have refused any other.
     */
    private void reachable(String caller, Uri uri) {
      if (info.exported || ownCaller()) return;
      if (caller != null && grantedAny(grants, caller, java.util.Arrays.asList(info.authority.split(";")))) return;
      throw new SecurityException("Permission Denial: opening provider " + info.name + " from " + (caller == null ? "uid " + Binder.getCallingUid() : caller)
          + " that is not exported");
    }

    /** ContentProvider.Transport's checks for a call from another app's package. */
    private void check(String caller, Uri uri, boolean write) {
      if (ownCaller()) return;
      int mode = write ? Intent.FLAG_GRANT_WRITE_URI_PERMISSION : Intent.FLAG_GRANT_READ_URI_PERMISSION;
      String permission = write ? info.writePermission : info.readPermission;
      if (caller != null) {
        if (info.exported && (permission == null || holds(caller, permission))) return;
        if (granted(grants, caller, uri, mode)) return;
      }
      throw new SecurityException("Permission Denial: " + (write ? "writing " : "reading ") + info.name + " uri " + uri
          + " from " + (caller == null ? "uid " + Binder.getCallingUid() : caller)
          + (permission != null ? " requires " + permission + "," : "") + " or grantUriPermission()");
    }
  }

  private static boolean holds(String pkg, String permission) {
    SystemLink.Peer p = SystemLink.peer(pkg);
    return p != null && p.permissions().contains(permission);
  }

  /** ContentProvider.getCallingPackage() for the call: the caller's package, by reflection (best effort). */
  private static Object callingAs(ContentProvider provider, String pkg) {
    if (pkg == null) return null;
    try {
      var source = new android.content.AttributionSource.Builder(Binder.getCallingUid()).setPackageName(pkg).build();
      var m = ContentProvider.class.getDeclaredMethod("setCallingAttributionSource", android.content.AttributionSource.class);
      m.setAccessible(true);
      return new Object[] {m.invoke(provider, source)};
    } catch (ReflectiveOperationException | RuntimeException e) {
      return null;
    }
  }

  private static void restoreCalling(ContentProvider provider, Object before) {
    if (before == null) return;
    try {
      var m = ContentProvider.class.getDeclaredMethod("setCallingAttributionSource", android.content.AttributionSource.class);
      m.setAccessible(true);
      m.invoke(provider, ((Object[]) before)[0]);
    } catch (ReflectiveOperationException | RuntimeException e) {
      // Left as the call set it.
    }
  }

  // ---------------------------------------------------------------- grants

  /** A URI granted to a package (null: to this app, by another), read and/or write, or every URI under it. */
  record Grant(String pkg, Uri uri, int mode, boolean prefix) {
    boolean covers(Uri u) {
      if (uri.equals(u)) return true;
      if (!prefix) return false;
      String base = uri.toString(), s = u.toString();
      return s.startsWith(base.endsWith("/") ? base : base + "/");
    }
  }

  /** Grants this app made for its own providers' URIs, which its Stubs check. */
  private static final List<Grant> grants = new CopyOnWriteArrayList<>();

  private static boolean granted(List<Grant> list, String pkg, Uri uri, int mode) {
    for (Grant g : list) {
      if (pkg != null && !pkg.equals(g.pkg())) continue;
      if ((g.mode() & mode) != mode) continue;
      if (g.covers(uri)) return true;
    }
    return false;
  }

  /** Whether any grant in LIST (to PKG, or to anyone) is for a URI of one of AUTHORITIES. */
  private static boolean grantedAny(List<Grant> list, String pkg, List<String> authorities) {
    for (Grant g : list) {
      if (pkg != null && !pkg.equals(g.pkg())) continue;
      if (authorities.contains(g.uri().getAuthority())) return true;
    }
    return false;
  }

  /**
   * Whether URI is one of this app's own providers' that may be granted: its authority resolves to this app, and the
   * provider says grantUriPermissions (a device refuses a grant of any other: "does not allow granting of Uri
   * permissions").
   */
  private static boolean grantable(Context context, Uri uri) {
    if (uri == null || !ContentResolver.SCHEME_CONTENT.equals(uri.getScheme()) || uri.getAuthority() == null) return false;
    ProviderInfo info = context.getPackageManager().resolveContentProvider(uri.getAuthority(), 0);
    return info != null && context.getPackageName().equals(info.packageName) && info.grantUriPermissions;
  }

  /** Context.grantUriPermission: TO_PACKAGE may use URI, one of this app's, as MODE allows. */
  static void grant(Context context, String toPackage, Uri uri, int mode) {
    mode &= Intent.FLAG_GRANT_READ_URI_PERMISSION | Intent.FLAG_GRANT_WRITE_URI_PERMISSION;
    if (toPackage == null || mode == 0 || uri == null || uri.getAuthority() == null) return;
    ProviderInfo info = context.getPackageManager().resolveContentProvider(uri.getAuthority(), 0);
    if (info == null || !context.getPackageName().equals(info.packageName)) return;  // another app's: not kept here
    if (!grantable(context, uri)) {
      throw new SecurityException("Provider " + info.packageName + "/" + info.name + " does not allow granting of Uri permissions (uri " + uri + ")");
    }
    grants.add(new Grant(toPackage, uri, mode, false));
  }

  /** Context.revokeUriPermission: the grants of URI (and those under it), to one package or to all. */
  static void revoke(Context context, String pkg, Uri uri, int mode) {
    mode &= Intent.FLAG_GRANT_READ_URI_PERMISSION | Intent.FLAG_GRANT_WRITE_URI_PERMISSION;
    if (uri == null) return;
    String base = uri.toString();
    List<Grant> gone = new ArrayList<>();
    for (Grant g : grants) {
      if (pkg != null && !pkg.equals(g.pkg())) continue;
      String s = g.uri().toString();
      if (!s.equals(base) && !s.startsWith(base.endsWith("/") ? base : base + "/")) continue;
      gone.add(g);
      int left = g.mode() & ~mode;
      if (left != 0) grants.add(new Grant(g.pkg(), g.uri(), left, g.prefix()));
    }
    grants.removeAll(gone);
  }

  /**
   * An intent leaving this app for TO_PACKAGE (a copy, which this may change): the grants its flags make for this app's
   * own URIs in it. ACTIVITY: an activity's intent, whose EXTRA_STREAM moves into its ClipData first.
   */
  static void grantFor(Intent intent, String toPackage, boolean activity) {
    int mode = intent.getFlags() & (Intent.FLAG_GRANT_READ_URI_PERMISSION | Intent.FLAG_GRANT_WRITE_URI_PERMISSION);
    Context app = org.robolectric.RuntimeEnvironment.getApplication();
    // As Instrumentation.execStartActivity does before an activity starts: EXTRA_STREAM into the ClipData, with a read
    // grant for ACTION_SEND.
    try {
      if (activity && intent.migrateExtraStreamToClipData(app)) {
        mode = intent.getFlags() & (Intent.FLAG_GRANT_READ_URI_PERMISSION | Intent.FLAG_GRANT_WRITE_URI_PERMISSION);
      }
    } catch (RuntimeException e) {
      // Extras of a class this app lacks: what can be read below still counts.
    }
    if (mode == 0) return;
    boolean prefix = (intent.getFlags() & Intent.FLAG_GRANT_PREFIX_URI_PERMISSION) != 0;
    for (Uri u : uris(intent)) if (grantable(app, u)) grants.add(new Grant(toPackage, u, mode, prefix));
  }

  /** The URIs an intent carries: its data, its ClipData's, and EXTRA_STREAM. */
  static List<Uri> uris(Intent intent) {
    List<Uri> out = new ArrayList<>();
    if (intent.getData() != null) out.add(intent.getData());
    ClipData clip = intent.getClipData();
    if (clip != null) {
      for (int i = 0; i < clip.getItemCount(); i++) {
        Uri u = clip.getItemAt(i).getUri();
        if (u != null && !out.contains(u)) out.add(u);
      }
    }
    try {
      Object stream = intent.getExtras() == null ? null : intent.getExtras().get(Intent.EXTRA_STREAM);
      if (stream instanceof Uri u && !out.contains(u)) out.add(u);
      if (stream instanceof List<?> list) for (Object o : list) if (o instanceof Uri u && !out.contains(u)) out.add(u);
    } catch (RuntimeException e) {
      // Extras this app cannot read.
    }
    return out;
  }

  // ---------------------------------------------------------------- what crosses

  private static void writeValues(Parcel p, ContentValues v) {
    if (v == null) {
      p.writeInt(0);
      return;
    }
    p.writeInt(1);
    v.writeToParcel(p, 0);
  }

  private static ContentValues readValues(Parcel p) {
    return p.readInt() == 0 ? null : ContentValues.CREATOR.createFromParcel(p);
  }

  /** A Cursor, whole: its columns, its rows value by value, and its extras. Closed once written. */
  private static void writeCursor(Parcel p, Cursor c) {
    if (c == null) {
      p.writeInt(-1);
      return;
    }
    try {
      String[] columns = c.getColumnNames();
      p.writeInt(c.getCount());
      p.writeStringArray(columns);
      if (c.moveToFirst()) {
        do {
          for (int i = 0; i < columns.length; i++) {
            int type = c.getType(i);
            p.writeInt(type);
            switch (type) {
              case Cursor.FIELD_TYPE_INTEGER -> p.writeLong(c.getLong(i));
              case Cursor.FIELD_TYPE_FLOAT -> p.writeDouble(c.getDouble(i));
              case Cursor.FIELD_TYPE_STRING -> p.writeString(c.getString(i));
              case Cursor.FIELD_TYPE_BLOB -> p.writeByteArray(c.getBlob(i));
              default -> {}
            }
          }
        } while (c.moveToNext());
      }
      p.writeBundle(c.getExtras());
    } finally {
      c.close();
    }
  }

  private static Cursor readCursor(Parcel p) {
    int count = p.readInt();
    if (count < 0) return null;
    String[] columns = p.createStringArray();
    MatrixCursor m = new MatrixCursor(columns, Math.max(count, 1));
    for (int r = 0; r < count; r++) {
      Object[] row = new Object[columns.length];
      for (int i = 0; i < columns.length; i++) {
        row[i] = switch (p.readInt()) {
          case Cursor.FIELD_TYPE_INTEGER -> p.readLong();
          case Cursor.FIELD_TYPE_FLOAT -> p.readDouble();
          case Cursor.FIELD_TYPE_STRING -> p.readString();
          case Cursor.FIELD_TYPE_BLOB -> p.createByteArray();
          default -> null;
        };
      }
      m.addRow(row);
    }
    Bundle extras = p.readBundle();
    if (extras != null && !extras.isEmpty()) m.setExtras(extras);
    return m;
  }
}
