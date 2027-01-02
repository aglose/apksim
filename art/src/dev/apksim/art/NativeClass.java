package dev.apksim.art;

import java.io.ByteArrayOutputStream;
import java.io.DataOutputStream;
import java.io.IOException;
import java.lang.invoke.MethodType;
import java.lang.reflect.Modifier;
import java.util.Map;

/**
 * A JNI peer contains native declarations and small forwarding methods only. A forwarding method
 * calls a typed MethodHandle with the original receiver and parameters. DEX still runs in Vm.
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

  static String peerMethodName(String name, boolean isStatic) {
    if (isStatic && name.equals("<clinit>")) return CLINIT;
    if (!isStatic && name.equals("<init>")) return INIT;
    return name;
  }

  private static void utf(DataOutputStream out, String text) throws IOException {
    out.writeByte(1);
    out.writeUTF(text);
  }

  private static void entry(DataOutputStream out, int tag, int... indices) throws IOException {
    out.writeByte(tag);
    for (int index : indices) out.writeShort(index);
  }

  private static void code(DataOutputStream out, int stack, int locals, byte[] instructions) throws IOException {
    out.writeShort(1); // one Code attribute
    out.writeShort(7);
    out.writeInt(12 + instructions.length);
    out.writeShort(stack);
    out.writeShort(locals);
    out.writeInt(instructions.length);
    out.write(instructions);
    out.writeShort(0); // exceptions
    out.writeShort(0); // Code attributes
  }

  private static void forward(DataOutputStream out, boolean isStatic, MethodType type, int invoke, int number)
      throws IOException {
    var bytes = new ByteArrayOutputStream();
    var body = new DataOutputStream(bytes);
    entry(body, 0xb2, 13); // getstatic callbacks
    entry(body, 0x11, number); // sipush
    body.writeByte(0x32); // aaload
    if (isStatic) body.writeByte(1); // aconst_null
    else {
      body.writeByte(0x2a); // aload_0
      entry(body, 0xb4, 17); // getfield receiver
    }
    int local = isStatic ? 0 : 1;
    for (Class<?> param : type.parameterArray()) {
      body.writeByte(switch (param.descriptorString().charAt(0)) {
        case 'L', '[' -> 0x19;
        case 'J' -> 0x16;
        case 'F' -> 0x17;
        case 'D' -> 0x18;
        default -> 0x15;
      });
      body.writeByte(local);
      local += param == long.class || param == double.class ? 2 : 1;
    }
    entry(body, 0xb6, invoke); // invokevirtual MethodHandle.invokeExact
    body.writeByte(switch (type.returnType().descriptorString().charAt(0)) {
      case 'V' -> 0xb1;
      case 'L', '[' -> 0xb0;
      case 'J' -> 0xad;
      case 'F' -> 0xae;
      case 'D' -> 0xaf;
      default -> 0xac;
    });
    code(out, local + 2, local, bytes.toByteArray());
  }

  static byte[] emit(String internal, Map<String, Integer> methods, Map<String, MethodType> callbacks) {
    int size = 22 + methods.size() * 2 + callbacks.size() * 3;
    if (size > 65535) throw new ClassFormatError("too many JNI methods");
    ByteArrayOutputStream bytes = new ByteArrayOutputStream();
    try (DataOutputStream out = new DataOutputStream(bytes)) {
      out.writeInt(0xcafebabe);
      out.writeInt(52); // JVM 8
      out.writeShort(size);
      utf(out, internal);                              // 1
      entry(out, 7, 1);                                // 2 this class
      utf(out, "java/lang/Object");                    // 3
      entry(out, 7, 3);                                // 4 Object
      utf(out, "<init>");                              // 5
      utf(out, "()V");                                 // 6
      utf(out, "Code");                                // 7
      entry(out, 12, 5, 6);                            // 8 <init>()V
      entry(out, 10, 4, 8);                            // 9 Object.<init>()V
      utf(out, "$apksim$callbacks");                           // 10
      utf(out, "[Ljava/lang/invoke/MethodHandle;");    // 11
      entry(out, 12, 10, 11);
      entry(out, 9, 2, 12);                            // 13 this.callbacks
      utf(out, "$apksim$receiver");                            // 14
      utf(out, "Ljava/lang/Object;");                  // 15
      entry(out, 12, 14, 15);
      entry(out, 9, 2, 16);                            // 17 this.receiver
      utf(out, "java/lang/invoke/MethodHandle");       // 18
      entry(out, 7, 18);
      utf(out, "invokeExact");                         // 20
      utf(out, "(Ljava/lang/Object;)V");               // 21
      int index = 22;
      for (var method : methods.entrySet()) {
        String key = method.getKey();
        int args = key.indexOf('(');
        utf(out, peerMethodName(key.substring(0, args), Modifier.isStatic(method.getValue())));
        utf(out, key.substring(args));
        index += 2;
        if (callbacks.containsKey(key)) {
          utf(out, callbacks.get(key).insertParameterTypes(0, Object.class).descriptorString());
          entry(out, 12, 20, index);
          entry(out, 10, 19, index + 1);
          index += 3;
        }
      }
      out.writeShort(0x21); // public, super
      out.writeShort(2);
      out.writeShort(4);
      out.writeShort(0); // interfaces
      out.writeShort(2); // fields
      out.writeShort(Modifier.STATIC | Modifier.PRIVATE);
      out.writeShort(10);
      out.writeShort(11);
      out.writeShort(0);
      out.writeShort(Modifier.FINAL | Modifier.PRIVATE);
      out.writeShort(14);
      out.writeShort(15);
      out.writeShort(0);
      out.writeShort(methods.size() + 1);
      out.writeShort(Modifier.PUBLIC);
      out.writeShort(5);
      out.writeShort(21);
      code(out, 2, 2, new byte[]{0x2a, (byte) 0xb7, 0, 9, 0x2a, 0x2b, (byte) 0xb5, 0, 17, (byte) 0xb1});
      index = 22;
      int number = 0;
      for (var method : methods.entrySet()) {
        int flags = method.getValue();
        out.writeShort(Modifier.PUBLIC | (flags & (Modifier.STATIC | Modifier.NATIVE)));
        out.writeShort(index++);
        out.writeShort(index++);
        if (Modifier.isNative(flags)) out.writeShort(0);
        else {
          forward(out, Modifier.isStatic(flags), callbacks.get(method.getKey()), index + 2, number++);
          index += 3;
        }
      }
      out.writeShort(0); // class attributes
    } catch (IOException e) {
      throw new ClassFormatError(e.toString());
    }
    return bytes.toByteArray();
  }
}
