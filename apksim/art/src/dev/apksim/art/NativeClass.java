package dev.apksim.art;

import java.io.ByteArrayOutputStream;
import java.io.DataOutputStream;
import java.io.IOException;
import java.lang.invoke.MethodType;
import java.lang.reflect.Modifier;
import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;

/**
 * A JNI peer contains native declarations and small forwarding methods only. A forwarding method
 * calls a typed MethodHandle with the original receiver and parameters. DEX still runs in Vm.
 * Guest constructors allocate the interpreter object. Interface peers declare abstract methods
 * only. A class peer implements those interfaces so a method ID looked up on the interface can
 * be called on an implementor. Reference results are cast back to the declared type.
 */
final class NativeClass {
  /** HotSpot rejects native {@code <clinit>} and {@code <init>} in verified peer classes, so peers declare them under these names. */
  static final String CLINIT = "$apksim$clinit";
  static final String INIT = "$apksim$init";

  private NativeClass() {}

  static boolean isNativeInitializer(String key, int flags) {
    return Modifier.isNative(flags) && (key.equals("<clinit>()V") && Modifier.isStatic(flags)
        || key.startsWith("<init>(") && !Modifier.isStatic(flags));
  }

  static String peerMethodName(String name, boolean isStatic, boolean nativeMethod) {
    if (isStatic && name.equals("<clinit>")) return CLINIT;
    if (nativeMethod && !isStatic && name.equals("<init>")) return INIT;
    return name;
  }

  /** Second argument of the peer wrapper constructor. Guest code cannot name this type. */
  static final String MARK = "dev/apksim/art/GuestNatives$Mark";
  static final String WRAPPER = "(Ljava/lang/Object;L" + MARK + ";)V";

  private static final class Pool {
    private final List<Object> items = new ArrayList<>();
    private final Map<String, Integer> utf = new LinkedHashMap<>();
    Pool() { items.add(null); }

    int utf(String text) {
      Integer known = utf.get(text);
      if (known != null) return known;
      int index = items.size();
      items.add(text);
      utf.put(text, index);
      return index;
    }

    int cls(String name) {
      int nameIndex = utf(name);
      int index = items.size();
      items.add(new int[]{7, nameIndex});
      return index;
    }

    int nameType(String name, String descriptor) {
      int n = utf(name), d = utf(descriptor);
      int index = items.size();
      items.add(new int[]{12, n, d});
      return index;
    }

    int ref(int tag, String owner, String name, String descriptor) {
      int c = cls(owner), nt = nameType(name, descriptor);
      int index = items.size();
      items.add(new int[]{tag, c, nt});
      return index;
    }

    void write(DataOutputStream out) throws IOException {
      out.writeShort(items.size());
      for (int i = 1; i < items.size(); i++) {
        Object item = items.get(i);
        if (item instanceof String text) {
          out.writeByte(1);
          out.writeUTF(text);
        } else {
          int[] entry = (int[]) item;
          out.writeByte(entry[0]);
          out.writeShort(entry[1]);
          if (entry[0] != 7) out.writeShort(entry[2]);
        }
      }
    }
  }

  private static void u2(ByteArrayOutputStream out, int value) {
    out.write(value >> 8);
    out.write(value);
  }

  private static void code(DataOutputStream out, int codeAttr, int stack, int locals, byte[] instructions) throws IOException {
    out.writeShort(1);
    out.writeShort(codeAttr);
    out.writeInt(12 + instructions.length);
    out.writeShort(stack);
    out.writeShort(locals);
    out.writeInt(instructions.length);
    out.write(instructions);
    out.writeShort(0);
    out.writeShort(0);
  }

  private static int slots(MethodType type, boolean receiver) {
    int n = receiver ? 1 : 0;
    for (Class<?> param : type.parameterArray()) n += param == long.class || param == double.class ? 2 : 1;
    return n;
  }

  private static void load(ByteArrayOutputStream body, Class<?> param, int local) {
    body.write(switch (param.descriptorString().charAt(0)) {
      case 'L', '[' -> 0x19;
      case 'J' -> 0x16;
      case 'F' -> 0x17;
      case 'D' -> 0x18;
      default -> 0x15;
    });
    body.write(local);
  }

