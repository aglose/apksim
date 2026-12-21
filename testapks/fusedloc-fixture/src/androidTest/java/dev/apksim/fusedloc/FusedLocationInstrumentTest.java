package dev.apksim.fusedloc;

import android.content.Context;
import android.location.Location;
import androidx.test.ext.junit.runners.AndroidJUnit4;
import androidx.test.platform.app.InstrumentationRegistry;
import com.google.android.gms.common.ConnectionResult;
import com.google.android.gms.common.GoogleApiAvailability;
import com.google.android.gms.location.FusedLocationProviderClient;
import com.google.android.gms.location.LocationServices;
import com.google.android.gms.tasks.Task;
import java.util.concurrent.atomic.AtomicReference;
import org.junit.Assert;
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
}
