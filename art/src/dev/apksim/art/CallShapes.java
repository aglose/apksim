package dev.apksim.art;

import java.io.IOException;
import java.io.InputStream;
import java.io.UncheckedIOException;
import java.lang.invoke.MethodHandles;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.Set;

/**
 * JVM classes for calls between compiled methods. A call shape is the erased descriptor, each word being int, long or
 * Object. For each there is an abstract class with a typed call method, and an adapter that packs the arguments into
 * register arrays for a target that is not compiled. They depend on no guest class, so all VMs in a process share them.
 *
 * <p>The build writes those that apps share (shapes.txt) into art.jar, and so into the class archive: a launch of a large Compose app
 * needs 280, and defining their classes took a tenth of its time.
 */
final class CallShapes {
  static final String PACKAGE = "dev/apksim/art/", CODE = PACKAGE + "CallCode", TARGET = PACKAGE + "CallTarget",
      VM = PACKAGE + "Vm", REFS = "[Ljava/lang/Object;", OBJECT = "Ljava/lang/Object;";
  private static final MethodHandles.Lookup LOOKUP = MethodHandles.lookup();

  /** One shape. Words beyond what a JVM call can pass have none, and such methods stay interpreted. */
  record Shape(String kinds, char returns, String internal, String descriptor, Class<?> adapter) {}
  private static final Map<String, Shape> SHAPES = new HashMap<>();
  /** The shapes whose classes come with the engine. A jar put together without the build's step has the list alone. */
  private static final Set<String> SHIPPED = Set.copyOf(listed());

  private static List<String> listed() {
    try (InputStream in = CallShapes.class.getResourceAsStream("shapes.txt")) {
      return in == null ? List.of() : new String(in.readAllBytes(), StandardCharsets.US_ASCII).lines().toList();
    } catch (IOException e) { throw new UncheckedIOException(e); }
  }

  /** Run by the build: writes the listed shapes' classes below a folder. */
  public static void main(String[] args) throws IOException {
    for (String id : listed()) {
      Made f = files(id.substring(0, id.length() - 2), id.charAt(id.length() - 1), id);
      Files.write(Path.of(args[0], f.name + ".class"), f.shape);
      Files.write(Path.of(args[0], f.adapter + ".class"), f.adapt);
    }
  }

  private CallShapes() {}

  /** L, I or J for each argument, with the receiver. */
  static String kinds(MethodKey key, boolean receiver) {
    StringBuilder b = new StringBuilder(receiver ? "L" : "");
    for (byte k : key.words) if (k != MethodKey.UPPER) b.append(k == MethodKey.REF ? 'L' : k == MethodKey.WIDE ? 'J' : 'I');
    return b.toString();
  }

  static Shape of(MethodKey key, boolean receiver) {
    if (key.words.length + (receiver ? 1 : 0) > 250) return null;
    String kinds = kinds(key, receiver), id = kinds + "$" + key.returns;
    synchronized (SHAPES) {
      Shape known = SHAPES.get(id);
      if (known == null) SHAPES.put(id, known = define(kinds, key.returns, id));
      return known;
    }
  }

  private static String jvm(char kind) { return kind == 'L' ? OBJECT : String.valueOf(kind); }

  private static Shape define(String kinds, char returns, String id) {
    String desc = descriptor(kinds, returns), name = PACKAGE + "CallShape$" + id;
    if (SHIPPED.contains(id)) {
      try {
        return new Shape(kinds, returns, name, desc, Class.forName((PACKAGE + "CallAdapter$" + id).replace('/', '.'), true, CallShapes.class.getClassLoader()));
      } catch (ClassNotFoundException e) {
        // Made here, as any other.
      }
    }
    Made f = files(kinds, returns, id);
    try {
      LOOKUP.defineClass(f.shape);
      return new Shape(kinds, returns, name, desc, LOOKUP.defineClass(f.adapt));
    } catch (IllegalAccessException e) {
      throw new IllegalStateException(e);
    }
  }

  private static String descriptor(String kinds, char returns) {
    StringBuilder d = new StringBuilder("(");
    for (int i = 0; i < kinds.length(); i++) d.append(jvm(kinds.charAt(i)));
    return d.append(')').append(jvm(returns)).toString();
  }

  static final String LINK = "L" + PACKAGE + "MethodLink;";
  /** The descriptor of {@code virtual} and {@code fixed}: the arguments, then the link. */
  static String through(String desc) { return desc.replace(")", LINK + ")"); }

  /**
   * A static method that finds the code of a link, for its receiver if it is virtual, and calls it. Compiled code calls
   * these where it does not know the method: written out at each such call, the same took a sixth of all compiled code.
   */
  private static void through(ClassBytes shape, boolean virtual, String kinds, char returns, String desc) {
    String name = shape.name;
    int last = 0;
    for (int i = 0; i < kinds.length(); i++) last += kinds.charAt(i) == 'J' ? 2 : 1;
    ClassBytes.Code c = shape.new Code(last + 1);
    if (virtual) {
      c.local(0x19, 0);
      c.local(0x19, last);
      c.invoke(0xb8, PACKAGE + "Rt", "target", "(" + OBJECT + LINK + ")L" + CODE + ";");
    } else {
      c.local(0x19, last);
      c.invoke(0xb6, PACKAGE + "MethodLink", "staticCode", "()L" + CODE + ";");
    }
    c.type(0xc0, name);
    for (int i = 0, at = 0; i < kinds.length(); i++) {
      char k = kinds.charAt(i);
      c.local(k == 'L' ? 0x19 : k == 'J' ? 0x16 : 0x15, at);
      at += k == 'J' ? 2 : 1;
    }
    c.invoke(0xb6, name, "call", desc);
    c.op(switch (returns) { case 'V' -> 0xb1; case 'I' -> 0xac; case 'J' -> 0xad; default -> 0xb0; });
    shape.method(ClassBytes.STATIC, virtual ? "virtual" : "fixed", through(desc), c);
  }