  private static void ret(ByteArrayOutputStream body, Class<?> type) {
    body.write(switch (type.descriptorString().charAt(0)) {
      case 'V' -> 0xb1;
      case 'L', '[' -> 0xb0;
      case 'J' -> 0xad;
      case 'F' -> 0xae;
      case 'D' -> 0xaf;
      default -> 0xac;
    });
  }

  private static String referenceName(String descriptor) {
    if (descriptor.startsWith("[")) return descriptor;
    if (descriptor.startsWith("L") && descriptor.endsWith(";")) return descriptor.substring(1, descriptor.length() - 1);
    return null;
  }

  private static byte[] forward(boolean isStatic, MethodType type, String returns, int callbacks, int invoke,
      int receiver, int number, Integer cast) {
    var bytes = new ByteArrayOutputStream();
    bytes.write(0xb2);
    u2(bytes, callbacks);
    bytes.write(0x11);
    u2(bytes, number);
    bytes.write(0x32);
    if (isStatic) bytes.write(1);
    else {
      bytes.write(0x2a);
      bytes.write(0xb4);
      u2(bytes, receiver);
    }
    int local = isStatic ? 0 : 1;
    for (Class<?> param : type.parameterArray()) {
      load(bytes, param, local);
      local += param == long.class || param == double.class ? 2 : 1;
    }
    bytes.write(0xb6);
    u2(bytes, invoke);
    if (cast != null) {
      bytes.write(0xc0);
      u2(bytes, cast);
    }
    bytes.write(switch (returns.charAt(0)) {
      case 'V' -> 0xb1;
      case 'L', '[' -> 0xb0;
      case 'J' -> 0xad;
      case 'F' -> 0xae;
      case 'D' -> 0xaf;
      default -> 0xac;
    });
    return bytes.toByteArray();
  }

  private static byte[] construct(MethodType type, int superInit, int callbacks, int invoke, int receiver, int number) {
    var bytes = new ByteArrayOutputStream();
    bytes.write(0x2a);
    bytes.write(0xb7);
    u2(bytes, superInit);
    bytes.write(0x2a);
    bytes.write(0xb2);
    u2(bytes, callbacks);
    bytes.write(0x11);
    u2(bytes, number);
    bytes.write(0x32);
    int local = 1;
    for (Class<?> param : type.parameterArray()) {
      load(bytes, param, local);
      local += param == long.class || param == double.class ? 2 : 1;
    }
    bytes.write(0xb6);
    u2(bytes, invoke);
    bytes.write(0xb5);
    u2(bytes, receiver);
    bytes.write(0xb1);
    return bytes.toByteArray();
  }

