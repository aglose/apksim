package dev.apksim;

import static org.robolectric.util.reflector.Reflector.reflector;

import android.app.ActivityThread;
import android.app.LoadedApk;
import android.content.pm.ApplicationInfo;
import android.content.res.CompatibilityInfo;
import org.robolectric.annotation.Implementation;
import org.robolectric.annotation.Implements;
import org.robolectric.shadows.ShadowActivityThread;
import org.robolectric.shadows.ShadowApplication;
import org.robolectric.shadows.ShadowProcess;
import org.robolectric.util.reflector.Direct;
import org.robolectric.util.reflector.ForType;
import org.robolectric.util.reflector.Static;

/**
 * Gives {@link ActivityThread} the real process name before {@code Application.attachBaseContext}:
 *
 * <ul>
 *   <li>During {@code Application}'s static initializer, Robolectric's {@code AndroidTestEnvironment} has loaded the
 *       class through {@code Class.forName} before setting {@code mBoundApplication}; {@code currentProcessName()}
 *       would return {@code null} and {@code getProcessName()} would throw {@code NullPointerException}. Both fall back
 *       to {@link ShadowSimProcess#startingProcessName()} while {@code mBoundApplication} is still {@code null}.
 *   <li>Once {@code AndroidTestEnvironment} creates {@code mBoundApplication}, it binds {@code packageName} rather than
 *       {@code ApplicationInfo.processName} or {@link AppProcesses#name(String)}, and only corrects it in
 *       {@code ShadowSimApplication.callAttach}. The immediately following {@code getPackageInfo} call runs before
 *       {@code AppComponentFactory} and {@code Application}'s constructor, so correcting {@code mBoundApplication}
 *       there makes {@code Application.getProcessName()}, {@code ActivityThread.currentProcessName()}, and
 *       {@code ActivityThread.getProcessName()} match a device from the first line of app code without overwriting
 *       later {@code ShadowApplication.setProcessName} calls in tests.
 * </ul>
 *
 * <p>In a test run the suite's runner is registered there too, before the Application's class is asked for
 * ({@link SuiteRunner#take}).
 */
@Implements(value = ActivityThread.class, isInAndroidSdk = false)
public class ShadowSimActivityThread extends ShadowActivityThread {
  private boolean initialProcessNamed;

  @Implementation
  protected static String currentProcessName() {
    ActivityThread thread = (ActivityThread) ShadowActivityThread.currentActivityThread();
    if (thread != null && reflector(ActivityThreadReflector.class, thread).getBoundApplication() != null) {
      return reflector(DirectActivityThread.class).currentProcessName();
    }
    return ShadowSimProcess.startingProcessName();
  }

  @Implementation
  protected String getProcessName() {
    if (reflector(ActivityThreadReflector.class, realActivityThread).getBoundApplication() != null) {
      return reflector(DirectActivityThread.class, realActivityThread).getProcessName();
    }
    return ShadowSimProcess.startingProcessName();
  }

  @Implementation
  protected LoadedApk getPackageInfo(ApplicationInfo aInfo, CompatibilityInfo compatInfo, int flags) {
    bindProcessNameIfInitial(aInfo);
    return reflector(DirectActivityThread.class, realActivityThread).getPackageInfo(aInfo, compatInfo, flags);
  }

  private void bindProcessNameIfInitial(ApplicationInfo aInfo) {
    if (initialProcessNamed || aInfo == null || "android".equals(aInfo.packageName)) return;
    if (reflector(ActivityThreadReflector.class, realActivityThread).getBoundApplication() == null) return;
    initialProcessNamed = true;
    if (TestActivities.testRun()) SuiteRunner.take();
    String process = aInfo.processName != null && !aInfo.processName.isEmpty() ? aInfo.processName : aInfo.packageName;
    if (process != null && process.startsWith(":") && aInfo.packageName != null) process = aInfo.packageName + process;
    if (AppProcesses.on && process != null) process = AppProcesses.name(process);
    if (process != null) {
      ShadowApplication.setProcessName(process);
      ShadowProcess.setProcessName(process);
    }
  }

  @ForType(ActivityThread.class)
  interface DirectActivityThread {
    @Static
    @Direct
    String currentProcessName();

    @Direct
    String getProcessName();

    @Direct
    LoadedApk getPackageInfo(ApplicationInfo aInfo, CompatibilityInfo compatInfo, int flags);
  }
}
