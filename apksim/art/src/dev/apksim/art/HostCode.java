package dev.apksim.art;

import java.lang.invoke.MethodHandle;
import java.lang.reflect.Constructor;
import java.lang.reflect.Executable;
import java.lang.reflect.InvocationTargetException;
import java.lang.reflect.Method;
import java.lang.reflect.Modifier;
import java.util.Arrays;

/**
 * A Java method or constructor that guest code calls with its arguments in an array, the receiver first. A method
 * handle that spreads an array is fast, and costs the JDK some generated classes and a fifth of a millisecond the first
 * time. A call by reflection takes a fifth of a microsecond more, so only a method with hundreds of calls earns a handle.
 * With a dozen, opening one screen made 150 classes. The first calls go through reflection, which the JDK answers with its
 * own native code (art/jvm.options asks for that; JDK 17 does so anyway for a method's first calls).
 */
final class HostCode {
  private static final int COLD = 200;
  private final Executable code;
  private final MethodHandle direct;
  private int calls;
  private volatile MethodHandle spread;

  /** direct runs the same code, and has passed the access checks. */
  HostCode(Executable code, MethodHandle direct) { this.code = code; this.direct = direct; }

  Executable executable() { return code; }

  Object call(Object[] all) throws Throwable {
    MethodHandle h = spread;
    if (h == null) {
      if (++calls <= COLD) try {
        if (code instanceof Constructor<?> c) return c.newInstance(all);
        return Modifier.isStatic(code.getModifiers()) ? ((Method) code).invoke(null, all) : ((Method) code).invoke(all[0], Arrays.copyOfRange(all, 1, all.length));
      } catch (InvocationTargetException e) {
        throw e.getCause();
      } catch (IllegalArgumentException | NullPointerException | IllegalAccessException refused) {
        // It did not start. The handle says why, or may call a public method that a nonpublic class declares.
        calls = COLD;
      }
      spread = h = PeerClass.spread(direct, all.length);
    }
    return (Object) h.invokeExact(all);
  }
}
