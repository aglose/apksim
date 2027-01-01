package dev.apksim;

import android.app.Application;
import android.content.Context;
import android.os.Build;
import android.os.SystemProperties;
import dalvik.system.VMRuntime;
import java.util.Arrays;
import org.junit.Test;
import org.junit.runner.JUnitCore;
import org.junit.runner.Result;
import org.junit.runner.notification.Failure;
import org.robolectric.annotation.Config;

/**
 * Checks that host-matching ABI fields on {@link Build}, {@code ro.product.cpu.*} system properties,
 * and {@link VMRuntime#getCurrentInstructionSet()} / {@link VMRuntime#vmInstructionSet()} are seeded
 * before {@link Application#attachBaseContext(Context)} runs, and that {@code --build} and {@code --prop}
 * still take precedence (issue 1400). Runs inside a real {@link SimRunner} sandbox. Exits 1 on any failure.
 */
public final class DeviceAbiCheck {
  private DeviceAbiCheck() {}

  private static int failed;

  private static void check(boolean ok, String what) {
    System.out.println((ok ? "  ok    " : "  FAIL  ") + what);
    if (!ok) failed++;
  }

  public static final class ProbeApplication extends Application {
    static volatile String[] supportedAbisAtAttach;
    static volatile String[] supported64AtAttach;
    static volatile String[] supported32AtAttach;
    static volatile String cpuAbiAtAttach;
    static volatile String cpuAbi2AtAttach;
    static volatile String propAbiAtAttach;
    static volatile String propAbi2AtAttach;
    static volatile String propAbilistAtAttach;
    static volatile String propAbilist64AtAttach;
    static volatile String propAbilist32AtAttach;
    static volatile String currentIsaAtAttach;
    static volatile String vmIsaAtAttach;

    @Override
    protected void attachBaseContext(Context base) {
      super.attachBaseContext(base);
      supportedAbisAtAttach = Build.SUPPORTED_ABIS;
      supported64AtAttach = Build.SUPPORTED_64_BIT_ABIS;
      supported32AtAttach = Build.SUPPORTED_32_BIT_ABIS;
      cpuAbiAtAttach = Build.CPU_ABI;
      cpuAbi2AtAttach = Build.CPU_ABI2;
      propAbiAtAttach = SystemProperties.get("ro.product.cpu.abi", "");
      propAbi2AtAttach = SystemProperties.get("ro.product.cpu.abi2", "");
      propAbilistAtAttach = SystemProperties.get("ro.product.cpu.abilist", "");
      propAbilist64AtAttach = SystemProperties.get("ro.product.cpu.abilist64", "");
      propAbilist32AtAttach = SystemProperties.get("ro.product.cpu.abilist32", "");
      currentIsaAtAttach = VMRuntime.getCurrentInstructionSet();
      vmIsaAtAttach = VMRuntime.getRuntime().vmInstructionSet();
    }
  }

  @Config(application = ProbeApplication.class)
  public static final class SandboxTest {
    @Test
    public void hostAbiIsSeededBeforeAttachBaseContext() {
      String wantAbi = HostOs.apkAbi();
      String wantIsa = HostOs.instructionSet();
      String override = System.getProperty("apksim.build.SUPPORTED_ABIS");
      String prop = SysProps.get("ro.product.cpu.abilist");  // --prop: over the host's, and Build's field with it
      String wantList = prop != null ? prop : wantAbi;
      String[] wantSupported = (override != null ? override : wantList).split(",");

      assertEq(Arrays.toString(wantSupported), Arrays.toString(ProbeApplication.supportedAbisAtAttach),
          "Build.SUPPORTED_ABIS in attachBaseContext");
      assertEq(Arrays.toString(new String[] {wantAbi}), Arrays.toString(ProbeApplication.supported64AtAttach),
          "Build.SUPPORTED_64_BIT_ABIS in attachBaseContext");
      assertEq("[]", Arrays.toString(ProbeApplication.supported32AtAttach),
          "Build.SUPPORTED_32_BIT_ABIS in attachBaseContext");
      assertEq(wantAbi, ProbeApplication.cpuAbiAtAttach, "Build.CPU_ABI in attachBaseContext");
      assertEq("", ProbeApplication.cpuAbi2AtAttach, "Build.CPU_ABI2 in attachBaseContext");
      assertEq(wantAbi, ProbeApplication.propAbiAtAttach, "ro.product.cpu.abi in attachBaseContext");
      assertEq("", ProbeApplication.propAbi2AtAttach, "ro.product.cpu.abi2 in attachBaseContext");
      assertEq(wantList, ProbeApplication.propAbilistAtAttach, "ro.product.cpu.abilist in attachBaseContext");
      assertEq(wantList, SystemProperties.get("ro.product.cpu.abilist", ""), "ro.product.cpu.abilist in test body");
      assertEq(wantAbi, ProbeApplication.propAbilist64AtAttach, "ro.product.cpu.abilist64 in attachBaseContext");
      assertEq("", ProbeApplication.propAbilist32AtAttach, "ro.product.cpu.abilist32 in attachBaseContext");
      assertEq(wantIsa, ProbeApplication.currentIsaAtAttach, "VMRuntime.getCurrentInstructionSet() in attachBaseContext");
      assertEq(wantIsa, ProbeApplication.vmIsaAtAttach, "VMRuntime.vmInstructionSet() in attachBaseContext");
      assertEq(wantIsa, VMRuntime.getRuntime().vmInstructionSet(), "VMRuntime.vmInstructionSet() in test body");
      assertEq(Arrays.toString(wantSupported), Arrays.toString(Build.SUPPORTED_ABIS),
          "Build.SUPPORTED_ABIS in test body");
    }

    private static void assertEq(String expected, String actual, String label) {
      if (!expected.equals(actual)) {
        throw new AssertionError(label + ": expected=" + expected + " actual=" + actual);
      }
    }
  }

  public static void main(String[] args) throws Exception {
    String label = System.getProperty("apksim.check.label", "default");
    if (!SysProps.launch()) System.exit(1);  // -Dapksim.prop.0, as Main does
    Result r = new JUnitCore().run(new SimRunner(SandboxTest.class));
    if (!r.wasSuccessful()) {
      for (Failure f : r.getFailures()) {
        System.err.println(f.getTrace());
      }
    }
    check(r.wasSuccessful() && r.getRunCount() == 1,
        label + ": SimRunner ABI check (" + r.getRunCount() + " run, " + r.getFailureCount() + " failed)");
    if (failed > 0) System.exit(1);
    System.out.println("DeviceAbiCheck (" + label + "): all checks passed");
    // Robolectric's sandbox keeps a non-daemon main thread alive after JUnit returns.
    System.exit(0);
  }
}
