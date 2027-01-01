package dev.apksim;

import android.app.admin.DevicePolicyManager;
import android.app.admin.ManagedSubscriptionsPolicy;
import android.content.ContentProviderClient;
import android.content.ContentResolver;
import android.content.Context;
import android.content.pm.PackageInstaller;
import android.content.pm.PackageManager;
import android.location.GnssCapabilities;
import android.location.LocationManager;
import android.media.IMediaCommunicationService;
import android.media.MediaCommunicationManager;
import android.os.Bundle;
import android.os.PerformanceHintManager;
import android.os.Process;
import android.os.ProfilingFrameworkInitializer;
import android.os.ProfilingServiceManager;
import android.os.RemoteException;
import android.provider.ContactsContract;
import android.provider.E2eeContactKeysManager;
import android.service.autofill.UserData;
import android.view.autofill.AutofillManager;
import java.util.ArrayList;
import java.util.Collections;
import java.util.List;
import java.util.Map;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.atomic.AtomicLong;
import org.robolectric.RuntimeEnvironment;
import org.robolectric.annotation.Implementation;
import org.robolectric.annotation.Implements;
import org.robolectric.shadows.ShadowAutofillManager;
import org.robolectric.shadows.ShadowDevicePolicyManager;
import org.robolectric.shadows.ShadowLocationManager;
import org.robolectric.shadows.ShadowPackageInstaller;

/**
 * Manager getters that threw, or gave null, because Robolectric's binder answers null for every call and the framework
 * expects an object: each shadow adds what a device with nothing set up answers
 * (docs/internals/robolectric-overrides.md "Services Robolectric lacks"). What a test sets through Robolectric wins.
 */
public final class ServiceAnswers {
  private ServiceAnswers() {}

  /** No staged session: creating one takes a permission an app cannot hold. */
  @Implements(PackageInstaller.class)
  public static class ShadowSimPackageInstaller extends ShadowPackageInstaller {
    @Implementation
    protected List<PackageInstaller.SessionInfo> getStagedSessions() {
      return new ArrayList<>();
    }
  }

  @Implements(DevicePolicyManager.class)
  public static class ShadowSimDevicePolicyManager extends ShadowDevicePolicyManager {
    /** The default: no work profile has its own SIMs. */
    @Implementation
    protected ManagedSubscriptionsPolicy getManagedSubscriptionsPolicy() {
      return new ManagedSubscriptionsPolicy(ManagedSubscriptionsPolicy.TYPE_ALL_PERSONAL_SUBSCRIPTIONS);
    }

    /** A device throws without REQUEST_PASSWORD_COMPLEXITY (issue 955). Device owners are not modelled. */
    @Implementation
    @Override
    protected int getPasswordComplexity() {
      PermissionGuards.need("android.permission.REQUEST_PASSWORD_COMPLEXITY");
      return super.getPasswordComplexity();
    }
  }

  @Implements(LocationManager.class)
  public static class ShadowSimLocationManager extends ShadowLocationManager {
    /** The simulated GPS gives positions and nothing else (no measurements, navigation messages, antenna info). */
    @Implementation
    @Override
    protected GnssCapabilities getGnssCapabilities() {
      GnssCapabilities set = super.getGnssCapabilities();
      return set != null ? set : new GnssCapabilities.Builder().build();
    }
  }

  /** The framework asks its MediaServiceManager for the service, which Robolectric never sets. */
  @Implements(MediaCommunicationManager.class)
  public static class ShadowSimMediaCommunication {
    @Implementation
    protected IMediaCommunicationService getService() {
      return IMediaCommunicationService.Stub.asInterface(SimServices.binder("media_communication"));
    }
  }

