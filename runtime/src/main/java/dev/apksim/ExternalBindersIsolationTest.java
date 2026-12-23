package dev.apksim;

import android.app.Application;
import android.content.ComponentName;
import android.content.Context;
import android.content.Intent;
import android.content.IntentFilter;
import android.content.ServiceConnection;
import android.content.pm.ApplicationInfo;
import android.content.pm.PackageInfo;
import android.content.pm.PackageManager;
import android.content.pm.ResolveInfo;
import android.content.pm.ServiceInfo;
import android.os.Binder;
import android.os.IBinder;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.ArrayList;
import java.util.List;
import java.util.concurrent.RejectedExecutionException;
import java.util.concurrent.atomic.AtomicBoolean;
import java.util.concurrent.atomic.AtomicInteger;
import org.junit.Assert;
import org.junit.FixMethodOrder;
import org.junit.Test;
import org.junit.runner.JUnitCore;
import org.junit.runner.Result;
import org.junit.runner.notification.Failure;
import org.junit.runners.MethodSorters;
import org.robolectric.RuntimeEnvironment;

/**
 * Two-test isolation verification in a single JVM under {@link SimRunner} (run by
 * {@code scripts/external-binders-check.sh} both locally and in CI):
 * <ul>
 *   <li>{@code test1} registers an external binder + synthetic package, verifies multi-service
 *       binding (bind A then B on one {@link ServiceConnection} without unbinding delivers both),
 *       verifies per-binding callback isolation across bind A -&gt; unbind -&gt; bind B (only B
 *       delivers), and leaves a registration plus an undrained callback behind at teardown.</li>
 *   <li>{@code test2} runs after {@code SimRunner.SimTestEnvironment.resetState()} in the same JVM
 *       and verifies that draining {@code test1}'s stale callback does nothing and that no prior
 *       registrations, synthetic packages, or bindings remain visible.</li>
 * </ul>
 */
public final class ExternalBindersIsolationTest {
  private static final String PKG = "com.example.iso";
  private static final String ACT_LEAK = PKG + ".ACTION_LEAK";
  private static final String ACT_A = PKG + ".ACTION_A";
  private static final String ACT_B = PKG + ".ACTION_B";
  private static final ComponentName SVC_LEAK = new ComponentName(PKG, PKG + ".LeakedService");
  private static final ComponentName SVC_A = new ComponentName(PKG, PKG + ".ServiceA");
  private static final ComponentName SVC_B = new ComponentName(PKG, PKG + ".ServiceB");

  private static final List<Runnable> LEAKED_QUEUE = new ArrayList<>();
  private static final AtomicInteger LEAKED_CALLBACKS = new AtomicInteger();

  private static final String ACT_LASTING = PKG + ".ACTION_LASTING";
  private static final ComponentName SVC_LASTING = new ComponentName(PKG, PKG + ".LastingService");
  private static final List<Runnable> LASTING_QUEUE = new ArrayList<>();
  private static final AtomicInteger DELIVERED = new AtomicInteger();
  private static final AtomicBoolean REFUSE = new AtomicBoolean();
  private static final List<IBinder> LASTING_BINDERS = new ArrayList<>();
  /** A connection that must never be told. */
  private static ServiceConnection neverTold() {
    return new ServiceConnection() {
      @Override public void onServiceConnected(ComponentName name, IBinder service) {
        LEAKED_CALLBACKS.incrementAndGet();
      }
      @Override public void onServiceDisconnected(ComponentName name) {}
    };
  }

  private static final ServiceConnection LASTING = new ServiceConnection() {
    @Override public void onServiceConnected(ComponentName name, IBinder service) {
      LASTING_BINDERS.add(service);
    }
    @Override public void onServiceDisconnected(ComponentName name) {}
  };

  public static void main(String[] args) throws Exception {
    if (args.length < 1) {
      System.err.println("usage: dev.apksim.ExternalBindersIsolationTest <apk>");
      System.exit(2);
    }
    Path apk = Path.of(args[0]).toAbsolutePath();
    System.setProperty("apksim.instrument", "true");
    System.setProperty("robolectric.graphicsMode", "NATIVE");
    System.setProperty("robolectric.sqliteMode", "NATIVE");
    System.setProperty("robolectric.conscryptMode", "OFF");
    System.setProperty("robolectric.looperMode", "PAUSED");

    Path cacheDir = Path.of(System.getProperty("apksim.cacheRoot"), "iso");
    Files.createDirectories(cacheDir);
    AppInfo.load(apk, cacheDir);

    Result result = new JUnitCore().run(new SimRunner(TwoTestSuite.class));
    for (Failure f : result.getFailures()) {
      System.err.println("FAIL: " + f.getTestHeader());
      f.getException().printStackTrace(System.err);
    }
    if (!result.wasSuccessful() || result.getRunCount() != 2) {
      System.err.println("ExternalBindersIsolationTest FAILED: runCount=" + result.getRunCount()
          + " failures=" + result.getFailureCount());
      System.exit(1);
    }
    System.out.println("ok external-binders-isolation tests=2");
    System.exit(0);
  }

