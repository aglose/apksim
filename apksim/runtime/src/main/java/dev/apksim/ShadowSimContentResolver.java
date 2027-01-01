package dev.apksim;

import android.content.ContentProvider;
import android.content.ContentProviderClient;
import android.content.ContentProviderOperation;
import android.content.ContentProviderResult;
import android.content.ContentResolver;
import android.content.ContentValues;
import android.content.Context;
import android.content.IContentProvider;
import android.content.OperationApplicationException;
import android.database.ContentObserver;
import android.database.Cursor;
import android.net.Uri;
import android.os.Bundle;
import android.os.CancellationSignal;
import java.io.FileNotFoundException;
import java.io.InputStream;
import java.io.OutputStream;
import java.lang.reflect.Method;
import java.util.ArrayList;
import org.robolectric.annotation.Implementation;
import org.robolectric.annotation.Implements;
import org.robolectric.annotation.RealObject;
import org.robolectric.shadows.ShadowContentResolver;
import org.robolectric.util.ReflectionHelpers;

/**
 * Enforces cross-app {@link ContentProvider} access control, URI permission grants, and calling UID/attribution
 * propagation in shared-JVM desktop mode ({@link DesktopIpc#active}). Single-app launches and test runs pay a single
 * volatile check on {@link DesktopIpc#active} and delegate straight to {@link ShadowContentResolver}.
 */
@Implements(ContentResolver.class)
public class ShadowSimContentResolver extends ShadowContentResolver {
  @RealObject private ContentResolver real;

  private static final Method GET_CLIENT;

  static {
    try {
      GET_CLIENT = ShadowContentResolver.class.getDeclaredMethod("getContentProviderClient", ContentProvider.class, boolean.class);
      GET_CLIENT.setAccessible(true);
    } catch (NoSuchMethodException e) {
      throw new ExceptionInInitializerError(e);
    }
  }

  private String callerPkg() {
    Context ctx = ReflectionHelpers.getField(real, "mContext");
    return DesktopIpc.callerPackage(ctx);
  }

  private static DesktopProviders.ProviderRecord crossAppTarget(Uri uri, String callerPkg) {
    DesktopProviders.ProviderRecord rec = DesktopProviders.lookup(uri);
    return rec != null && !rec.ownerPkg.equals(callerPkg) ? rec : null;
  }

  private static DesktopProviders.ProviderRecord crossAppTarget(String authority, String callerPkg) {
    DesktopProviders.ProviderRecord rec = DesktopProviders.lookup(authority);
    return rec != null && !rec.ownerPkg.equals(callerPkg) ? rec : null;
  }

  private ContentProviderClient wrapClient(ContentProvider provider, boolean stable) {
    try {
      return (ContentProviderClient) GET_CLIENT.invoke(this, provider, stable);
    } catch (ReflectiveOperationException e) {
      throw new IllegalStateException(e);
    }
  }

  /** Reaches the observers in the app's other processes too, as the system's content service does ({@link AppProcesses}). */
  @Implementation
  @Override
  protected void notifyChange(Uri uri, ContentObserver observer, int flags) {
    super.notifyChange(uri, observer, flags);
    if (AppProcesses.on) AppProcesses.tellObservers(uri, flags);
  }

  @Implementation(minSdk = 26, methodName = "query")
  protected Cursor queryWithArgs(Uri uri, String[] projection, Bundle queryArgs, CancellationSignal cancellationSignal) {
    if (DesktopIpc.active) {
      String caller = callerPkg();
      DesktopProviders.ProviderRecord rec = crossAppTarget(uri, caller);
      if (rec != null) {
        DesktopProviders.checkAccess(rec, caller, uri, false);
        Bundle args = DesktopBinders.copyBundle(queryArgs, caller, rec.ownerPkg);
        return DesktopProviders.invokeUnchecked(rec, caller, () -> rec.provider.query(uri, projection, args, cancellationSignal));
      }
    }
    return query(uri, projection, queryArgs, cancellationSignal);
  }

  @Implementation
  @Override
  protected Cursor query(Uri uri, String[] projection, String selection, String[] selectionArgs, String sortOrder) {
    if (DesktopIpc.active) {
      String caller = callerPkg();
      DesktopProviders.ProviderRecord rec = crossAppTarget(uri, caller);
      if (rec != null) {
        DesktopProviders.checkAccess(rec, caller, uri, false);
        return DesktopProviders.invokeUnchecked(rec, caller,
            () -> rec.provider.query(uri, projection, selection, selectionArgs, sortOrder));
      }
    }
    return super.query(uri, projection, selection, selectionArgs, sortOrder);
  }

