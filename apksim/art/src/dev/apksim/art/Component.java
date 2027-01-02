package dev.apksim.art;

import dev.apksim.art.Vm.Obj;

/** android.content.ComponentName. */
record Component(String pkg, String name) implements Vm.Data {
  static final String TYPE = Intents.COMPONENT;
  private static final String S = "Ljava/lang/String;";

  static Obj peer(Component component) {
    if (component == null) return null;
    Obj obj = new Obj(TYPE);
    obj.data = component;
    return obj;
  }

  static Component of(Object peer) { return Vm.ref(peer) instanceof Obj o ? (Component) o.data : null; }

  /** From a context or package name and a class or class name, as the constructors take them. */
  static Component of(Vm vm, Object owner, Object target) {
    if (Vm.ref(owner) == null) throw new Vm.Thrown(new NullPointerException("package name is null"));
    if (Vm.ref(target) == null) throw new Vm.Thrown(new NullPointerException("class name is null"));
    String pkg = owner instanceof String s ? s : (String) vm.call(owner, "getPackageName", "()" + S);
    return new Component(pkg, target instanceof String s ? s : (String) vm.call(target, "getName", "()" + S));
  }

  static Component parse(String text) {
    int slash = text.indexOf('/');
    if (slash < 0 || slash + 1 >= text.length()) return null;
    String pkg = text.substring(0, slash), name = text.substring(slash + 1);
    return new Component(pkg, name.startsWith(".") ? pkg + name : name);
  }

  String shortName() { return name.startsWith(pkg + ".") ? name.substring(pkg.length()) : name; }
  String shortString() { return pkg + "/" + shortName(); }

  @Override public String toString() { return "ComponentInfo{" + pkg + "/" + name + "}"; }

  static Object call(Vm vm, String owner, String method, Obj self, Object[] a) {
    if (self == null) {
      return switch (method) {
        case "unflattenFromString(" + S + ")" + TYPE -> peer(parse((String) a[0]));
        case "createRelative(" + S + S + ")" + TYPE, "createRelative(Landroid/content/Context;" + S + ")" + TYPE -> {
          String name = (String) a[1];
          Component made = of(vm, a[0], name);
          yield peer(name.startsWith(".") ? new Component(made.pkg, made.pkg + name) : made);
        }
        default -> Platform.MISSING;
      };
    }
    if (method.startsWith("<init>(") && a.length == 2) {
      self.data = of(vm, a[0], a[1]);
      return null;
    }
    if (!(self.data instanceof Component c)) return Platform.MISSING;
    return switch (method) {
      case "getPackageName()" + S -> c.pkg;
      case "getClassName()" + S -> c.name;
      case "getShortClassName()" + S -> c.shortName();
      case "flattenToString()" + S -> c.pkg + "/" + c.name;
      case "flattenToShortString()" + S, "toShortString()" + S -> c.shortString();
      case "toString()" + S -> c.toString();
      case "equals(Ljava/lang/Object;)Z" -> a[0] instanceof Obj o && c.equals(o.data) ? 1 : 0;
      case "hashCode()I" -> c.hashCode();
      case "compareTo(" + TYPE + ")I", "compareTo(Ljava/lang/Object;)I" -> {
        Component other = of(a[0]);
        int by = c.pkg.compareTo(other.pkg);
        yield by != 0 ? by : c.name.compareTo(other.name);
      }
      case "clone()" + TYPE, "clone()Ljava/lang/Object;" -> peer(c);
      case "describeContents()I" -> 0;
      default -> Platform.MISSING;
    };
  }
}
