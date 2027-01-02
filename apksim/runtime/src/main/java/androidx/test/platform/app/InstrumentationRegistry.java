package androidx.test.platform.app;

import android.app.Instrumentation;
import android.os.Bundle;
import dev.apksim.SuiteRunner;
import java.util.concurrent.atomic.AtomicReference;

/**
 * androidx.test's own (monitor 1.8), which here makes the suite's runner when a @Parameters method asks for it before the
 * first test ({@link SuiteRunner#wanted}): on a device it is registered before any test class is looked at.
 */
public final class InstrumentationRegistry {
  private static final AtomicReference<Instrumentation> instrumentationRef = new AtomicReference<>(null);
  private static final AtomicReference<Bundle> arguments = new AtomicReference<>(null);

  private InstrumentationRegistry() {}

  public static Instrumentation getInstrumentation() {
    SuiteRunner.wanted();
    Instrumentation instrumentation = instrumentationRef.get();
    if (instrumentation == null) {
      throw new IllegalStateException("No instrumentation registered! Must run under a registering instrumentation.");
    }
    return instrumentation;
  }

  public static Bundle getArguments() {
    SuiteRunner.wanted();
    Bundle bundle = arguments.get();
    if (bundle == null) {
      throw new IllegalStateException(
          "No instrumentation arguments registered! Are you running under an Instrumentation which registers arguments?");
    }
    return new Bundle(bundle);
  }

  public static void registerInstance(Instrumentation instrumentation, Bundle bundle) {
    instrumentationRef.set(instrumentation);
    arguments.set(new Bundle(bundle));
  }
}
