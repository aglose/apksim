package dev.apksim.processes;

import android.app.Instrumentation;
import android.content.Context;
import android.content.Intent;
import android.os.IBinder;
import android.os.Process;
import android.os.SystemClock;
import androidx.test.platform.app.InstrumentationRegistry;
import org.junit.Test;
import static org.junit.Assert.*;

/** The two methods run the same checks in either order. Each needs a fresh process tree and data. */
public class ProcessTest {
  @Test public void firstGuest() throws Exception { checkGuest(); }
  @Test public void secondGuest() throws Exception { checkGuest(); }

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
