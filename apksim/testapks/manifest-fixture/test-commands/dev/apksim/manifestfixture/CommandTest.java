package dev.apksim.manifestfixture;

import static org.junit.Assert.assertEquals;
import static org.junit.Assert.assertTrue;

import android.os.ParcelFileDescriptor;
import androidx.test.platform.app.InstrumentationRegistry;
import java.io.IOException;
import java.io.InputStream;
import java.nio.charset.StandardCharsets;
import org.junit.Test;

/** A plugin's control command from a test's shell (scripts/service-plugin-check.sh), twice: each test has a plugin of its own. */
public class CommandTest {
  @Test public void first() throws IOException { run(); }

  @Test public void second() throws IOException { run(); }

  private static void run() throws IOException {
    assertEquals("calls 1", shell("apksim plugin commands calls"));
    assertEquals("ok", shell("apksim plugin commands null"));
    assertEquals("error: on purpose", shell("apksim plugin commands fail"));
    assertTrue(shell("apksim plugin commands throw").startsWith("error: "));
    assertTrue(shell("apksim plugin commands missing").startsWith("error: "));
    assertTrue(shell("apksim plugin nobody").startsWith("error: usage: "));
    assertEquals("error: nobodys is not available in a test run", shell("apksim nobodys"));
    InstrumentationRegistry.getInstrumentation().runOnMainSync(() -> {
      try {
        assertEquals("calls 6", shell("apksim plugin commands calls"));
      } catch (IOException e) {
        throw new AssertionError(e);
      }
    });
  }

  private static String shell(String command) throws IOException {
    try (InputStream in = new ParcelFileDescriptor.AutoCloseInputStream(
        InstrumentationRegistry.getInstrumentation().getUiAutomation().executeShellCommand(command))) {
      return new String(in.readAllBytes(), StandardCharsets.UTF_8).trim();
    }
  }
}
