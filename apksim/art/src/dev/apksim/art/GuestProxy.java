package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import dev.apksim.art.Vm.Type;
import java.util.*;

/** java.lang.reflect.Proxy. The class is only a name with interfaces; every call goes to the app's handler. */
final class GuestProxy implements Dynamic.Target {
  private static final String HANDLER = "Ljava/lang/reflect/InvocationHandler;", METHOD = "Ljava/lang/reflect/Method;";
  private final Object handler;
  private final String[] interfaces;

  private GuestProxy(Object handler, String[] interfaces) { this.handler = handler; this.interfaces = interfaces; }

  static Core.Op op(String key) {
    return switch (key) {
      case "newProxyInstance(Ljava/lang/ClassLoader;[Ljava/lang/Class;" + HANDLER + ")Ljava/lang/Object;" -> (vm, self, a) -> {
        Object handler = Objects.requireNonNull(a[2]);
        String type = type(vm, (Object[]) Objects.requireNonNull(a[1]));
        Obj proxy = vm.valueObject(type);
        proxy.data = new GuestProxy(handler, vm.proxies.get(type));
        return proxy;
      };
      case "getProxyClass(Ljava/lang/ClassLoader;[Ljava/lang/Class;)Ljava/lang/Class;" -> (vm, self, a) -> vm.classObject(type(vm, (Object[]) a[1]));
      case "isProxyClass(Ljava/lang/Class;)Z" -> (vm, self, a) -> vm.proxies.containsKey(((Type) Objects.requireNonNull(a[0])).descriptor()) ? 1 : 0;
      case "getInvocationHandler(Ljava/lang/Object;)" + HANDLER -> (vm, self, a) -> {
        if (a[0] instanceof Obj o && o.data instanceof GuestProxy p) return p.handler;
        throw new IllegalArgumentException("not a proxy instance");
      };
      default -> null;
    };
  }

  private static String type(Vm vm, Object[] types) {
    String[] names = Arrays.stream(types).map(t -> ((Type) Objects.requireNonNull(t)).descriptor()).toArray(String[]::new);
    for (String name : names)
      if ((vm.reflection.modifiers(name) & 0x200) == 0) throw new IllegalArgumentException(vm.binaryName(name) + " is not an interface");
    if (new HashSet<>(List.of(names)).size() != names.length) throw new IllegalArgumentException("repeated interface");
    synchronized (vm.proxies) {
      for (var known : vm.proxies.entrySet()) if (Arrays.equals(known.getValue(), names)) return known.getKey();
      String type = "L$Proxy" + vm.proxies.size() + ";";
      vm.proxies.put(type, names);
      return type;
    }
  }

  public boolean matches(String key) { return !key.startsWith("getClass()") && !Monitors.handles(key); }

  public Object call(Vm vm, String key, Object[] words) {
    int open = key.indexOf('(');
    String name = key.substring(0, open);
    Obj method = null;
    boolean object = key.equals("equals(Ljava/lang/Object;)Z") || key.equals("hashCode()I") || key.equals("toString()Ljava/lang/String;");
    if (object) method = GuestMember.find(vm, "Ljava/lang/Object;", key);
    for (int i = 0; method == null && i < interfaces.length; i++) method = GuestMember.find(vm, interfaces[i], key);
    if (method == null) throw new UnsupportedOperationException("proxy method " + key);
    GuestMember member = (GuestMember) method.data;
    String[] params = member.params();
    Object[] args = params.length == 0 ? null : new Object[params.length];
    int slot = 1;
    for (int i = 0; i < params.length; i++) {
      args[i] = GuestMember.box(words[slot], params[i]);
      if (args[i] instanceof Obj o) args[i] = Bridge.value(o);
      slot += Vm.wide(params[i]) ? 2 : 1;
    }
    Object result;
    try {
      result = vm.call(handler, "invoke", "(Ljava/lang/Object;" + METHOD + "[Ljava/lang/Object;)Ljava/lang/Object;", words[0], method, args);
    } catch (Vm.Thrown t) {
      if (vm.isInstance(t.value, "Ljava/lang/RuntimeException;") || vm.isInstance(t.value, "Ljava/lang/Error;")) throw t;
      for (Object declared : vm.generics.exceptions(member.owner(), name, key.substring(open)))
        if (vm.isInstance(t.value, ((Type) declared).descriptor())) throw t;
      throw new Vm.Thrown(new java.lang.reflect.UndeclaredThrowableException(vm.bridge.thrown(t)));
    }
    String ret = key.substring(key.indexOf(')') + 1);
    if (ret.equals("V")) return null;
    if (Vm.ref(result) == null && !Vm.reference(ret)) throw new Vm.Thrown(new NullPointerException("proxy result for " + key));
    if (Vm.reference(ret) && Vm.ref(result) != null && !vm.isInstance(result, ret)) throw new Vm.Thrown(new ClassCastException(ret));
    return GuestMember.unpack(vm, Vm.ref(result), ret);
  }
}