  static byte[] emit(String internal, String superclass, String[] interfaces, boolean isInterface,
      Map<String, Integer> methods, Map<String, MethodType> callbacks) {
    Pool pool = new Pool();
    int self = pool.cls(internal);
    int parent = pool.cls(superclass);
    int[] ifaceIdx = new int[interfaces.length];
    for (int i = 0; i < interfaces.length; i++) ifaceIdx[i] = pool.cls(interfaces[i]);
    int superInit = isInterface ? 0 : pool.ref(10, superclass, "<init>", "()V");
    int code = pool.utf("Code");
    int callbacksField = pool.ref(9, internal, "$apksim$callbacks", "[Ljava/lang/invoke/MethodHandle;");
    int receiverField = isInterface ? 0 : pool.ref(9, internal, "$apksim$receiver", "Ljava/lang/Object;");
    pool.cls("java/lang/invoke/MethodHandle");
    Map<String, Integer> invokes = new LinkedHashMap<>();
    Map<String, Integer> names = new LinkedHashMap<>();
    Map<String, Integer> descriptors = new LinkedHashMap<>();
    Map<String, Integer> casts = new LinkedHashMap<>();
    boolean needsCallbacks = false;
    for (var method : methods.entrySet()) {
      String key = method.getKey();
      int args = key.indexOf('(');
      names.put(key, pool.utf(peerMethodName(key.substring(0, args), Modifier.isStatic(method.getValue()),
          Modifier.isNative(method.getValue()))));
      descriptors.put(key, pool.utf(key.substring(args)));
      MethodType type = callbacks.get(key);
      if (type != null) {
        needsCallbacks = true;
        String desc = key.startsWith("<init>") ? type.descriptorString()
            : type.insertParameterTypes(0, Object.class).descriptorString();
        invokes.put(key, pool.ref(10, "java/lang/invoke/MethodHandle", "invokeExact", desc));
        String returns = key.substring(key.indexOf(')') + 1);
        String named = key.startsWith("<init>") ? null : referenceName(returns);
        if (named != null) casts.put(key, pool.cls(named));
      }
    }
    int wrapperName = pool.utf("<init>");
    int wrapperDesc = pool.utf(WRAPPER);
    ByteArrayOutputStream bytes = new ByteArrayOutputStream();
    try (DataOutputStream out = new DataOutputStream(bytes)) {
      out.writeInt(0xcafebabe);
      out.writeInt(52);
      pool.write(out);
      int access = Modifier.PUBLIC | (isInterface ? Modifier.INTERFACE | Modifier.ABSTRACT : 0x0020);
      out.writeShort(access);
      out.writeShort(self);
      out.writeShort(parent);
      out.writeShort(interfaces.length);
      for (int idx : ifaceIdx) out.writeShort(idx);
      int fieldCount = isInterface ? 0 : 1 + (needsCallbacks ? 1 : 0);
      out.writeShort(fieldCount);
      if (!isInterface && needsCallbacks) {
        out.writeShort(Modifier.STATIC | Modifier.PRIVATE);
        out.writeShort(pool.utf("$apksim$callbacks"));
        out.writeShort(pool.utf("[Ljava/lang/invoke/MethodHandle;"));
        out.writeShort(0);
      }
      if (!isInterface) {
        out.writeShort(Modifier.FINAL | Modifier.PRIVATE);
        out.writeShort(pool.utf("$apksim$receiver"));
        out.writeShort(pool.utf("Ljava/lang/Object;"));
        out.writeShort(0);
      }
      int methodCount = isInterface ? 0 : 1;
      for (var method : methods.entrySet()) {
        String key = method.getKey();
        if (key.equals("<clinit>()V") && !Modifier.isNative(method.getValue())) continue;
        if (isInterface && key.startsWith("<init>")) continue;
        methodCount++;
      }
      out.writeShort(methodCount);
      if (!isInterface) {
        out.writeShort(Modifier.PUBLIC);
        out.writeShort(wrapperName);
        out.writeShort(wrapperDesc);
        byte[] wrap = new byte[]{0x2a, (byte) 0xb7, (byte) (superInit >> 8), (byte) superInit, 0x2a, 0x2b,
            (byte) 0xb5, (byte) (receiverField >> 8), (byte) receiverField, (byte) 0xb1};
        code(out, code, 2, 3, wrap);
      }
      int number = 0;
      for (var method : methods.entrySet()) {
        String key = method.getKey();
        if (key.equals("<clinit>()V") && !Modifier.isNative(method.getValue())) continue;
        if (isInterface && key.startsWith("<init>")) continue;
        int flags = method.getValue();
        boolean isStatic = Modifier.isStatic(flags);
        boolean isNative = Modifier.isNative(flags);
        boolean isAbstract = isInterface && !isNative;
        boolean ctor = key.startsWith("<init>");
        out.writeShort(Modifier.PUBLIC | (isStatic ? Modifier.STATIC : 0) | (isNative ? Modifier.NATIVE : 0)
            | (isAbstract ? Modifier.ABSTRACT : 0));
        out.writeShort(names.get(key));
        out.writeShort(descriptors.get(key));
        if (isNative || isAbstract) {
          out.writeShort(0);
          continue;
        }
        MethodType type = callbacks.get(key);
        int invoke = invokes.get(key);
        if (ctor) {
          byte[] body = construct(type, superInit, callbacksField, invoke, receiverField, number++);
          int locals = 1 + slots(type, false);
          code(out, code, locals + 3, locals, body);
        } else {
          byte[] body = forward(isStatic, type, key.substring(key.indexOf(')') + 1), callbacksField, invoke,
              receiverField, number++, casts.get(key));
          int locals = slots(type, !isStatic);
          code(out, code, locals + 3, locals, body);
        }
      }
      out.writeShort(0);
    } catch (IOException e) {
      throw new ClassFormatError(e.toString());
    }
    return bytes.toByteArray();
  }
}
