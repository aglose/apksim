package dev.apksim.manifestfixture;

import static org.junit.Assert.assertEquals;
import static org.junit.Assert.assertTrue;

import android.app.Application;
import android.content.Context;
import android.content.pm.ApplicationInfo;
import androidx.test.platform.app.InstrumentationRegistry;
import org.junit.Test;

/** The facts of a running instance that an app reads at startup, in a test run. */
public class InstallFactsTest {
  private static final String PKG = "dev.apksim.manifestfixture";
  private final Context app = InstrumentationRegistry.getInstrumentation().getTargetContext();

  @Test
  public void theApplicationNamesItsProcess() {
    assertEquals(PKG, app.getApplicationInfo().processName);
    assertEquals(PKG, Application.getProcessName());
    assertEquals(PKG, android.os.Process.myProcessName());
  }

  @Test
  public void theApplicationIsInstalled() throws Exception {
    ApplicationInfo asked = app.getPackageManager().getApplicationInfo(PKG, 0);
    assertTrue((app.getApplicationInfo().flags & ApplicationInfo.FLAG_INSTALLED) != 0);
    assertEquals(asked.flags, app.getApplicationInfo().flags);
    assertEquals(asked.deviceProtectedDataDir, app.getApplicationInfo().deviceProtectedDataDir);
  }

  @Test
  public void theManifestsPropertiesAreThere() throws Exception {
    assertEquals(42, app.getPackageManager().getProperty(PKG + ".integer", PKG).getInteger());
    assertEquals("alias", app.getPackageManager()
        .getProperty(PKG + ".where", new android.content.ComponentName(PKG, PKG + ".Alias")).getString());
  }

  /** Each test makes the Application and its providers again, in one process: the factory makes the one, never the other. */
  @Test
  public void onlyTheProvidersOfItsProcessAreMade() {
    assertTrue(Facts.count("TwoNames") > 0);
    assertEquals(0, Facts.count("OtherProvider"));
  }
}
