package android.content.pm;

public class ServiceInfo {
  public String name, packageName, permission, processName;
  public int flags;
  public ApplicationInfo applicationInfo;
  public boolean enabled = true, exported;
}
