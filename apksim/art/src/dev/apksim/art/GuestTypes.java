package dev.apksim.art;

import java.lang.annotation.Annotation;
import java.lang.reflect.*;
import java.util.*;

/**
 * Generic signatures (dalvik.annotation.Signature) as java.lang.reflect types. JSON and HTTP libraries compare
 * these with their own implementations, so equality, hash codes and text follow the platform's.
 */
final class GuestTypes {
  private static final Object[] NONE = {};
  private final Vm vm;

  GuestTypes(Vm vm) { this.vm = vm; }

  private static String text(Type t) { return t.getTypeName(); }

  private static final class Generic implements ParameterizedType {
    final Type raw, owner;
    final Type[] arguments;
    Generic(Type raw, Type owner, Type[] arguments) { this.raw = raw; this.owner = owner; this.arguments = arguments; }
    @Override public Type getRawType() { return raw; }
    @Override public Type getOwnerType() { return owner; }
    @Override public Type[] getActualTypeArguments() { return arguments.clone(); }
    @Override public boolean equals(Object o) {
      return o instanceof ParameterizedType p && raw.equals(p.getRawType()) && Objects.equals(owner, p.getOwnerType())
          && Arrays.equals(arguments, p.getActualTypeArguments());
    }
    @Override public int hashCode() { return Arrays.hashCode(arguments) ^ Objects.hashCode(owner) ^ raw.hashCode(); }
    @Override public String toString() {
      StringBuilder s = new StringBuilder();
      String name = text(raw);
      if (owner != null) {
        String outer = text(owner instanceof Generic g ? g.raw : owner);
        s.append(text(owner)).append('$').append(name.startsWith(outer + "$") ? name.substring(outer.length() + 1) : name);
      } else s.append(name);
      if (arguments.length == 0) return s.toString();
      StringJoiner list = new StringJoiner(", ", "<", ">");
      for (Type t : arguments) list.add(text(t));
      return s.append(list).toString();
    }
  }

  private record ArrayOf(Type element) implements GenericArrayType {
    @Override public Type getGenericComponentType() { return element; }
    @Override public boolean equals(Object o) { return o instanceof GenericArrayType a && element.equals(a.getGenericComponentType()); }
    @Override public int hashCode() { return element.hashCode(); }
    @Override public String toString() { return text(element) + "[]"; }
  }

  private static final class Wildcard implements WildcardType {
    final Type[] upper, lower;
    Wildcard(Type upper, Type lower) { this.upper = new Type[]{upper}; this.lower = lower == null ? new Type[0] : new Type[]{lower}; }
    @Override public Type[] getUpperBounds() { return upper.clone(); }
    @Override public Type[] getLowerBounds() { return lower.clone(); }
    @Override public boolean equals(Object o) {
      return o instanceof WildcardType w && Arrays.equals(upper, w.getUpperBounds()) && Arrays.equals(lower, w.getLowerBounds());
    }
    @Override public int hashCode() { return Arrays.hashCode(lower) ^ Arrays.hashCode(upper); }
    @Override public String toString() {
      if (lower.length > 0) return "? super " + text(lower[0]);
      return text(upper[0]).equals("java.lang.Object") ? "?" : "? extends " + text(upper[0]);
    }
  }

  /** The declaration is a class literal or a member, neither of which is a host GenericDeclaration (HostHooks). */
  static final class Variable implements TypeVariable<Class<?>> {
    final Object declaration;
    final String name;
    Type[] bounds;
    Variable(Object declaration, String name) { this.declaration = declaration; this.name = name; }
    @Override public Type[] getBounds() { return bounds.clone(); }
    @Override public Class<?> getGenericDeclaration() { throw new UnsupportedOperationException("host access to a guest declaration"); }
    @Override public String getName() { return name; }
    @Override public AnnotatedType[] getAnnotatedBounds() { throw new UnsupportedOperationException("annotated type bounds"); }
    @Override public <T extends Annotation> T getAnnotation(Class<T> type) { return null; }
    @Override public Annotation[] getAnnotations() { return new Annotation[0]; }
    @Override public Annotation[] getDeclaredAnnotations() { return new Annotation[0]; }
    @Override public boolean equals(Object o) { return o instanceof Variable v && name.equals(v.name) && same(declaration, v.declaration); }
    private static boolean same(Object a, Object b) {
      return a.equals(b) || a instanceof Vm.Obj x && b instanceof Vm.Obj y && x.data instanceof GuestMember m && y.data instanceof GuestMember n && m.same(n);
    }
    @Override public int hashCode() { return name.hashCode(); }
    @Override public String toString() { return name; }
  }

  /** The variables a declaration can name: a member's own, then its class's and those of the enclosing scopes. */
  private Variable variable(String owner, List<Variable> own, String name) {
    for (Variable v : own) if (v.name.equals(name)) return v;
    for (String type = owner; type != null; type = vm.reflection.enclosing(type))
      for (Object v : parameters(type)) if (((Variable) v).name.equals(name)) return (Variable) v;
    throw new Vm.Thrown(new TypeNotPresentException(name, null));
  }