  @FixMethodOrder(MethodSorters.NAME_ASCENDING)
  public static class TwoTestSuite {
    @Test
    public void test1_registersAndTestsMultiAndRebindThenLeavesState() {
      Application app = RuntimeEnvironment.getApplication();
      Assert.assertFalse("expected clean state before test1", ExternalBinders.hasEntries());

      PackageInfo pi = new PackageInfo();
      pi.packageName = PKG;
      pi.versionName = "1.0";
      pi.setLongVersionCode(10L);
      ApplicationInfo ai = new ApplicationInfo();
      ai.packageName = PKG;
      ai.enabled = true;
      pi.applicationInfo = ai;
      ResolveInfo ri = new ResolveInfo();
      ServiceInfo si = new ServiceInfo();
      si.packageName = PKG;
      si.name = SVC_LEAK.getClassName();
      si.exported = true;
      si.enabled = true;
      ri.serviceInfo = si;
      ri.filter = new IntentFilter(ACT_LEAK);
      ExternalBinders.registerPackage(app, pi, List.of(), List.of(ri));

      Binder binderLeak = new Binder();
      Binder binderA = new Binder();
      Binder binderB = new Binder();
      ExternalBinders.register(SVC_LEAK, i -> ACT_LEAK.equals(i.getAction()), i -> binderLeak);
      ExternalBinders.register(SVC_A, i -> ACT_A.equals(i.getAction()), i -> binderA);
      ExternalBinders.register(SVC_B, i -> ACT_B.equals(i.getAction()), i -> binderB);

      // Multi-service bind without unbind: bind A then bind B on the same ServiceConnection before draining.
      // Both callbacks must deliver.
      List<Runnable> multiQueue = new ArrayList<>();
      List<ComponentName> multiNames = new ArrayList<>();
      List<IBinder> multiBinders = new ArrayList<>();
      ServiceConnection multiConn = new ServiceConnection() {
        @Override public void onServiceConnected(ComponentName name, IBinder service) {
          multiNames.add(name);
          multiBinders.add(service);
        }
        @Override public void onServiceDisconnected(ComponentName name) {}
      };
      Assert.assertTrue(app.bindService(new Intent(ACT_A), Context.BIND_AUTO_CREATE, multiQueue::add, multiConn));
      Assert.assertTrue(app.bindService(new Intent(ACT_B), Context.BIND_AUTO_CREATE, multiQueue::add, multiConn));
      Assert.assertEquals("both callbacks must be queued before draining", 2, multiQueue.size());
      for (Runnable r : multiQueue) r.run();
      Assert.assertEquals(List.of(SVC_A, SVC_B), multiNames);
      Assert.assertEquals(List.of(binderA, binderB), multiBinders);
      app.unbindService(multiConn);

      // Rebind race: bind A -> unbind -> bind B with same ServiceConnection before draining executor.
      // Only B may reach the client.
      List<Runnable> queue = new ArrayList<>();
      List<ComponentName> names = new ArrayList<>();
      List<IBinder> binders = new ArrayList<>();
      ServiceConnection conn = new ServiceConnection() {
        @Override public void onServiceConnected(ComponentName name, IBinder service) {
          names.add(name);
          binders.add(service);
        }
        @Override public void onServiceDisconnected(ComponentName name) {}
      };
      Assert.assertTrue(app.bindService(new Intent(ACT_A), Context.BIND_AUTO_CREATE, queue::add, conn));
      app.unbindService(conn);
      Assert.assertTrue(app.bindService(new Intent(ACT_B), Context.BIND_AUTO_CREATE, queue::add, conn));
      Assert.assertEquals("both callbacks must be queued before draining", 2, queue.size());
      for (Runnable r : queue) r.run();
      Assert.assertEquals(List.of(SVC_B), names);
      Assert.assertEquals(1, binders.size());
      Assert.assertSame(binderB, binders.get(0));
      app.unbindService(conn);

      // Queue a callback for SVC_LEAK and deliberately leave it undrained + registered at teardown.
      ServiceConnection leakedConn = new ServiceConnection() {
        @Override public void onServiceConnected(ComponentName name, IBinder service) {
          LEAKED_CALLBACKS.incrementAndGet();
        }
        @Override public void onServiceDisconnected(ComponentName name) {}
      };
      Assert.assertTrue(
          app.bindService(new Intent(ACT_LEAK), Context.BIND_AUTO_CREATE, LEAKED_QUEUE::add, leakedConn));
      Assert.assertEquals(1, LEAKED_QUEUE.size());
      Assert.assertNotNull(app.getPackageManager().resolveService(new Intent(ACT_LEAK), 0));

      // Lasting: two binds not delivered at teardown, one of them unbound before it.
      ExternalBinders.registerLasting(SVC_LASTING, i -> ACT_LASTING.equals(i.getAction()), i -> new Binder());
      Assert.assertTrue(app.bindService(new Intent(ACT_LASTING), Context.BIND_AUTO_CREATE, LASTING_QUEUE::add, LASTING));
      Assert.assertTrue(app.bindService(new Intent(ACT_LASTING), Context.BIND_AUTO_CREATE, LASTING_QUEUE::add, leakedConn));
      app.unbindService(leakedConn);
      Assert.assertEquals(2, LASTING_QUEUE.size());
      // One that is delivered, which must not be told again in test2.
      Assert.assertTrue(app.bindService(new Intent(ACT_LASTING), Context.BIND_AUTO_CREATE, Runnable::run, new ServiceConnection() {
        @Override public void onServiceConnected(ComponentName name, IBinder service) {
          DELIVERED.incrementAndGet();
        }
        @Override public void onServiceDisconnected(ComponentName name) {}
      }));
      Assert.assertEquals(1, DELIVERED.get());
      // One whose executor refuses it in test2, as one shut down with test1 would.
      Assert.assertTrue(app.bindService(new Intent(ACT_LASTING), Context.BIND_AUTO_CREATE, r -> {
        if (REFUSE.get()) throw new RejectedExecutionException("shut down");
      }, neverTold()));
      REFUSE.set(true);
    }

