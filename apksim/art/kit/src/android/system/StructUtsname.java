package android.system;

/** The system's names. */
public final class StructUtsname {
  public final String sysname, nodename, release, version, machine;

  public StructUtsname(String sysname, String nodename, String release, String version, String machine) {
    this.sysname = sysname;
    this.nodename = nodename;
    this.release = release;
    this.version = version;
    this.machine = machine;
  }

  @Override public String toString() {
    return "StructUtsname[machine=" + machine + ",nodename=" + nodename + ",release=" + release + ",sysname=" + sysname + ",version=" + version + "]";
  }
}
