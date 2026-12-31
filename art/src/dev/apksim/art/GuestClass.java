package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import dev.apksim.art.Vm.Type;
import java.lang.reflect.Array;
import java.util.*;

/** java.lang.Class and java.lang.reflect.Array over DEX descriptors. Members and annotations are in GuestReflection. */
final class GuestClass {
  private static final String CLASS = "Ljava/lang/Class;";

  private static Object forName(Vm vm, Object name, boolean initialize) {
    String text = (String) Objects.requireNonNull(name);
    if (text.contains("/")) throw new Vm.Thrown(new ClassNotFoundException(text));
    return vm.findClass(text, initialize);
  }

  static Object forLoader(Vm vm, Object name, boolean initialize, Obj loader) {
    String text = (String) Objects.requireNonNull(name);
    if (text.contains("/")) throw new Vm.Thrown(new ClassNotFoundException(text));
    if (text.startsWith("[")) {
      int rank = text.lastIndexOf('[') + 1;
      if (text.startsWith("L", rank) && text.endsWith(";")) {
        Type element = (Type) forLoader(vm, text.substring(rank + 1, text.length() - 1), false, loader);
        return vm.classObject("[".repeat(rank) + element.descriptor());
      }
      return vm.findClass(text, false);
    }
    Type found = (Type) vm.call(loader, "loadClass", "(Ljava/lang/String;)Ljava/lang/Class;", text);
    if (initialize) {
      DexClass def = vm.definition(found.descriptor());
      if (def != null) def.initialize();
    }
    return found;
  }

  static Core.Op op(String name, String key) {
    switch (key) {
      case "forName(Ljava/lang/String;)Ljava/lang/Class;": return (vm, self, a) -> forName(vm, a[0], true);
      case "forName(Ljava/lang/String;ZLjava/lang/ClassLoader;)Ljava/lang/Class;":
        return (vm, self, a) -> {
          // A loader of the app's own may define what its parents do not have.
          if (a[2] instanceof Obj loader && loader != vm.loaders.app() && loader != vm.loaders.boot())
            return forLoader(vm, a[0], (int) a[1] != 0, loader);
          return forName(vm, a[0], (int) a[1] != 0);
        };
    }
    return (vm, self, a) -> method(vm, (Type) self, key, a);
  }

  private static Object[] typed(Vm vm, Object[] items, String type) {
    Object[] array = items.getClass() == Object[].class ? items : Arrays.copyOf(items, items.length, Object[].class);
    vm.registerArray(array, type);
    return array;
  }

  private static Object host(Vm vm, Object type) {
    Object top = type;
    for (Object at = type; at != null; at = vm.call(at, "getDeclaringClass", "()Ljava/lang/Class;")) top = at;
    return top;
  }

