package fixture;

import java.util.concurrent.Callable;
import net.bytebuddy.asm.Advice;

/**
 * Advice methods in Byte Buddy's shape. Byte Buddy inlines an advice method's code into the method it advises, and
 * maps the advice's parameter slots onto that method's: a write to a parameter (MockK's and Mockito's exit advice set
 * the advised method's return value with {@code returned = callable.call()}) must store to the parameter's own slot.
 * A translator that copies a written parameter into a local of its own at entry stores to the copy, and the stubbed
 * answer is lost (a mocked call returned null). Byte Buddy takes a write only to a parameter whose annotation allows it,
 * so those are annotated as such; Reuse has the ones it refuses. TranslatorCheck checks the slots; run() checks the
 * methods still run as they read.
 */
public class Checks {
  @Advice.OnMethodExit
  static void exit(@Advice.Return(readOnly = false) Object returned, @Advice.Enter Callable<?> callable) throws Exception {
    if (callable != null) returned = callable.call();
  }

  /** Wide and narrow parameters side by side, each written with a value of its own type and read at the end. */
  @Advice.OnMethodEnter
  static long enter(
      @Advice.Argument(value = 0, readOnly = false) int count,
      @Advice.Argument(value = 1, readOnly = false) long total,
      @Advice.Argument(value = 2, readOnly = false) Object label,
      @Advice.Argument(value = 3, readOnly = false) double scale) {
    count = count + 1;
    total = total * 2;
    if (label == null) label = "none";
    scale = scale / 2;
    return count + total + (long) scale + label.hashCode();
  }

  /** An advice's own local variable, which its exit advice reads: writable without a readOnly element. */
  @Advice.OnMethodEnter
  static void enterLocal(@Advice.This Object self, @Advice.Local("started") Object started) {
    started = self.toString();
  }

  /** An instance method: the receiver keeps slot 0. */
  @Advice.OnMethodExit
  Object exitOn(@Advice.Return(readOnly = false) Object returned, @Advice.Enter Callable<?> callable) throws Exception {
    if (callable != null) returned = callable.call();
    return returned;
  }

  public static String run() throws Exception {
    StringBuilder failures = new StringBuilder();
    exit(null, () -> "stubbed");
    long e = enter(1, 10, null, 9.0);
    if (e != 2 + 20 + 4 + "none".hashCode()) failures.append("enter returned ").append(e).append('\n');
    Object o = new Checks().exitOn("original", () -> "stubbed");
    if (!"stubbed".equals(o)) failures.append("exitOn returned ").append(o).append('\n');
    enterLocal("self", null);
    return failures.append(Reuse.run()).toString();
  }
}
