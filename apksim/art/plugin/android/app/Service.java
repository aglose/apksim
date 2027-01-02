package android.app;

import android.content.Context;
import android.content.ContextWrapper;
import android.content.Intent;
import android.os.IBinder;

public abstract class Service extends ContextWrapper {
  private Application application;
  protected String serviceName;
  public Service() { super(null); }
  public final void attach(Context base, ActivityThread thread, String name, IBinder token, Application app, Object manager) {
    attachBaseContext(base);
    application = app;
    serviceName = name;
  }
  public final Application getApplication() { return application; }
  public void onCreate() {}
  public abstract IBinder onBind(Intent intent);
  public void onDestroy() {}
}
