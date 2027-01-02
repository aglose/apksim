package dev.apksim.processes;

import android.app.Instrumentation;
import android.content.Context;
import android.content.Intent;
import android.os.IBinder;
import android.os.ParcelFileDescriptor;
import android.os.Process;
import android.os.SystemClock;
import androidx.test.platform.app.InstrumentationRegistry;
import java.io.InputStream;
import java.nio.charset.StandardCharsets;
import org.junit.Test;
import static org.junit.Assert.*;

/** The two guest methods run the same checks in either order. Each needs a fresh process tree and data. */
public class ProcessTest {
  @Test public void firstGuest() throws Exception { checkGuest(); }
  @Test public void secondGuest() throws Exception { checkGuest(); }

  /** A command that no frame of the connection holds is refused, and the activity in the other process stays. */
  @Test public void longCommand() throws Exception {
    Instrumentation runner = InstrumentationRegistry.getInstrumentation();
    Context app = runner.getTargetContext();
    app.startActivity(new Intent(app, WebActivity.class).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK));
    String nodes = "";
    for (int i = 0; i < 500 && !nodes.contains("EditText"); i++) {
      runner.waitForIdleSync();
      SystemClock.sleep(10);
      nodes = shell(runner, "apksim nodes");
    }
    assertTrue(nodes, nodes.contains("EditText"));
    String answer;
    try {
      answer = shell(runner, "apksim type " + "x".repeat(9 << 20));
    } catch (Exception refused) {
      answer = String.valueOf(refused.getMessage());
    }
    assertTrue(answer.substring(0, Math.min(200, answer.length())), answer.contains("too long for the activity's process"));
    nodes = shell(runner, "apksim nodes");
    assertTrue(nodes, nodes.contains("EditText"));
  }

  private static String shell(Instrumentation runner, String command) throws Exception {
    try (InputStream in = new ParcelFileDescriptor.AutoCloseInputStream(runner.getUiAutomation().executeShellCommand(command))) {
      return new String(in.readAllBytes(), StandardCharsets.UTF_8);
    }
  }

  private void checkGuest() throws Exception {
    Instrumentation runner = InstrumentationRegistry.getInstrumentation();
    Context app = runner.getTargetContext();
    String remote = App.ask(app, "remote", "pid");
    assertEquals(app.getPackageName() + ":remote", App.remoteAtStart);
    assertFalse(String.valueOf(Process.myPid()).equals(remote));
    assertEquals("unset", App.mark);
    App.mark = "changed";
    assertEquals("unset", App.ask(app, "remote", "mark"));

    Deep.Link link = new Deep.Link();
    assertTrue(app.bindService(new Intent(app, DeepService.class), link, Context.BIND_AUTO_CREATE));
    try {
      for (int i = 0; i < 500 && link.events.isEmpty(); i++) {
        runner.waitForIdleSync();
        SystemClock.sleep(10);
      }
      IBinder binder = (IBinder) link.events.poll();
      assertNotNull(binder);
      assertEquals(remote, Deep.ask(binder, "pid"));
      assertFalse(app.getFileStreamPath("process-test").exists());
      assertEquals("open", Deep.ask(binder, "open process-test"));
      assertEquals("written", Deep.ask(binder, "append test"));
      assertEquals("closed", Deep.ask(binder, "close"));
      assertEquals(4L, app.getFileStreamPath("process-test").length());
    } finally {
      app.unbindService(link);
    }
  }
}
