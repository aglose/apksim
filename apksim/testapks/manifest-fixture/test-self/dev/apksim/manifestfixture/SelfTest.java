package dev.apksim.manifestfixture;

import static org.junit.Assert.assertEquals;

import androidx.test.platform.app.InstrumentationRegistry;
import org.junit.Test;

/** An APK that tests itself, as a library's does: the app and the test are one package. */
public class SelfTest {
  @Test public void theAppIsTheTest() {
    String own = "dev.apksim.manifestfixture.test";
    assertEquals(own, InstrumentationRegistry.getInstrumentation().getTargetContext().getPackageName());
    assertEquals(own, InstrumentationRegistry.getInstrumentation().getContext().getPackageName());
  }
}
