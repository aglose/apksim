package dev.apksim;

import android.app.Application;
import android.app.backup.BackupAgent;
import android.app.backup.FullBackup;
import android.app.backup.FullBackupDataOutput;
import android.content.Context;
import android.content.ContextWrapper;
import android.content.pm.ApplicationInfo;
import android.content.pm.PackageManager;
import java.io.File;
import java.io.IOException;
import java.nio.file.NoSuchFileException;
import java.nio.file.Path;
import org.robolectric.annotation.Implementation;
import org.robolectric.annotation.Implements;
import org.robolectric.util.ReflectionHelpers;
import org.robolectric.util.ReflectionHelpers.ClassParameter;

/**
 * Android's auto backup for `data backup DIR [cloud|d2d]` ({@link SavedData}): which of the app's files a backup to the
 * cloud, or a transfer to a new phone, takes. The framework's own BackupAgent.onFullBackup decides it, the app's agent
 * where it has one, by android:dataExtractionRules or android:fullBackupContent; native code then writes each file it
 * names to a tar stream, and here {@link ShadowSimFullBackup} hands it to a {@link Sink} there and then, as an agent may delete it after.
 *
 * <p>The agent runs in the app's process, on the main thread. A device starts a process for it, where it is called on a
 * binder thread: an agent that waits for the main thread would hang here.
 */
final class Backups {
  /** What the cloud transport takes of one app (BackupManager: 25 MB); a transfer has no limit. */
  private static final long CLOUD_QUOTA = 25L * 1024 * 1024;
  private static final int CLOUD = 0, DEVICE_TRANSFER = 1;  // BackupAnnotations.BackupDestination
  private static final int FULL = 0, RESTORE = 1;  // BackupAnnotations.OperationType: BACKUP, RESTORE

  private Backups() {}

  /** Nothing of this app is backed up, and why. */
  static final class Disabled extends Exception {
    Disabled(String why) {
      super(why);
    }
  }

  /** Takes a file of the backup, and answers its size (0 for one that is not the app's). */
  interface Sink {
    long take(Path file) throws IOException;
  }

  private static Sink sink;
  private static long size;

  /** Gives `to` each file that a backup takes now. */
  static void run(Application app, boolean cloud, Sink to) throws Disabled, IOException {
    ApplicationInfo info = app.getApplicationInfo();
    if ((info.flags & ApplicationInfo.FLAG_ALLOW_BACKUP) == 0 && (cloud || info.targetSdkVersion < 31)) {
      throw new Disabled(cloud ? "android:allowBackup is false" : "android:allowBackup is false, and below targetSdk 31 that covers a transfer too");
    }
    if (info.backupAgentName != null && (info.flags & ApplicationInfo.FLAG_FULL_BACKUP_ONLY) == 0) {
      throw new Disabled("the app has a key/value backup agent (no android:fullBackupOnly), which is not run here");
    }
    boolean secure = app.getSystemService(android.app.KeyguardManager.class).isDeviceSecure();
    int flags = !cloud ? BackupAgent.FLAG_DEVICE_TO_DEVICE_TRANSFER : secure ? BackupAgent.FLAG_CLIENT_SIDE_ENCRYPTION_ENABLED : 0;
    long quota = cloud ? CLOUD_QUOTA : Long.MAX_VALUE;
    sink = to;
    size = 0;
    BackupAgent agent = null;
    Watchdog.release();  // the agent is the app's code, and can be what does not answer
    try {
      agent = agent(app, cloud ? CLOUD : DEVICE_TRANSFER, FULL);
      agent.onFullBackup(new FullBackupDataOutput(quota, flags));
      if (size > quota) {
        agent.onQuotaExceeded(size, quota);
        throw new Disabled("the app's " + size + " bytes are over the " + quota + " that the cloud takes");
      }
    } finally {
      sink = null;
      try {
        if (agent != null) agent.onDestroy();
      } finally {
        Watchdog.hold();
      }
    }
  }

  /** Whether the cloud's rules are the app's own (`dataExtractionRules`, `fullBackupContent`), for the answer. */
  static String rules(Application app) {
    ApplicationInfo info = app.getApplicationInfo();
    if (info.targetSdkVersion >= 31 && info.dataExtractionRulesRes != 0) return "dataExtractionRules";
    return info.fullBackupContent != 0 ? "fullBackupContent" : "none";
  }

  /** A launch on a backup (`--data-from`): the app's agent hears of it before the app starts, as on the new phone. */
  static void restored(Application app, boolean cloud) {
    if (app.getApplicationInfo().backupAgentName == null) return;
    BackupAgent agent = agent(app, cloud ? CLOUD : DEVICE_TRANSFER, RESTORE);
    agent.onRestoreFinished();
    agent.onDestroy();
  }

  private static BackupAgent agent(Application app, int destination, int operation) {
    String name = app.getApplicationInfo().backupAgentName;
    if (name == null) name = "android.app.backup.FullBackupAgent";
    try {
      BackupAgent agent = (BackupAgent) Class.forName(name, true, app.getClassLoader()).getDeclaredConstructor().newInstance();
      ReflectionHelpers.callInstanceMethod(BackupAgent.class, agent, "attach", ClassParameter.from(Context.class, context(app)));
      agent.onCreate(android.os.Process.myUserHandle(), destination, operation);
      return agent;
    } catch (ReflectiveOperationException e) {
      throw new IllegalStateException("the backup agent " + name + ": " + e, e);
    }
  }

  /**
   * What the agent is attached to. A device runs a full backup or restore in restricted mode: the process has a plain
   * Application, not the app's class, unless the app's manifest property says it wants its own.
   */
  private static Context context(Application app) throws ReflectiveOperationException {
    try {
      if (!app.getPackageManager().getProperty(PackageManager.PROPERTY_USE_RESTRICTED_BACKUP_MODE, app.getPackageName()).getBoolean()) return app;
    } catch (PackageManager.NameNotFoundException e) {
      // not declared
    }
    Application plain = new Application();
    Context context = new ContextWrapper(app.getBaseContext()) {
      @Override
      public Context getApplicationContext() {
        return plain;
      }
    };
    ReflectionHelpers.callInstanceMethod(ContextWrapper.class, plain, "attachBaseContext", ClassParameter.from(Context.class, context));
    return context;
  }

  /** Its native half writes a file of the backup, or a folder, to the transport's stream. */
  @Implements(value = FullBackup.class, isInAndroidSdk = false)
  public static class ShadowSimFullBackup {
    @Implementation
    protected static int backupToTar(String packageName, String domain, String linkDomain, String rootPath, String path, FullBackupDataOutput out) throws IOException {
      File file = new File(path);
      if (sink == null || !file.isFile()) return 0;
      Watchdog.hold();
      try {
        size += sink.take(file.toPath());
      } catch (NoSuchFileException e) {
        // deleted by the app since it was listed
      } finally {
        Watchdog.release();
      }
      return 0;
    }
  }
}
