package android.content.pm;

import android.content.ComponentName;
import android.content.Intent;
import java.util.List;

public abstract class PackageManager {
  public static final int GET_SERVICES = 4;
  public static class NameNotFoundException extends Exception {
    public NameNotFoundException() {}
    public NameNotFoundException(String name) { super(name); }
  }

  public abstract PackageInfo getPackageArchiveInfo(String path, int flags);
  public abstract PackageInfo getPackageInfo(String pkg, int flags) throws NameNotFoundException;
  public ApplicationInfo getApplicationInfo(String pkg, int flags) throws NameNotFoundException {
    return getPackageInfo(pkg, flags).applicationInfo;
  }
  public abstract ServiceInfo getServiceInfo(ComponentName component, int flags) throws NameNotFoundException;
  public abstract List<ResolveInfo> queryIntentServices(Intent intent, int flags);
  public ResolveInfo resolveService(Intent intent, int flags) {
    var services = queryIntentServices(intent, flags);
    return services.isEmpty() ? null : services.get(0);
  }
}