    @Test
    public void test2_seesNoOldRegistrationsOrCallbacks() {
      Application app = RuntimeEnvironment.getApplication();
      PackageManager pm = app.getPackageManager();

      // Draining the stale callback queued during test1 must not deliver anything after teardown.
      for (Runnable r : LEAKED_QUEUE) r.run();
      Assert.assertEquals("stale callback from test1 must not fire", 0, LEAKED_CALLBACKS.get());

      Assert.assertFalse("ExternalBinders must be empty in test2", ExternalBinders.hasEntries());
      Assert.assertNull("resolveService must not see test1 registration",
          pm.resolveService(new Intent(ACT_LEAK), 0));
      Assert.assertTrue("queryIntentServices must not see test1 registration",
          pm.queryIntentServices(new Intent(ACT_LEAK), 0).isEmpty());

      AtomicInteger called = new AtomicInteger();
      ServiceConnection conn = new ServiceConnection() {
        @Override public void onServiceConnected(ComponentName name, IBinder service) {
          called.incrementAndGet();
        }
        @Override public void onServiceDisconnected(ComponentName name) {}
      };
      Assert.assertFalse("bindService must fail for test1 registration",
          app.bindService(new Intent(ACT_LEAK), Context.BIND_AUTO_CREATE, Runnable::run, conn));
      Assert.assertEquals(0, called.get());

      try {
        pm.getPackageInfo(PKG, 0);
        Assert.fail("synthetic package from test1 must not remain installed in test2");
      } catch (PackageManager.NameNotFoundException expected) {
        // expected
      }

      // Registered again, a lasting service answers the bind that teardown cut off, with this test's binder.
      for (Runnable r : LASTING_QUEUE) r.run();
      Assert.assertTrue("the callback queued in test1 must not fire", LASTING_BINDERS.isEmpty());
      LASTING_QUEUE.clear();
      Assert.assertTrue("made before the service is back: kept for it",
          app.bindService(new Intent(ACT_LASTING), Context.BIND_AUTO_CREATE, LASTING_QUEUE::add, LASTING));
      ServiceConnection gone = neverTold();
      Assert.assertTrue(app.bindService(new Intent(ACT_LASTING), Context.BIND_AUTO_CREATE, LASTING_QUEUE::add, gone));
      app.unbindService(gone);
      Assert.assertTrue(LASTING_QUEUE.isEmpty());
      Binder now = new Binder();
      ExternalBinders.registerLasting(SVC_LASTING, i -> ACT_LASTING.equals(i.getAction()), i -> now);
      Assert.assertEquals("test1's bind and this test's", 2, LASTING_QUEUE.size());
      for (Runnable r : LASTING_QUEUE) r.run();
      Assert.assertEquals(List.of(now, now), LASTING_BINDERS);
      Assert.assertEquals("delivered in test1, so not again", 1, DELIVERED.get());
      Assert.assertEquals("the connection unbound in test1 must not be told", 0, LEAKED_CALLBACKS.get());
    }
  }
}
