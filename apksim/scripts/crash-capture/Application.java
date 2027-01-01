package android.app;

// Only the package name is available to the recorder in this plain JVM.
public class Application {
  public String getPackageName() { return "synthetic"; }
  public android.content.pm.PackageManager getPackageManager() { return null; }
}
