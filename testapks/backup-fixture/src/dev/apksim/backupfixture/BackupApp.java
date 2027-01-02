package dev.apksim.backupfixture;

import android.app.Application;

public final class BackupApp extends Application {
  /** Whether onCreate has begun: a restore's agent runs before it. */
  static volatile boolean started;

  @Override
  public void onCreate() {
    started = true;
    super.onCreate();
  }
}
