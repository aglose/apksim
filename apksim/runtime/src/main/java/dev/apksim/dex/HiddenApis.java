package dev.apksim.dex;

import java.lang.reflect.AccessibleObject;
import java.lang.reflect.Constructor;
import java.lang.reflect.Executable;
import java.lang.reflect.Field;
import java.lang.reflect.Method;
import java.lang.reflect.Modifier;
import java.util.ArrayList;
import java.util.List;
import org.objectweb.asm.MethodVisitor;
import org.objectweb.asm.Opcodes;
import org.objectweb.asm.Type;

/**
 * LSPosed's AndroidHiddenApiBypass, answered in Java (translator-and-caches.md "HiddenApiBypass"). The library reaches
 * the framework members that ART hides from reflection by reading ART's own method and field tables out of memory with
 * Unsafe. There are none here, so its static initializer threw an ExceptionInInitializerError, which an app that
 * catches exceptions does not catch (Obtainium: every Flutter plugin after the one that uses it was left unregistered).
 * Nothing is hidden here either, so what the library is asked for is plain reflection.
 *
 * <p>{@link ClassTranslator} finds the class by the names of ART's fields in its code, as R8 renames it, and
 * its methods by their types. An app without those names has one search of each DEX file's sorted strings.
 */
public final class HiddenApis {
  private HiddenApis() {}

  private static final String CLASS = "Ljava/lang/Class;";
  private static final String OBJECT = "Ljava/lang/Object;";
  private static final String STRING = "Ljava/lang/String;";

  /**
   * The body {@code return HiddenApis.answer(arguments)}. For {@code invoke} and {@code newInstance} the answer is the
   * member, and the call is here, in the app's class: a caller-sensitive target (Class.forName) then looks in the loader
   * the library came from, as on a device, and not in this class's. {@code invoke}'s has the rules of {@code
   * dev.apksim.JniNames.method} too.
   */
  static void body(MethodVisitor mv, DexFile.MethodRef m, String answer) {
    mv.visitCode();
    int n = m.params().length; // objects all
    boolean method = answer.equals("invoke");
    String calls = method ? "java/lang/reflect/Method" : answer.equals("newInstance") ? "java/lang/reflect/Constructor" : null;
    for (int i = 0; i < n; i++) mv.visitVarInsn(Opcodes.ALOAD, i);
    mv.visitMethodInsn(Opcodes.INVOKESTATIC, "dev/apksim/dex/HiddenApis", answer,
        calls == null ? m.descriptor() : m.descriptor().substring(0, m.descriptor().indexOf(')') + 1) + "L" + calls + ";", false);
    if (method) {
      // As MethodTranslator does for app code's own Method.invoke: loadClass with a JNI name, the parser factories.
      mv.visitVarInsn(Opcodes.ALOAD, 1);
      mv.visitVarInsn(Opcodes.ALOAD, 3);
      mv.visitVarInsn(Opcodes.ALOAD, 0);
      mv.visitMethodInsn(Opcodes.INVOKESTATIC, "dev/apksim/JniNames", "method", "(L" + calls + ";" + OBJECT + "[" + OBJECT + CLASS + ")L" + calls + ";", false);
      mv.visitInsn(Opcodes.DUP);
      mv.visitVarInsn(Opcodes.ALOAD, 1);
      mv.visitVarInsn(Opcodes.ALOAD, 3);
      mv.visitMethodInsn(Opcodes.INVOKESTATIC, "dev/apksim/JniNames", "arguments", "(L" + calls + ";" + OBJECT + "[" + OBJECT + ")[" + OBJECT, false);
      mv.visitVarInsn(Opcodes.ALOAD, 1);
      mv.visitInsn(Opcodes.SWAP);
    } else if (calls != null) {
      mv.visitVarInsn(Opcodes.ALOAD, n - 1);
    }
    if (calls != null) {
      mv.visitMethodInsn(Opcodes.INVOKEVIRTUAL, calls, answer, method ? "(" + OBJECT + "[" + OBJECT + ")" + OBJECT : "([" + OBJECT + ")" + OBJECT, false);
    }
    mv.visitInsn(Type.getType(m.ret()).getOpcode(Opcodes.IRETURN));
    mv.visitMaxs(n, n);
    mv.visitEnd();
  }

