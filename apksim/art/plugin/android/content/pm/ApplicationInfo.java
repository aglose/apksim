package android.content.pm;

public class ApplicationInfo {
  public static final int FLAG_SYSTEM = 1;
  public static final int FLAG_INSTALLED = 1 << 23;
  public String packageName, name, processName, sourceDir, publicSourceDir;
  public int uid, targetSdkVersion, flags;
  public boolean enabled = true;
}