  @Implementation
  @Override
  protected Cursor query(Uri uri, String[] projection, String selection, String[] selectionArgs, String sortOrder,
      CancellationSignal cancellationSignal) {
    if (DesktopIpc.active) {
      String caller = callerPkg();
      DesktopProviders.ProviderRecord rec = crossAppTarget(uri, caller);
      if (rec != null) {
        DesktopProviders.checkAccess(rec, caller, uri, false);
        return DesktopProviders.invokeUnchecked(rec, caller,
            () -> rec.provider.query(uri, projection, selection, selectionArgs, sortOrder, cancellationSignal));
      }
    }
    return super.query(uri, projection, selection, selectionArgs, sortOrder, cancellationSignal);
  }

  @Implementation
  @Override
  protected Uri insert(Uri uri, ContentValues values) {
    if (DesktopIpc.active) {
      String caller = callerPkg();
      DesktopProviders.ProviderRecord rec = crossAppTarget(uri, caller);
      if (rec != null) {
        DesktopProviders.checkAccess(rec, caller, uri, true);
        return DesktopProviders.invokeUnchecked(rec, caller, () -> rec.provider.insert(uri, values));
      }
    }
    return super.insert(uri, values);
  }

  @Implementation
  @Override
  protected int bulkInsert(Uri uri, ContentValues[] values) {
    if (DesktopIpc.active) {
      String caller = callerPkg();
      DesktopProviders.ProviderRecord rec = crossAppTarget(uri, caller);
      if (rec != null) {
        DesktopProviders.checkAccess(rec, caller, uri, true);
        return DesktopProviders.invokeUnchecked(rec, caller, () -> rec.provider.bulkInsert(uri, values));
      }
    }
    return super.bulkInsert(uri, values);
  }

  @Implementation
  @Override
  protected int update(Uri uri, ContentValues values, String where, String[] selectionArgs) {
    if (DesktopIpc.active) {
      String caller = callerPkg();
      DesktopProviders.ProviderRecord rec = crossAppTarget(uri, caller);
      if (rec != null) {
        DesktopProviders.checkAccess(rec, caller, uri, true);
        return DesktopProviders.invokeUnchecked(rec, caller, () -> rec.provider.update(uri, values, where, selectionArgs));
      }
    }
    return super.update(uri, values, where, selectionArgs);
  }

  @Implementation
  @Override
  protected int delete(Uri uri, String where, String[] selectionArgs) {
    if (DesktopIpc.active) {
      String caller = callerPkg();
      DesktopProviders.ProviderRecord rec = crossAppTarget(uri, caller);
      if (rec != null) {
        DesktopProviders.checkAccess(rec, caller, uri, true);
        return DesktopProviders.invokeUnchecked(rec, caller, () -> rec.provider.delete(uri, where, selectionArgs));
      }
    }
    return super.delete(uri, where, selectionArgs);
  }

  @Implementation
  @Override
  protected String getType(Uri uri) {
    if (DesktopIpc.active) {
      String caller = callerPkg();
      DesktopProviders.ProviderRecord rec = crossAppTarget(uri, caller);
      if (rec != null) {
        DesktopProviders.checkReachable(rec, caller, uri);
        return DesktopProviders.invokeUnchecked(rec, caller, () -> rec.provider.getType(uri));
      }
    }
    return super.getType(uri);
  }

  @Implementation
  @Override
  protected Bundle call(Uri uri, String method, String arg, Bundle extras) {
    if (DesktopIpc.active) {
      String caller = callerPkg();
      DesktopProviders.ProviderRecord rec = crossAppTarget(uri, caller);
      if (rec != null) {
        DesktopProviders.checkReachable(rec, caller, uri);
        return DesktopProviders.call(rec, caller, uri.getAuthority(), method, arg, extras);
      }
    }
    return super.call(uri, method, arg, extras);
  }

  @Implementation
  @Override
  protected ContentProviderResult[] applyBatch(String authority, ArrayList<ContentProviderOperation> operations)
      throws OperationApplicationException {
    if (DesktopIpc.active) {
      String caller = callerPkg();
      DesktopProviders.ProviderRecord rec = crossAppTarget(authority, caller);
      if (rec != null) {
        DesktopProviders.checkBatch(rec, caller, operations);
        try {
          return DesktopProviders.invoke(rec, caller, () -> rec.provider.applyBatch(authority, operations));
        } catch (OperationApplicationException | RuntimeException e) {
          throw e;
        } catch (Exception e) {
          throw new RuntimeException(e);
        }
      }
    }
    return super.applyBatch(authority, operations);
  }

  @Implementation
  @Override
  protected InputStream openInputStream(Uri uri) throws FileNotFoundException {
    if (DesktopIpc.active) {
      String caller = callerPkg();
      DesktopProviders.ProviderRecord rec = crossAppTarget(uri, caller);
      if (rec != null) DesktopProviders.checkMode(rec, caller, uri, "r");
    }
    return super.openInputStream(uri);
  }

