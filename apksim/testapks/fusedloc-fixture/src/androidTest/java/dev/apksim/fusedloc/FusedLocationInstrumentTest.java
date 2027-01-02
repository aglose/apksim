package dev.apksim.fusedloc;

import android.app.PendingIntent;
import android.content.Context;
import android.content.Intent;
import android.location.Location;
import android.os.Looper;
import android.os.ParcelFileDescriptor;
import androidx.test.ext.junit.runners.AndroidJUnit4;
import androidx.test.platform.app.InstrumentationRegistry;
import com.google.android.gms.common.ConnectionResult;
import com.google.android.gms.common.GoogleApiAvailability;
import com.google.android.gms.common.api.ApiException;
import com.google.android.gms.location.FusedLocationProviderClient;
import com.google.android.gms.location.LocationCallback;
import com.google.android.gms.location.LocationListener;
import com.google.android.gms.location.LocationRequest;
import com.google.android.gms.location.LocationResult;
import com.google.android.gms.location.LocationServices;
import com.google.android.gms.location.Priority;
import com.google.android.gms.tasks.Task;
import java.io.InputStream;
import java.nio.charset.StandardCharsets;
import java.util.Queue;
import java.util.concurrent.ConcurrentLinkedQueue;
import java.util.concurrent.atomic.AtomicReference;
import org.junit.Assert;
import org.junit.Assume;
import org.junit.Test;
import org.junit.runner.RunWith;

/**
 * Instrumentation journey proving the opt-in {@code --experimental-gms-location} pilot works under
 * {@code apksim --instrument} against the unmodified {@code play-services-location:21.3.0} client.
 */
@RunWith(AndroidJUnit4.class)
public final class FusedLocationInstrumentTest {
  @Test
  public void getLastLocationReturnsSeededFixUnderInstrument() throws Exception {
    Context ctx = InstrumentationRegistry.getInstrumentation().getTargetContext();
    Assert.assertEquals(
        ConnectionResult.SUCCESS,
        GoogleApiAvailability.getInstance().isGooglePlayServicesAvailable(ctx));

    FusedLocationProviderClient client = LocationServices.getFusedLocationProviderClient(ctx);
    AtomicReference<Task<Location>> done = new AtomicReference<>();
    client.getLastLocation().addOnCompleteListener(Runnable::run, done::set);

    long deadline = System.nanoTime() + 5_000_000_000L;
    while (done.get() == null && System.nanoTime() < deadline) {
      Thread.sleep(20);
    }
    Task<Location> result = done.get();
    Assert.assertNotNull("getLastLocation task did not complete within 5s", result);
    Assert.assertTrue("getLastLocation failed: " + result.getException(), result.isSuccessful());

    Location loc = result.getResult();
    Assert.assertNotNull("expected seeded --location fix under --instrument", loc);
    Assert.assertEquals(37.7749, loc.getLatitude(), 0.0001);
    Assert.assertEquals(-122.4194, loc.getLongitude(), 0.0001);
    Assert.assertEquals(5.0f, loc.getAccuracy(), 0.1f);
  }

  private final Context app = InstrumentationRegistry.getInstrumentation().getTargetContext();
  private final FusedLocationProviderClient fused = LocationServices.getFusedLocationProviderClient(app);

  private static void shell(String command) throws Exception {
    try (InputStream in = new ParcelFileDescriptor.AutoCloseInputStream(
        InstrumentationRegistry.getInstrumentation().getUiAutomation().executeShellCommand(command))) {
      String answer = new String(in.readAllBytes(), StandardCharsets.UTF_8).trim();
      Assert.assertFalse(command + ": " + answer, answer.startsWith("error"));
    }
  }

  /** Waits by sleeping, as the test above: a test's body is on the main thread here, where Tasks.await may not be called. */
  private static <T> T done(Task<T> task) throws Exception {
    for (int i = 0; i < 250 && !task.isComplete(); i++) Thread.sleep(20);
    Assert.assertTrue("no answer within 5 s", task.isComplete());
    if (task.getException() != null) throw task.getException();
    return task.getResult();
  }