  /** The static initializer without its end in an error: it returns there, and does not log one. */
  static MethodVisitor initializer(MethodVisitor to) {
    return new MethodVisitor(Opcodes.ASM9, to) {
      @Override
      public void visitInsn(int opcode) {
        if (opcode != Opcodes.ATHROW) {
          super.visitInsn(opcode);
          return;
        }
        super.visitInsn(Opcodes.POP);
        super.visitInsn(Opcodes.RETURN);
      }

      @Override
      public void visitMethodInsn(int opcode, String owner, String name, String descriptor, boolean itf) {
        if (owner.equals("android/util/Log") && descriptor.equals("(" + STRING + STRING + "Ljava/lang/Throwable;)I")) {
          super.visitInsn(Opcodes.POP2);
          super.visitInsn(Opcodes.POP);
          super.visitInsn(Opcodes.ICONST_0);
          return;
        }
        super.visitMethodInsn(opcode, owner, name, descriptor, itf);
      }
    };
  }

  /** The method that the library's {@code invoke} calls. */
  public static Method invoke(Class<?> c, Object receiver, String name, Object[] args) throws NoSuchMethodException {
    if (receiver != null && !c.isInstance(receiver)) {
      throw new IllegalArgumentException("this object is not an instance of the given class");
    }
    for (Method m : c.getDeclaredMethods()) {
      if (m.getName().equals(name) && takes(m, args)) return open(m);
    }
    throw new NoSuchMethodException("Cannot find matching method");
  }

  /** The constructor that the library's {@code newInstance} calls. */
  public static Constructor<?> newInstance(Class<?> c, Object[] args) throws NoSuchMethodException {
    for (Constructor<?> k : c.getDeclaredConstructors()) {
      if (takes(k, args)) return open(k);
    }
    throw new NoSuchMethodException("Cannot find matching constructor");
  }

  public static Method getDeclaredMethod(Class<?> c, String name, Class<?>[] types) throws NoSuchMethodException {
    return c.getDeclaredMethod(name, types);
  }

  public static Constructor<?> getDeclaredConstructor(Class<?> c, Class<?>[] types) throws NoSuchMethodException {
    return c.getDeclaredConstructor(types);
  }

  /** The constructors too, as ART keeps both in one table. */
  public static List<Executable> getDeclaredMethods(Class<?> c) {
    List<Executable> all = new ArrayList<>();
    if (c.isPrimitive() || c.isArray()) return all;
    for (Constructor<?> k : c.getDeclaredConstructors()) all.add(k);
    for (Method m : c.getDeclaredMethods()) all.add(m);
    return all;
  }

  public static List<Field> getInstanceFields(Class<?> c) {
    return fields(c, false);
  }

  public static List<Field> getStaticFields(Class<?> c) {
    return fields(c, true);
  }

  private static List<Field> fields(Class<?> c, boolean isStatic) {
    List<Field> some = new ArrayList<>();
    for (Field f : ArtAccess.getDeclaredFields(c)) {
      if (Modifier.isStatic(f.getModifiers()) == isStatic) some.add(f);
    }
    return some;
  }

  /**
   * The library calls a member whatever its access, and hands one out as it is: an app has to make that accessible itself,
   * here as on a device. One the JDK will not open stays closed.
   */
  private static <T extends AccessibleObject> T open(T member) {
    member.trySetAccessible();
    return member;
  }

  /** Whether {@code args} fit as the library checks it: a primitive takes its own box alone, anything else null too. */
  private static boolean takes(Executable e, Object[] args) {
    Class<?>[] types = e.getParameterTypes();
    if (types.length != args.length) return false;
    for (int i = 0; i < types.length; i++) {
      Class<?> t = types[i];
      if (t.isPrimitive()) {
        if (args[i] == null || java.lang.invoke.MethodType.methodType(t).wrap().returnType() != args[i].getClass()) return false;
      } else if (args[i] != null && !t.isInstance(args[i])) {
        return false;
      }
    }
    return true;
  }
}
