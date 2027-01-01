package net.bytebuddy.agent;

import java.lang.instrument.Instrumentation;

/**
 * apksim's stand-in for Byte Buddy's agent class, with its public API. {@code ByteBuddyAgent.install()} (MockK's JVM
 * agent, Mockito's inline mock maker, or a test's own call) first asks the JVM's system class loader for this class's
 * {@code getInstrumentation()}; apksim.jar comes before the APK's classes there, so this one answers, with the agent
 * {@link dev.apksim.JvmAgent} loads in-process. Without it Byte Buddy attached from another JVM, which failed here
 * ("Could not self-attach to current VM using external process"). Should Byte Buddy still load an agent jar of its own,
 * that jar's Installer is this class too (the system loader finds this one first), and {@link #agentmain} hands the
 * Instrumentation to JvmAgent.
 */
public class Installer {
  public static final String NAME = "net.bytebuddy.agent.Installer";

  private static volatile Instrumentation instrumentation;

  /** The Instrumentation, loading apksim's agent the first time; IllegalStateException as Byte Buddy's when none. */
  public static Instrumentation getInstrumentation() {
    Instrumentation i = instrumentation;
    if (i == null) i = dev.apksim.JvmAgent.instrumentation();
    if (i == null) throw new IllegalStateException("The Byte Buddy agent is not initialized");
    return i;
  }

  public static void premain(String arguments, Instrumentation i) {
    agentmain(arguments, i);
  }

  public static void agentmain(String arguments, Instrumentation i) {
    dev.apksim.JvmAgent.adopt(i);
    instrumentation = i;
  }
}
