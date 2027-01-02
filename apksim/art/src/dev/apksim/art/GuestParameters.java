package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import dev.apksim.art.Vm.Type;
import java.lang.reflect.Modifier;
import java.util.List;

/** java.lang.reflect.Parameter of an app's method, and the ...ByType questions about annotations that may repeat. */
final class GuestParameters {
  private static final String PARAMETER = "Ljava/lang/reflect/Parameter;", ANNOTATION = "Ljava/lang/annotation/Annotation;";
  private static final String ONE = "(Ljava/lang/Class;)" + ANNOTATION, REPEATABLE = "Ljava/lang/annotation/Repeatable;";

  /** The annotations of one type on a class or member, also those that the compiler put in their container. */
  static Object byType(Vm vm, Object element, Object wanted, boolean inherited) {
    if (wanted == null) throw new Vm.Thrown(new NullPointerException("annotationClass"));
    Type type = (Type) wanted;
    Object single = vm.call(element, "getDeclaredAnnotation", ONE, type);
    if (single != null) return array(vm, type, single);
    Object repeatable = vm.call(type, "getDeclaredAnnotation", ONE, vm.classObject(REPEATABLE));
    if (repeatable != null) {
      Object container = vm.call(element, "getDeclaredAnnotation", ONE, vm.call(repeatable, "value", "()Ljava/lang/Class;"));
      if (container != null) return vm.call(container, "value", "()[" + type.descriptor());
    }
    if (inherited && element instanceof Type c
        && (int) vm.call(type, "isAnnotationPresent", "(Ljava/lang/Class;)Z", vm.classObject("Ljava/lang/annotation/Inherited;")) != 0) {
      Object parent = vm.call(c, "getSuperclass", "()Ljava/lang/Class;");
      if (parent != null) return byType(vm, parent, wanted, true);
    }
    return array(vm, type);
  }

  private static Object array(Vm vm, Type type, Object... items) {
    Object out = Interpreter.newArray(vm, "[" + type.descriptor(), items.length);
    for (int i = 0; i < items.length; i++) Interpreter.arrayPut(vm, out, i, items[i]);
    return out;
  }

  /** What the compiler recorded about a parameter with -parameters: null without it. */
  record Named(String name, int flags) {}

  private record Parameter(GuestMember member, Object executable, int index, String type, Named named) implements Dynamic.Target {
    @Override public boolean matches(String key) { return !key.startsWith("getClass(") && !Monitors.handles(key); }
    private String name() { return named == null || named.name == null ? "arg" + index : named.name; }
    private int flags() { return named == null ? 0 : named.flags; }
    private boolean variable(Vm vm) { return (int) vm.call(executable, "isVarArgs", "()Z") != 0 && index == member.params().length - 1; }
    private Object[] annotations(Vm vm) { return (Object[]) ((Object[]) vm.reflection.parameterAnnotations(member))[index]; }

    @Override public Object call(Vm vm, String key, Object[] w) {
      switch (key) {
        case "getName()Ljava/lang/String;": return name();
        case "isNamePresent()Z": return named != null && named.name != null ? 1 : 0;
        case "getModifiers()I": return flags();
        case "isImplicit()Z": return (flags() & 0x8000) != 0 ? 1 : 0;
        case "isSynthetic()Z": return (flags() & 0x1000) != 0 ? 1 : 0;
        case "isVarArgs()Z": return variable(vm) ? 1 : 0;
        case "getType()Ljava/lang/Class;": return vm.classObject(type);
        case "getParameterizedType()Ljava/lang/reflect/Type;":
          Object[] all = (Object[]) vm.call(executable, "getGenericParameterTypes", "()[Ljava/lang/reflect/Type;");
          return all.length == member.params().length ? all[index] : vm.classObject(type); // a signature leaves out what the compiler added
        case "getDeclaringExecutable()Ljava/lang/reflect/Executable;": return executable;
        case "getAnnotations()[" + ANNOTATION: case "getDeclaredAnnotations()[" + ANNOTATION: return annotations(vm);
        case "getAnnotation" + ONE: case "getDeclaredAnnotation" + ONE: case "isAnnotationPresent(Ljava/lang/Class;)Z":
          Object found = null;
          for (Object a : annotations(vm)) if (vm.isInstance(a, ((Type) Vm.ref(w[1])).descriptor())) found = a;
          return key.startsWith("is") ? found == null ? 0 : 1 : found;
        case "getAnnotationsByType(Ljava/lang/Class;)[" + ANNOTATION: case "getDeclaredAnnotationsByType(Ljava/lang/Class;)[" + ANNOTATION:
          return byType(vm, w[0], Vm.ref(w[1]), false);
        case "hashCode()I": return executable.hashCode() ^ index;
        case "equals(Ljava/lang/Object;)Z":
          return Vm.ref(w[1]) instanceof Obj o && o.data instanceof Parameter p && p.index == index && (int) vm.call(executable, "equals", "(Ljava/lang/Object;)Z", p.executable) != 0 ? 1 : 0;
        case "toString()Ljava/lang/String;":
          String text = ((java.lang.reflect.Type) vm.classObject(type)).getTypeName(), flags = Modifier.toString(flags());
          return (flags.isEmpty() ? "" : flags + " ") + (variable(vm) ? text.substring(0, text.length() - 2) + "..." : text) + " " + name();
        default: throw new UnsupportedOperationException(PARAMETER + "." + key);
      }
    }
  }

  static Object of(Vm vm, GuestMember member, Object executable) {
    String[] params = member.params();
    List<Named> named = vm.reflection.parameterNames(member);
    Object[] out = new Object[params.length];
    for (int i = 0; i < out.length; i++) {
      Obj p = new Obj(PARAMETER);
      p.data = new Parameter(member, executable, i, params[i], named.size() == out.length ? named.get(i) : null);
      out[i] = p;
    }
    vm.registerArray(out, "[" + PARAMETER);
    return out;
  }

  private GuestParameters() {}
}