  private record Made(String name, byte[] shape, String adapter, byte[] adapt) {}

  private static Made files(String kinds, char returns, String id) {
    String desc = descriptor(kinds, returns), name = PACKAGE + "CallShape$" + id, adapter = PACKAGE + "CallAdapter$" + id;

    ClassBytes shape = new ClassBytes(name, CODE, ClassBytes.SUPER | ClassBytes.ABSTRACT);
    shape.constructor();
    shape.method(ClassBytes.ABSTRACT, "call", desc, null);
    ClassBytes.Code c = shape.new Code(3);
    if (returns == 'I' || returns == 'J') { c.local(0x19, 1); c.constant(0); }
    c.local(0x19, 0);
    int word = 0;
    for (int i = 0; i < kinds.length(); i++) {
      char k = kinds.charAt(i);
      c.local(0x19, k == 'L' ? 2 : 1);
      c.constant(word);
      if (k == 'L') c.op(0x32);
      else { c.op(0x2f); if (k == 'I') c.op(0x88); }
      word += k == 'J' ? 2 : 1;
    }
    c.invoke(0xb6, name, "call", desc);
    if (returns == 'I') c.op(0x85);
    if (returns == 'I' || returns == 'J') c.op(0x50);
    if (returns != 'L') c.op(1);
    c.op(0xb0);
    shape.method(0, "enter", "([J" + REFS + ")" + OBJECT, c);
    if (kinds.startsWith("L")) through(shape, true, kinds, returns, desc);
    through(shape, false, kinds, returns, desc);

    ClassBytes adapt = new ClassBytes(adapter, name, ClassBytes.SUPER | ClassBytes.FINAL);
    adapt.constructor();
    // call: p = new long[target.size], r = new Object[target.size], words from target.base on, target.run(vm, p, r)
    int p = word + 1, r = word + 2, at = word + 3;
    c = adapt.new Code(word + 4);
    c.local(0x19, 0); c.field(0xb4, CODE, "target", "L" + TARGET + ";"); c.field(0xb4, TARGET, "size", "I");
    c.op(0xbc); c.u1(11); c.local(0x3a, p);
    c.local(0x19, 0); c.field(0xb4, CODE, "target", "L" + TARGET + ";"); c.field(0xb4, TARGET, "size", "I");
    c.type(0xbd, "java/lang/Object"); c.local(0x3a, r);
    c.local(0x19, 0); c.field(0xb4, CODE, "target", "L" + TARGET + ";"); c.field(0xb4, TARGET, "base", "I");
    c.local(0x36, at);
    int local = 1;
    for (int i = 0; i < kinds.length(); i++) {
      char k = kinds.charAt(i);
      c.local(0x19, k == 'L' ? r : p);
      c.local(0x15, at);
      if (local > 1) { c.constant(local - 1); c.op(0x60); }
      if (k == 'L') { c.local(0x19, local); c.op(0x53); }
      else {
        c.local(k == 'J' ? 0x16 : 0x15, local);
        if (k == 'I') c.op(0x85);
        c.op(0x50);
      }
      local += k == 'J' ? 2 : 1;
    }
    c.local(0x19, 0); c.field(0xb4, CODE, "target", "L" + TARGET + ";");
    c.local(0x19, 0); c.field(0xb4, CODE, "vm", "L" + VM + ";");
    c.local(0x19, p); c.local(0x19, r);
    c.invoke(0xb6, TARGET, "run", "(L" + VM + ";[J" + REFS + ")" + OBJECT);
    if (returns == 'L') c.op(0xb0);
    else {
      c.op(0x57);
      if (returns == 'V') c.op(0xb1);
      else {
        c.local(0x19, p); c.constant(0); c.op(0x2f);
        if (returns == 'I') { c.op(0x88); c.op(0xac); }
        else c.op(0xad);
      }
    }
    adapt.method(0, "call", desc, c);
    return new Made(name, shape.finish(), adapter, adapt.finish());
  }

  /** A compiled method's class, initialized, with its constants handed over by the caller. */
  static CallCode instance(byte[] file) { return create(hidden(file)); }

  /** Whether compiled methods may stay for good, as in a process that runs one app. A standby's warm-up app may
   * not, nor a test run's, which has a guest for each test: a class that stays keeps its constants, and by them the guest. */
  static volatile boolean lasting = true;

  static MethodHandles.Lookup.ClassOption[] options() {
    return lasting ? new MethodHandles.Lookup.ClassOption[] {MethodHandles.Lookup.ClassOption.STRONG} : new MethodHandles.Lookup.ClassOption[0];
  }

  /** STRONG shares the engine's class loader data: a class loader's worth of metaspace less for each method. */
  static Class<?> hidden(byte[] file) {
    try {
      return LOOKUP.defineHiddenClass(file, true, options()).lookupClass();
    } catch (IllegalAccessException e) {
      throw new IllegalStateException(e);
    }
  }

  static CallCode create(Class<?> code) {
    try {
      return (CallCode) code.getDeclaredConstructor().newInstance();
    } catch (ReflectiveOperationException e) {
      throw new IllegalStateException(e);
    }
  }

  static CallCode adapter(Shape shape, CallTarget target, Vm vm) {
    CallCode code = create(shape.adapter);
    code.target = target;
    code.vm = vm;
    return code;
  }
}