  final class Parser {
    final String text, owner;
    final Object declaration;
    final List<Variable> own = new ArrayList<>();
    int at;
    Parser(String text, String owner, Object declaration) { this.text = text; this.owner = owner; this.declaration = declaration; }

    void variables() {
      if (text.charAt(at) != '<') return;
      int start = ++at;
      // Bounds may refer to later variables, so collect the names first.
      for (int depth = 0; depth > 0 || text.charAt(at) != '>';) {
        int colon = text.indexOf(':', at);
        own.add(new Variable(declaration, text.substring(at, colon)));
        at = colon;
        while (text.charAt(at) == ':') { at++; if (text.charAt(at) != ':') skip(); }
      }
      at = start;
      for (Variable v : own) {
        at = text.indexOf(':', at);
        List<Type> bounds = new ArrayList<>();
        while (text.charAt(at) == ':') { at++; if (text.charAt(at) != ':') bounds.add(read()); }
        v.bounds = bounds.isEmpty() ? new Type[]{object()} : bounds.toArray(Type[]::new);
      }
      at++;
    }

    private void skip() {
      while (text.charAt(at) == '[') at++;
      if (text.charAt(at) != 'L' && text.charAt(at) != 'T') { at++; return; }
      for (int depth = 0;; at++) {
        char c = text.charAt(at);
        if (c == '<') depth++;
        else if (c == '>') depth--;
        else if (c == ';' && depth == 0) { at++; return; }
      }
    }

    Type read() {
      char kind = text.charAt(at++);
      switch (kind) {
        case '[' -> {
          Type element = read();
          return element instanceof Vm.Type t ? literal("[" + t.descriptor()) : new ArrayOf(element);
        }
        case 'T' -> {
          int end = text.indexOf(';', at);
          String name = text.substring(at, end);
          at = end + 1;
          return variable(owner, own, name);
        }
        case '*' -> { return new Wildcard(object(), null); }
        case '+' -> { return new Wildcard(read(), null); }
        case '-' -> { return new Wildcard(object(), read()); }
        case 'L' -> { return type(); }
        default -> { return literal(String.valueOf(kind)); }
      }
    }

    private Type type() {
      StringBuilder name = new StringBuilder("L");
      Type outer = null;
      for (;;) {
        char c = text.charAt(at++);
        if (c == ';') return outer == null ? literal(name + ";") : outer instanceof Generic g && g.raw.equals(literal(name + ";")) ? g
            : new Generic(literal(name + ";"), outer, new Type[0]);
        if (c == '.') name.append('$');
        else if (c == '<') {
          List<Type> args = new ArrayList<>();
          while (text.charAt(at) != '>') args.add(read());
          at++;
          Type raw = literal(name + ";");
          String enclosing = vm.reflection.enclosing(((Vm.Type) raw).descriptor());
          outer = new Generic(raw, outer != null ? outer : enclosing == null ? null : literal(enclosing), args.toArray(Type[]::new));
        } else name.append(c);
      }
    }
  }

  private Type literal(String descriptor) { return (Type) vm.classObject(descriptor); }
  private Type object() { return literal("Ljava/lang/Object;"); }

  private static <T> T parsed(java.util.function.Supplier<T> read) {
    try { return read.get(); }
    catch (IndexOutOfBoundsException e) { throw new Vm.Thrown(new GenericSignatureFormatError()); }
  }

  /** A JDK class's generic type, with class literals of this VM in place of host classes. */
  private Type adopt(Type host, List<Variable> own) {
    if (host instanceof Class<?> c) return literal(c.descriptorString());
    if (host instanceof ParameterizedType p)
      return new Generic(adopt(p.getRawType(), own), p.getOwnerType() == null ? null : adopt(p.getOwnerType(), own),
          Arrays.stream(p.getActualTypeArguments()).map(t -> adopt(t, own)).toArray(Type[]::new));
    if (host instanceof GenericArrayType a) return new ArrayOf(adopt(a.getGenericComponentType(), own));
    if (host instanceof WildcardType w)
      return new Wildcard(adopt(w.getUpperBounds()[0], own), w.getLowerBounds().length == 0 ? null : adopt(w.getLowerBounds()[0], own));
    TypeVariable<?> v = (TypeVariable<?>) host;
    for (Variable known : own) if (known.name.equals(v.getName())) return known;
    if (v.getGenericDeclaration() instanceof Class<?> c)
      for (Object known : parameters(c.descriptorString())) if (((Variable) known).name.equals(v.getName())) return (Variable) known;
    return object();
  }

