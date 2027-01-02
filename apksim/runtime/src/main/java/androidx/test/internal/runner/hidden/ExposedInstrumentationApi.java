package androidx.test.internal.runner.hidden;

import org.robolectric.android.internal.RoboMonitoringInstrumentation;

/** androidx.test's own only makes hidden methods of Instrumentation visible: see {@link androidx.test.runner.MonitoringInstrumentation}. */
public abstract class ExposedInstrumentationApi extends RoboMonitoringInstrumentation {}
