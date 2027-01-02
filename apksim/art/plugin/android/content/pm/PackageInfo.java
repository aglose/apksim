package android.content.pm;

public class PackageInfo {
  public String packageName, versionName;
  public ApplicationInfo applicationInfo;
  public int versionCode, versionCodeMajor;
  public ServiceInfo[] services;
  public Signature[] signatures;

  public long getLongVersionCode() { return (long) versionCodeMajor << 32 | Integer.toUnsignedLong(versionCode); }
  public void setLongVersionCode(long version) {
    versionCode = (int) version;
    versionCodeMajor = (int) (version >>> 32);
  }
}