  private static Location poll(Queue<Location> got, int ms) throws Exception {
    for (int i = 0; i < ms / 20 && got.isEmpty(); i++) Thread.sleep(20);
    return got.poll();
  }

  private static void next(Queue<Location> got, double lat, double lng) throws Exception {
    Location l = poll(got, 5000);
    Assert.assertNotNull("no update for " + lat + "," + lng, l);
    Assert.assertEquals(lat, l.getLatitude(), 0.0001);
    Assert.assertEquals(lng, l.getLongitude(), 0.0001);
  }

  private static LocationRequest.Builder every(long ms) {
    return new LocationRequest.Builder(Priority.PRIORITY_HIGH_ACCURACY, ms);
  }

  /** The fix there is comes at once. fused-location-pilot-check.sh has the next ones: `location` is not for test runs. */
  @Test
  public void aCallbackAndAListenerGetTheFix() throws Exception {
    Queue<Location> called = new ConcurrentLinkedQueue<>(), heard = new ConcurrentLinkedQueue<>();
    LocationCallback callback = new LocationCallback() {
      @Override
      public void onLocationResult(LocationResult r) {
        called.addAll(r.getLocations());
      }
    };
    LocationListener listener = heard::add;
    done(fused.requestLocationUpdates(every(1000).build(), callback, Looper.getMainLooper()));
    done(fused.requestLocationUpdates(every(1000).build(), listener, Looper.getMainLooper()));
    next(called, 37.7749, -122.4194);
    next(heard, 37.7749, -122.4194);
    done(fused.removeLocationUpdates(callback));
    done(fused.removeLocationUpdates(listener));
  }

  /** Not simulated, and said so: an app must not wait for updates that never come. */
  @Test
  public void updatesToAPendingIntentFail() {
    PendingIntent intent = PendingIntent.getBroadcast(app, 0, new Intent("fused.UPDATE").setPackage(app.getPackageName()),
        PendingIntent.FLAG_MUTABLE);
    Assert.assertThrows(ApiException.class, () -> done(fused.requestLocationUpdates(every(1000).build(), intent)));
  }

  @Test
  public void getCurrentLocationIsTheFix() throws Exception {
    Location l = done(fused.getCurrentLocation(Priority.PRIORITY_HIGH_ACCURACY, null));
    Assert.assertNotNull(l);
    Assert.assertEquals(37.7749, l.getLatitude(), 0.0001);
  }

  /**
   * A device completes it with null; updates go on waiting for a fix. Only in a run without {@code --location}:
   * fused-location-pilot-check.sh runs it by itself, as a test run cannot take the fix away.
   */
  @Test
  public void withoutAFixGetCurrentLocationIsNullAndUpdatesWait() throws Exception {
    Assume.assumeTrue("needs a run without --location", done(fused.getLastLocation()) == null);
    Assert.assertNull(done(fused.getCurrentLocation(Priority.PRIORITY_HIGH_ACCURACY, null)));
    Queue<Location> heard = new ConcurrentLinkedQueue<>();
    LocationListener listener = heard::add;
    done(fused.requestLocationUpdates(every(1000).build(), listener, Looper.getMainLooper()));
    Assert.assertNull(poll(heard, 1500));
    done(fused.removeLocationUpdates(listener));
  }

  @Test
  public void updatesNeedThePermissionAndACoarseOneIsNotExact() throws Exception {
    Queue<Location> heard = new ConcurrentLinkedQueue<>();
    LocationListener listener = heard::add;
    shell("apksim permission revoke ACCESS_FINE_LOCATION");
    done(fused.requestLocationUpdates(every(1000).build(), listener, Looper.getMainLooper()));
    Location l = poll(heard, 5000);
    Assert.assertNotNull(l);
    Assert.assertTrue("accuracy " + l.getAccuracy(), l.getAccuracy() >= 2000);
    Assert.assertNotEquals(37.7749, l.getLatitude(), 0.00001);
    done(fused.removeLocationUpdates(listener));
    shell("apksim permission revoke ACCESS_COARSE_LOCATION");
    Assert.assertThrows(SecurityException.class,
        () -> done(fused.requestLocationUpdates(every(1000).build(), listener, Looper.getMainLooper())));
  }
}
