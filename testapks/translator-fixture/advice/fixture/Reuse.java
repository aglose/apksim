package fixture;

import java.lang.annotation.ElementType;
import java.lang.annotation.Retention;
import java.lang.annotation.RetentionPolicy;
import java.lang.annotation.Target;
import java.util.concurrent.Callable;
import net.bytebuddy.asm.Advice;

/**
 * Advice methods that write no parameter, built with D8 --release, which puts another value in a parameter's register
 * once the parameter is dead. Byte Buddy refuses a store to a read-only parameter's slot ("Cannot write to constant
 * value"), so the translator must store such a value elsewhere, also when it is of the parameter's kind.
 */
public class Reuse {
  /** A library's own annotation, bound to a constant, as Mockito's MockMethodAdvice.Identifier. */
  @Retention(RetentionPolicy.RUNTIME)
  @Target(ElementType.PARAMETER)
  @interface Identifier {}

  public static class Dispatcher {
    static Dispatcher get(String id, Object mock) {
      return "id".equals(id) && mock != null ? new Dispatcher() : null;
    }

    boolean isMocked(Object mock) {
      return !"real".equals(mock);
    }

    Callable<?> handle(Object mock, Object[] arguments) {
      return () -> mock + "/" + arguments.length;
    }

    int count(int seed) {
      return seed + 1;
    }
  }

  /** The shape of Mockito's MockMethodAdvice.enter: the dispatcher goes into id's register. */
  @Advice.OnMethodEnter
  static Callable<?> enter(@Identifier String id, @Advice.This Object mock, @Advice.Argument(0) Object[] arguments) {
    Dispatcher dispatcher = Dispatcher.get(id, mock);
    if (dispatcher == null || !dispatcher.isMocked(mock)) return null;
    return dispatcher.handle(mock, arguments);
  }

  /** The same with parameters that have no annotation (the advised method's arguments, read-only), one of them an int. */
  @Advice.OnMethodEnter
  static int enterPlain(int seed, String id, Object mock) {
    Dispatcher dispatcher = Dispatcher.get(id, mock);
    if (dispatcher == null) return -1;
    int count = dispatcher.count(seed);
    return dispatcher.isMocked(mock) ? dispatcher.count(count) : count;
  }

  static String run() throws Exception {
    StringBuilder failures = new StringBuilder();
    Callable<?> c = enter("id", "mock", new Object[2]);
    if (c == null || !"mock/2".equals(c.call())) failures.append("Reuse.enter returned ").append(c).append('\n');
    if (enter("other", "mock", null) != null) failures.append("Reuse.enter with another id is not null\n");
    if (enter("id", "real", null) != null) failures.append("Reuse.enter for an object that is no mock is not null\n");
    int n = enterPlain(5, "id", "mock");
    if (n != 7) failures.append("Reuse.enterPlain returned ").append(n).append('\n');
    return failures.toString();
  }
}