  private static Object method(Vm vm, Type t, String key, Object[] args) throws Throwable {
    String d = t.descriptor();
    switch (key) {
      case "getName()Ljava/lang/String;": return d.length() == 1 ? t.getTypeName() : vm.binaryName(d);
      case "newInstance()Ljava/lang/Object;":
        if (!HostApi.boot(d) || HostApi.redirected(HostApi.type(d))) {
          if (!d.startsWith("L") || (int) vm.call(t, "isInterface", "()Z") != 0) throw new InstantiationException(t.toString());
          try { vm.call(t, "getDeclaredConstructor", "([Ljava/lang/Class;)Ljava/lang/reflect/Constructor;", (Object) new Object[0]); }
          catch (Vm.Thrown none) { throw new InstantiationException(vm.binaryName(d) + " has no zero argument constructor"); }
        }
        return vm.construct(d);
      case "isAssignableFrom(Ljava/lang/Class;)Z": return vm.assignable(((Type) Objects.requireNonNull(args[0])).descriptor(), d) ? 1 : 0;
      case "isPrimitive()Z": return d.length() == 1 ? 1 : 0;
      case "getComponentType()Ljava/lang/Class;": case "componentType()Ljava/lang/Class;":
        return d.startsWith("[") ? vm.classObject(d.substring(1)) : null;
      case "arrayType()Ljava/lang/Class;": return vm.classObject("[" + d);
      case "descriptorString()Ljava/lang/String;": return GuestDex.original(d);
      case "isInstance(Ljava/lang/Object;)Z": return vm.isInstance(args[0], d) ? 1 : 0;
      case "isEnum()Z": return "Ljava/lang/Enum;".equals(vm.superType(d)) ? 1 : 0;
      case "getRecordComponents()[Ljava/lang/reflect/RecordComponent;":
        if ("Ljava/lang/Record;".equals(vm.superType(d))) throw new UnsupportedOperationException("Ljava/lang/Class;." + key + " of a record");
        return null;
      case "isRecord()Z": return "Ljava/lang/Record;".equals(vm.superType(d)) || "Lcom/android/tools/r8/RecordTag;".equals(vm.superType(d)) ? 1 : 0;
      case "isHidden()Z": case "isSealed()Z": return 0;
      case "getSuperclass()Ljava/lang/Class;":
        if (d.length() == 1 || (vm.reflection.modifiers(d) & 0x200) != 0) return null;
        String parent = vm.superType(d);
        return parent == null ? null : vm.classObject(parent);
      case "getEnumConstants()[Ljava/lang/Object;":
        return "Ljava/lang/Enum;".equals(vm.superType(d)) ? vm.callStatic(d, "values", "()[" + d) : null;
      case "isArray()Z": return d.startsWith("[") ? 1 : 0;
      case "desiredAssertionStatus()Z": return 0;
      case "getGenericSuperclass()Ljava/lang/reflect/Type;": return vm.generics.superclass(d);
      case "getGenericInterfaces()[Ljava/lang/reflect/Type;": return typed(vm, vm.generics.interfaces(d), "[Ljava/lang/reflect/Type;");
      case "getTypeParameters()[Ljava/lang/reflect/TypeVariable;":
        return typed(vm, vm.generics.parameters(d), "[Ljava/lang/reflect/TypeVariable;");
      // The parts of a nest are the classes around and inside one, which DEX files record too.
      case "getNestHost()Ljava/lang/Class;": return host(vm, t);
      case "isNestmateOf(Ljava/lang/Class;)Z": return host(vm, t) == host(vm, args[0]) ? 1 : 0;
      case "getNestMembers()[Ljava/lang/Class;":
        List<Object> nest = new ArrayList<>(List.of(host(vm, t)));
        for (int i = 0; i < nest.size(); i++) Collections.addAll(nest, (Object[]) vm.call(nest.get(i), "getDeclaredClasses", "()[Ljava/lang/Class;"));
        return typed(vm, nest.toArray(), "[Ljava/lang/Class;");
      case "getPermittedSubclasses()[Ljava/lang/Class;": return null; // D8 does not keep them
      case "getClasses()[Ljava/lang/Class;":
        List<Object> open = new ArrayList<>();
        for (Object c = t; c != null; c = vm.call(c, "getSuperclass", "()Ljava/lang/Class;"))
          for (Object inner : (Object[]) vm.call(c, "getDeclaredClasses", "()[Ljava/lang/Class;"))
            if (((int) vm.call(inner, "getModifiers", "()I") & 1) != 0) open.add(inner);
        return typed(vm, open.toArray(), "[Ljava/lang/Class;");
      case "getProtectionDomain()Ljava/security/ProtectionDomain;": return null; // Android always answers null.
      case "getSigners()[Ljava/lang/Object;": return null;
      case "getResourceAsStream(Ljava/lang/String;)Ljava/io/InputStream;": case "getResource(Ljava/lang/String;)Ljava/net/URL;":
        String path = (String) Objects.requireNonNull(args[0]);
        String binary = vm.binaryName(d);
        path = path.startsWith("/") ? path.substring(1)
            : binary.contains(".") ? binary.substring(0, binary.lastIndexOf('.') + 1).replace('.', '/') + path : path;
        return vm.call(vm.loaders.defining(d), key.substring(0, key.indexOf('(')), key.substring(key.indexOf('(')), path);
      default: return vm.reflection.classMethod(t, key, args);
    }
  }

  private static Object nested(Vm vm, String type, int[] dims, int index) {
    Object result = Interpreter.newArray(vm, type, dims[index]);
    if (++index < dims.length) {
      Object[] a = (Object[]) result;
      for (int i = 0; i < a.length; i++) a[i] = nested(vm, type.substring(1), dims, index);
    }
    return result;
  }

  static Core.Op array(String name, String key) {
    if (name.equals("newInstance")) return (vm, self, a) -> {
      int[] dims = a[1] instanceof int[] many ? many : new int[]{(int) a[1]};
      String component = ((Type) Objects.requireNonNull(a[0], "componentType == null")).descriptor();
      if (dims.length == 0 || dims.length > 255 || component.equals("V")) throw new IllegalArgumentException();
      for (int dim : dims) if (dim < 0) throw new NegativeArraySizeException(String.valueOf(dim));
      return nested(vm, "[".repeat(dims.length) + component, dims, 0);
    };
    String type = key.substring(key.indexOf(')') + 1);
    if (name.equals("getLength")) return (vm, self, a) -> Array.getLength(check(a[0]));
    if (name.equals("get")) return (vm, self, a) -> {
      Object array = check(a[0]);
      return array instanceof Object[] own ? Interpreter.arrayGet(own, (int) a[1]) : Interpreter.boxed(Array.get(array, (int) a[1]));
    };
    if (name.equals("set")) return (vm, self, a) -> {
      Object array = check(a[0]);
      if (array instanceof Object[]) {
        try { Interpreter.arrayPut(vm, array, (int) a[1], a[2]); }
        catch (ArrayStoreException e) { throw new IllegalArgumentException("array element type mismatch"); }
      } else Array.set(array, (int) a[1], Interpreter.identity(a[2]));
      return null;
    };
    if (name.startsWith("get")) return (vm, self, a) -> {
      Object value = Array.get(check(a[0]), (int) a[1]);
      return GuestMember.unpack(vm, value, type);
    };
    if (name.startsWith("set")) return (vm, self, a) -> {
      String from = key.substring(key.indexOf(";I") + 2, key.indexOf(')'));
      Array.set(check(a[0]), (int) a[1], Core.host(a[2], from));
      return null;
    };
    return null;
  }

  private static Object check(Object array) {
    if (!Objects.requireNonNull(array, "Array has a null reference").getClass().isArray()) throw new IllegalArgumentException("Argument is not an array");
    return array;
  }

  private GuestClass() {}
}