  /**
   * A device's ActivityThread sets this and Robolectric does not, so ProfilingManager's first call was a
   * NullPointerException, which kept Crashlytics from starting. What it leads to is {@link SimServices}' "profiling_service".
   */
  @Implements(ProfilingFrameworkInitializer.class)
  public static class ShadowSimProfiling {
    @Implementation
    protected static ProfilingServiceManager getProfilingServiceManager() {
      return new ProfilingServiceManager();
    }
  }

  /** Contact keys without a contacts provider: the permission a device checks, then no keys. One a test adds is asked. */
  @Implements(E2eeContactKeysManager.class)
  public static class ShadowSimContactKeys {
    @Implementation
    protected Bundle nullSafeCall(ContentResolver resolver, String method, Bundle extras) {
      try (ContentProviderClient client = resolver.acquireContentProviderClient(ContactsContract.AUTHORITY_URI)) {
        if (client != null) return client.call(method, null, extras);
      } catch (RemoteException e) {
        throw e.rethrowAsRuntimeException();
      }
      String permission = method.startsWith("get") ? "android.permission.READ_CONTACTS" : "android.permission.WRITE_CONTACTS";
      Context app = RuntimeEnvironment.getApplication();
      if (app.checkSelfPermission(permission) != PackageManager.PERMISSION_GRANTED) {
        throw new SecurityException("Permission Denial: opening the contact keys provider from " + app.getPackageName() + " (pid="
            + Process.myPid() + ", uid=" + Process.myUid() + ") requires " + permission);
      }
      return null;
    }
  }

  /** Without an autofill service (apksim fills forms itself, {@link Autofill}), and the app is none: no user data. */
  @Implements(AutofillManager.class)
  public static class ShadowSimAutofillManager extends ShadowAutofillManager {
    @Implementation
    protected UserData getUserData() {
      return null;
    }

    @Implementation
    protected String getUserDataId() {
      return null;
    }

    @Implementation
    protected void setUserData(UserData data) {}

    @Implementation
    protected boolean isFieldClassificationEnabled() {
      return false;
    }

    @Implementation
    protected String getDefaultFieldClassificationAlgorithm() {
      return null;
    }

    @Implementation
    protected List<String> getAvailableFieldClassificationAlgorithms() {
      return Collections.emptyList();
    }
  }

  /** Hint sessions that take the app's reports and change nothing: the Mac schedules the threads. */
  @Implements(PerformanceHintManager.class)
  public static class ShadowSimPerformanceHint {
    /** The API 37 emulator's. */
    private static final long RATE_NANOS = 1_000_000;
    private static final AtomicLong IDS = new AtomicLong();
    private static final Map<Long, int[]> SESSIONS = new ConcurrentHashMap<>();  // until closed, or finalized

    @Implementation
    protected static long nativeAcquireManager() {
      return 1;
    }

    @Implementation
    protected static long nativeGetPreferredUpdateRateNanos(long manager) {
      return RATE_NANOS;
    }

    @Implementation
    protected static long nativeCreateSession(long manager, int[] tids, long targetNanos) {
      long id = IDS.incrementAndGet();
      SESSIONS.put(id, tids.clone());
      return id;
    }

    @Implementation
    protected static int[] nativeGetThreadIds(long session) {
      int[] tids = SESSIONS.get(session);
      return tids == null ? null : tids.clone();
    }

    @Implementation
    protected static void nativeSetThreads(long session, int[] tids) {
      SESSIONS.replace(session, tids.clone());
    }

    @Implementation
    protected static void nativeCloseSession(long session) {
      SESSIONS.remove(session);
    }

    @Implementation
    protected static void nativeUpdateTargetWorkDuration(long session, long nanos) {}

    @Implementation
    protected static void nativeReportActualWorkDuration(long session, long nanos) {}

    @Implementation
    protected static void nativeReportActualWorkDuration(long session, long start, long total, long cpu, long gpu) {}

    @Implementation
    protected static void nativeSendHint(long session, int hint) {}

    @Implementation
    protected static void nativeSetPreferPowerEfficiency(long session, boolean enabled) {}
  }
}
