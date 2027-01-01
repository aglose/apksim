package dev.apksim.plugin;

import android.util.Base64;
import java.nio.charset.StandardCharsets;
import java.util.concurrent.Callable;
import java.util.function.Supplier;

/**
 * What DexLoadingTest loads at run time and calls through {@link Callable}, an interface its own loader has too. One
 * call goes through the things a loader of DEX code has to get right: a static initializer, a field every loader of
 * the class has its own copy of, an inner class, a lambda (a class D8 makes), an enum, a super call to an interface's
 * default method (which names a class of this same file), and a framework class found through the parent loader.
 */
public final class Greeter implements Callable<String>, Named {
  private static final String STATIC = init();
  public static int instances;
  private final Inner inner = new Inner();

  private static String init() {
    return "static";
  }

  public Greeter() {
    instances++;
  }

  @Override
  public String call() {
    Supplier<String> tone = () -> Tone.WARM.label();
    String encoded = Base64.encodeToString("dex".getBytes(StandardCharsets.UTF_8), Base64.NO_WRAP);
    return STATIC + " " + name() + " " + tone.get() + " " + inner.value() + " " + encoded;
  }

  @Override
  public String name() {
    return "plugin:" + Named.super.name();
  }

  final class Inner {
    String value() {
      return "inner" + instances;
    }
  }
}
