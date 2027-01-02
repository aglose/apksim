package android.content;

import android.content.pm.ApplicationInfo;
import android.content.pm.PackageManager;
import java.util.concurrent.Executor;

public class ContextWrapper extends Context {
  private Context base;
  public ContextWrapper(Context base) { this.base = base; }
  protected void attachBaseContext(Context context) {
    if (base != null) throw new IllegalStateException("already attached");
    base = context;
  }
  public Context getBaseContext() { return base; }
  @Override public Context getApplicationContext() { return base.getApplicationContext(); }
  @Override public ClassLoader getClassLoader() { return base.getClassLoader(); }
  @Override public ApplicationInfo getApplicationInfo() { return base.getApplicationInfo(); }
  @Override public String getPackageName() { return base.getPackageName(); }
  @Override public PackageManager getPackageManager() { return base.getPackageManager(); }
  @Override public boolean bindService(Intent i, int flags, Executor e, ServiceConnection c) { return base.bindService(i, flags, e, c); }
  @Override public void unbindService(ServiceConnection c) { base.unbindService(c); }
  @Override public void sendBroadcast(Intent i) { base.sendBroadcast(i); }
}