  private List<Variable> adopt(Object declaration, TypeVariable<?>[] variables) {
    List<Variable> own = new ArrayList<>();
    for (TypeVariable<?> v : variables) own.add(new Variable(declaration, v.getName()));
    for (int i = 0; i < variables.length; i++)
      own.get(i).bounds = Arrays.stream(variables[i].getBounds()).map(b -> adopt(b, own)).toArray(Type[]::new);
    return own;
  }

  private Class<?> host(String type) { return HostApi.boot(type) && vm.declaringDex(type) == null ? HostApi.type(type) : null; }

  private final Map<String, Object[]> variables = new java.util.concurrent.ConcurrentHashMap<>();

  Object[] parameters(String type) {
    Object[] known = variables.get(type);
    if (known == null) {
      Class<?> host = host(type);
      String signature = vm.reflection.signature(type);
      if (host != null) known = adopt(vm.classObject(type), host.getTypeParameters()).toArray();
      else if (signature == null || !signature.startsWith("<")) known = NONE;
      else {
        Parser p = new Parser(signature, vm.reflection.enclosing(type), vm.classObject(type));
        parsed(() -> { p.variables(); return null; });
        known = p.own.toArray();
      }
      variables.put(type, known);
    }
    return known.clone();
  }

  Object superclass(String type) {
    if (type.length() == 1 || (vm.reflection.modifiers(type) & 0x200) != 0) return null;
    String signature = vm.reflection.signature(type);
    if (signature != null) {
      Parser p = new Parser(signature, type, vm.classObject(type));
      return parsed(() -> { p.variables(); return p.read(); });
    }
    Class<?> host = host(type);
    if (host != null && !host.isArray()) return host.getGenericSuperclass() == null ? null : adopt(host.getGenericSuperclass(), List.of());
    String parent = vm.superType(type);
    return parent == null ? null : vm.classObject(parent);
  }

  Object[] interfaces(String type) {
    String signature = vm.reflection.signature(type);
    if (signature != null) {
      Parser p = new Parser(signature, type, vm.classObject(type));
      return parsed(() -> {
        p.variables();
        p.read();
        List<Type> found = new ArrayList<>();
        while (p.at < p.text.length()) found.add(p.read());
        return found.toArray();
      });
    }
    Class<?> host = host(type);
    if (host != null && !host.isArray()) return Arrays.stream(host.getGenericInterfaces()).map(t -> (Object) adopt(t, List.of())).toArray();
    if (type.startsWith("[")) return Arrays.stream(Core.interfaces(type)).map(vm::classObject).toArray();
    return Arrays.stream(vm.interfacesOf(type)).map(vm::classObject).toArray();
  }

  /** A method's or constructor's type variables, parameters, return type and exceptions. */
  record Member(Object[] variables, Object[] params, Object ret, Object[] exceptions) {}

  Member member(GuestMember m, Object declaration) {
    String signature = vm.reflection.memberSignature(m);
    Object[] plain = Arrays.stream(m.params()).map(vm::classObject).toArray();
    Object[] thrown = exceptions(m.owner(), m.name(), m.descriptorText());
    if (signature != null) {
      Parser p = new Parser(signature, m.owner(), declaration);
      return parsed(() -> {
        p.variables();
        p.at++; // (
        List<Object> params = new ArrayList<>();
        while (p.text.charAt(p.at) != ')') params.add(p.read());
        p.at++;
        Object ret = p.read();
        List<Object> exceptions = new ArrayList<>();
        while (p.at < p.text.length() && p.text.charAt(p.at) == '^') { p.at++; exceptions.add(p.read()); }
        return new Member(p.own.toArray(), params.toArray(), ret, exceptions.isEmpty() ? thrown : exceptions.toArray());
      });
    }
    Executable host = m.library();
    if (host != null) {
      List<Variable> own = adopt(declaration, host.getTypeParameters());
      return new Member(own.toArray(), Arrays.stream(host.getGenericParameterTypes()).map(t -> (Object) adopt(t, own)).toArray(),
          host instanceof Method method ? adopt(method.getGenericReturnType(), own) : null, thrown);
    }
    return new Member(NONE, plain, vm.classObject(m.returnType()), thrown);
  }

  Object field(GuestMember m) {
    String signature = vm.reflection.memberSignature(m);
    if (signature != null) return parsed(() -> new Parser(signature, m.owner(), null).read());
    return vm.classObject(m.returnType());
  }

  Object[] exceptions(String owner, String name, String descriptor) {
    if (vm.declaringDex(owner) != null) return vm.reflection.exceptions(owner, name, descriptor);
    Class<?> host = host(owner);
    if (host != null) for (Method m : host.getMethods())
      if (m.getName().equals(name) && java.lang.invoke.MethodType.methodType(m.getReturnType(), m.getParameterTypes()).descriptorString().equals(descriptor))
        return Arrays.stream(m.getExceptionTypes()).map(c -> vm.classObject(c.descriptorString())).toArray();
    return NONE;
  }
}
