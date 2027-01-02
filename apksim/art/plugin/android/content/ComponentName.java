package android.content;

import java.util.Objects;

public final class ComponentName implements Comparable<ComponentName> {
  private final String pkg, name;

  public ComponentName(String pkg, String name) {
    this.pkg = Objects.requireNonNull(pkg);
    this.name = Objects.requireNonNull(name);
  }
  public ComponentName(Context context, String name) { this(context.getPackageName(), name); }
  public String getPackageName() { return pkg; }
  public String getClassName() { return name; }
  public String getShortClassName() { return name.startsWith(pkg + ".") ? name.substring(pkg.length()) : name; }
  public String flattenToString() { return pkg + "/" + name; }
  public String flattenToShortString() { return pkg + "/" + getShortClassName(); }
  @Override public String toString() { return "ComponentInfo{" + flattenToString() + "}"; }
  @Override public boolean equals(Object o) { return o instanceof ComponentName n && pkg.equals(n.pkg) && name.equals(n.name); }
  @Override public int hashCode() { return pkg.hashCode() + name.hashCode(); }
  @Override public int compareTo(ComponentName o) { return pkg.equals(o.pkg) ? name.compareTo(o.name) : pkg.compareTo(o.pkg); }
}
