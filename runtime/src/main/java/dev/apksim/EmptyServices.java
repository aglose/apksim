package dev.apksim;

import android.app.SearchManager;
import android.app.SearchableInfo;
import android.content.Context;
import android.content.RestrictionsManager;
import android.content.pm.LauncherApps;
import android.content.pm.PackageInstaller;
import android.os.Binder;
import android.os.Bundle;
import android.os.IBinder;
import android.os.IRemoteCallback;
import android.os.RemoteException;
import android.os.ResultReceiver;
import android.view.autofill.AutofillId;
import android.view.translation.ITranslationManager;
import android.view.translation.TranslationContext;
import android.view.translation.TranslationManager;
import android.view.translation.TranslationSpec;
import android.view.translation.UiTranslationSpec;
import com.android.internal.os.IResultReceiver;
import java.util.ArrayList;
import java.util.List;
import java.util.concurrent.Executor;
import org.robolectric.annotation.Implementation;
import org.robolectric.annotation.Implements;
import org.robolectric.annotation.RealObject;
import org.robolectric.shadow.api.Shadow;
import org.robolectric.shadows.ShadowLauncherApps;
import org.robolectric.shadows.ShadowRestrictionsManager;
import org.robolectric.shadows.ShadowSearchManager;
import org.robolectric.shadows.ShadowTranslationManager;
import org.robolectric.util.ReflectionHelpers.ClassParameter;

/**
 * System services with nothing to tell, answering as a device's do then: an empty Bundle or list, or a refusal at once.
 * Robolectric's answer null (a crash in Kotlin, which takes these for non-null), throw UnsupportedOperationException or
 * never answer. What a test set through their shadows wins.
 */
final class EmptyServices {
  private EmptyServices() {}

  /** No device policy: an unmanaged device's app restrictions are an empty Bundle, and no admin set any. */
  @Implements(RestrictionsManager.class)
  public static class ShadowSimRestrictionsManager extends ShadowRestrictionsManager {
    @Implementation
    @Override
    protected Bundle getApplicationRestrictions() {
      Bundle set = super.getApplicationRestrictions();
      return set == null ? new Bundle() : set;
    }

    @Implementation
    protected List<Bundle> getApplicationRestrictionsPerAdmin() {
      List<Bundle> out = new ArrayList<>();
      Bundle set = super.getApplicationRestrictions();
      if (set != null) out.add(new Bundle(set));
      return out;
    }
  }

  @Implements(SearchManager.class)
  public static class ShadowSimSearchManager extends ShadowSearchManager {
    @Implementation
    protected List<SearchableInfo> getSearchablesInGlobalSearch() {
      return new ArrayList<>();
    }
  }

  /** No package installer sessions, so a callback for them has nothing to hear. */
  @Implements(LauncherApps.class)
  public static class ShadowSimLauncherApps extends ShadowLauncherApps {
    @Implementation
    @Override
    protected List<PackageInstaller.SessionInfo> getAllPackageInstallerSessions() {
      return new ArrayList<>();
    }

    @Implementation
    @Override
    protected void registerPackageInstallerSessionCallback(Executor executor, PackageInstaller.SessionCallback callback) {}

    @Implementation
    @Override
    protected void unregisterPackageInstallerSessionCallback(PackageInstaller.SessionCallback callback) {}
  }

  /**
   * A device without a translation service: the system refuses each request at once, so the settings intent is null and
   * a translator cannot be made. Robolectric's stand-in for the system never answered, and the caller (the main thread,
   * often) waited out the framework's 60 s.
   */
  @Implements(value = TranslationManager.class, isInAndroidSdk = false)
  public static class ShadowSimTranslationManager extends ShadowTranslationManager {
    @RealObject private TranslationManager real;

    @Implementation
    protected void __constructor__(Context context, ITranslationManager service) {
      Shadow.invokeConstructor(TranslationManager.class, real, ClassParameter.from(Context.class, context),
          ClassParameter.from(ITranslationManager.class, new NoTranslation()));
    }
  }

  private static final class NoTranslation implements ITranslationManager {
    private final IBinder binder = new Binder();

    @Override
    public IBinder asBinder() {
      return binder;
    }

    @Override
    public void getServiceSettingsActivity(IResultReceiver result, int userId) throws RemoteException {
      result.send(TranslationManager.STATUS_SYNC_CALL_FAIL, null);
    }

    @Override
    public void onSessionCreated(TranslationContext context, int sessionId, IResultReceiver receiver, int userId) throws RemoteException {
      receiver.send(TranslationManager.STATUS_SYNC_CALL_FAIL, null);
    }

    @Override
    public void onTranslationCapabilitiesRequest(int source, int target, ResultReceiver receiver, int userId) {
      receiver.send(TranslationManager.STATUS_SYNC_CALL_FAIL, null);
    }

    @Override
    public void registerTranslationCapabilityCallback(IRemoteCallback callback, int userId) {}

    @Override
    public void unregisterTranslationCapabilityCallback(IRemoteCallback callback, int userId) {}

    @Override
    public void updateUiTranslationState(int state, TranslationSpec source, TranslationSpec target, List<AutofillId> views,
        IBinder token, int taskId, UiTranslationSpec spec, int userId) {}

    @Override
    public void registerUiTranslationStateCallback(IRemoteCallback callback, int userId) {}

    @Override
    public void unregisterUiTranslationStateCallback(IRemoteCallback callback, int userId) {}

    @Override
    public void onTranslationFinished(boolean activityDestroyed, IBinder token, android.content.ComponentName name, int userId) {}
  }
}