  @Implementation
  @Override
  protected OutputStream openOutputStream(Uri uri) throws FileNotFoundException {
    if (DesktopIpc.active) {
      String caller = callerPkg();
      DesktopProviders.ProviderRecord rec = crossAppTarget(uri, caller);
      if (rec != null) DesktopProviders.checkMode(rec, caller, uri, "w");
    }
    return super.openOutputStream(uri);
  }

  @Implementation
  @Override
  protected OutputStream openOutputStream(Uri uri, String mode) throws FileNotFoundException {
    if (DesktopIpc.active) {
      String caller = callerPkg();
      DesktopProviders.ProviderRecord rec = crossAppTarget(uri, caller);
      if (rec != null) DesktopProviders.checkMode(rec, caller, uri, mode);
    }
    return super.openOutputStream(uri, mode);
  }

  @Implementation
  @Override
  protected IContentProvider acquireProvider(String name) {
    if (DesktopIpc.active) {
      String caller = callerPkg();
      DesktopProviders.ProviderRecord rec = crossAppTarget(name, caller);
      if (rec != null) {
        DesktopProviders.checkReachable(rec, caller, null);
        return DesktopProviders.guarded(rec, caller).getIContentProvider();
      }
    }
    return super.acquireProvider(name);
  }

  @Implementation
  @Override
  protected IContentProvider acquireProvider(Uri uri) {
    if (DesktopIpc.active) {
      String caller = callerPkg();
      DesktopProviders.ProviderRecord rec = crossAppTarget(uri, caller);
      if (rec != null) {
        DesktopProviders.checkReachable(rec, caller, uri);
        return DesktopProviders.guarded(rec, caller).getIContentProvider();
      }
    }
    return super.acquireProvider(uri);
  }

  @Implementation
  @Override
  protected IContentProvider acquireUnstableProvider(String name) {
    if (DesktopIpc.active) {
      String caller = callerPkg();
      DesktopProviders.ProviderRecord rec = crossAppTarget(name, caller);
      if (rec != null) {
        DesktopProviders.checkReachable(rec, caller, null);
        return DesktopProviders.guarded(rec, caller).getIContentProvider();
      }
    }
    return super.acquireUnstableProvider(name);
  }

  @Implementation(methodName = "acquireUnstableProvider")
  protected IContentProvider acquireUnstableProviderUri(Uri uri) {
    if (DesktopIpc.active) {
      String caller = callerPkg();
      DesktopProviders.ProviderRecord rec = crossAppTarget(uri, caller);
      if (rec != null) {
        DesktopProviders.checkReachable(rec, caller, uri);
        return DesktopProviders.guarded(rec, caller).getIContentProvider();
      }
    }
    return acquireUnstableProvider(uri);
  }

  @Implementation
  @Override
  protected ContentProviderClient acquireContentProviderClient(String name) {
    if (DesktopIpc.active) {
      String caller = callerPkg();
      DesktopProviders.ProviderRecord rec = crossAppTarget(name, caller);
      if (rec != null) {
        DesktopProviders.checkReachable(rec, caller, null);
        return wrapClient(DesktopProviders.guarded(rec, caller), true);
      }
    }
    return super.acquireContentProviderClient(name);
  }

  @Implementation
  @Override
  protected ContentProviderClient acquireContentProviderClient(Uri uri) {
    if (DesktopIpc.active) {
      String caller = callerPkg();
      DesktopProviders.ProviderRecord rec = crossAppTarget(uri, caller);
      if (rec != null) {
        DesktopProviders.checkReachable(rec, caller, uri);
        return wrapClient(DesktopProviders.guarded(rec, caller), true);
      }
    }
    return super.acquireContentProviderClient(uri);
  }

  @Implementation
  @Override
  protected ContentProviderClient acquireUnstableContentProviderClient(String name) {
    if (DesktopIpc.active) {
      String caller = callerPkg();
      DesktopProviders.ProviderRecord rec = crossAppTarget(name, caller);
      if (rec != null) {
        DesktopProviders.checkReachable(rec, caller, null);
        return wrapClient(DesktopProviders.guarded(rec, caller), false);
      }
    }
    return super.acquireUnstableContentProviderClient(name);
  }

  @Implementation
  @Override
  protected ContentProviderClient acquireUnstableContentProviderClient(Uri uri) {
    if (DesktopIpc.active) {
      String caller = callerPkg();
      DesktopProviders.ProviderRecord rec = crossAppTarget(uri, caller);
      if (rec != null) {
        DesktopProviders.checkReachable(rec, caller, uri);
        return wrapClient(DesktopProviders.guarded(rec, caller), false);
      }
    }
    return super.acquireUnstableContentProviderClient(uri);
  }
}
