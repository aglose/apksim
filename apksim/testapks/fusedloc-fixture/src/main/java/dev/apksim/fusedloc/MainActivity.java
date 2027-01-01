package dev.apksim.fusedloc;

import android.app.Activity;
import android.location.Location;
import android.os.Bundle;
import android.util.Log;
import android.widget.Button;
import android.widget.LinearLayout;
import android.widget.TextView;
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
import java.util.Locale;

/**
 * Minimal unmodified {@code play-services-location:21.3.0} pilot app for issue #1011.
 * Calls {@link FusedLocationProviderClient#getLastLocation()} on launch and on button tap,
 * displaying the exact outcome (fix, null, SecurityException, or ApiException). FOLLOW asks for location updates with a
 * callback, a listener, and a listener that wants two; STOP removes the first two. It shows how many each one got.
 * CURRENT calls getCurrentLocation(), and BRIEF asks for updates for 3 s only.
 */
public final class MainActivity extends Activity {
  private static final String TAG = "FusedLocFixture";
  private TextView status;
  private FusedLocationProviderClient client;
  private int seq;
  private TextView updates;
  private final int[] got = new int[3];  // by the callback, the listener and the listener that wants two
  private final LocationCallback callback = new LocationCallback() {
    @Override
    public void onLocationResult(LocationResult r) {
      for (Location l : r.getLocations()) got(0, l);
    }
  };
  private final LocationListener listener = l -> got(1, l);
  private final LocationListener two = l -> got(2, l);
  private TextView current;
  private int currents;
  private TextView brief;
  private int briefs;
  private final LocationListener shortLived = l -> brief.setText("BRIEF got=" + ++briefs);

  @Override
  protected void onCreate(Bundle savedInstanceState) {
    super.onCreate(savedInstanceState);
    client = LocationServices.getFusedLocationProviderClient(this);

    LinearLayout root = new LinearLayout(this);
    root.setOrientation(LinearLayout.VERTICAL);
    root.setPadding(32, 240, 32, 32);

    status = new TextView(this);
    status.setText("FUSED: pending");
    root.addView(status);

    Button refresh = new Button(this);
    refresh.setText("REFRESH");
    refresh.setOnClickListener(v -> queryLastLocation());
    root.addView(refresh);

    updates = new TextView(this);
    updates.setText("UPDATES: none");
    root.addView(updates);
    Button follow = new Button(this);
    follow.setText("FOLLOW");
    follow.setOnClickListener(v -> follow());
    root.addView(follow);
    Button stop = new Button(this);
    stop.setText("STOP");
    stop.setOnClickListener(v -> {
      client.removeLocationUpdates(callback);
      client.removeLocationUpdates(listener);
    });
    root.addView(stop);

    current = new TextView(this);
    current.setText("CURRENT: none");
    root.addView(current);
    Button now = new Button(this);
    now.setText("CURRENT");
    now.setOnClickListener(v -> current());
    root.addView(now);
    brief = new TextView(this);
    brief.setText("BRIEF: none");
    root.addView(brief);
    Button briefly = new Button(this);
    briefly.setText("BRIEF");
    briefly.setOnClickListener(v -> client.requestLocationUpdates(
        new LocationRequest.Builder(Priority.PRIORITY_HIGH_ACCURACY, 1000).setDurationMillis(3000).build(),
        shortLived, getMainLooper()));
    root.addView(briefly);

    setContentView(root);
    queryLastLocation();
  }

  private void follow() {
    LocationRequest every = new LocationRequest.Builder(Priority.PRIORITY_HIGH_ACCURACY, 1000).build();
    try {
      client.requestLocationUpdates(every, callback, getMainLooper());
      client.requestLocationUpdates(every, listener, getMainLooper());
      client.requestLocationUpdates(new LocationRequest.Builder(every).setMaxUpdates(2).build(), two, getMainLooper());
    } catch (SecurityException e) {
      updates.setText("UPDATES: " + e);
    }
  }

  private void current() {
    int n = ++currents;
    current.setText("CURRENT#" + n + " asking");
    client.getCurrentLocation(Priority.PRIORITY_HIGH_ACCURACY, null).addOnSuccessListener(this, l -> current.setText(
        l == null ? "CURRENT#" + n + " OK null"
            : String.format(Locale.ROOT, "CURRENT#%d OK %.4f,%.4f", n, l.getLatitude(), l.getLongitude())));
  }

  private void got(int who, Location l) {
    got[who]++;
    updates.setText(String.format(Locale.ROOT, "UPDATES callback=%d listener=%d two=%d at %.4f,%.4f",
        got[0], got[1], got[2], l.getLatitude(), l.getLongitude()));
  }

  private void queryLastLocation() {
    int n = ++seq;
    int avail = GoogleApiAvailability.getInstance().isGooglePlayServicesAvailable(this);
    status.setText("FUSED#" + n + ": querying avail=" + avail);
    try {
      client.getLastLocation()
          .addOnSuccessListener(this, (Location loc) -> {
            String msg;
            if (loc == null) {
              msg = "FUSED#" + n + " OK null avail=" + avail;
            } else {
              msg = String.format(
                  Locale.ROOT,
                  "FUSED#%d OK %.5f,%.5f acc=%.1f avail=%d",
                  n, loc.getLatitude(), loc.getLongitude(), loc.getAccuracy(), avail);
            }
            Log.i(TAG, msg);
            status.setText(msg);
          })
          .addOnFailureListener(this, e -> {
            String detail = e instanceof ApiException ae
                ? "ApiException(" + ae.getStatusCode() + "):" + ae.getMessage()
                : e.getClass().getSimpleName() + ":" + e.getMessage();
            String msg = "FUSED#" + n + " ERR " + detail + " avail=" + avail;
            Log.w(TAG, msg, e);
            status.setText(msg);
          });
    } catch (SecurityException se) {
      String msg = "FUSED#" + n + " ERR SecurityException:" + se.getMessage() + " avail=" + avail;
      Log.w(TAG, msg, se);
      status.setText(msg);
    } catch (Throwable t) {
      String msg = "FUSED#" + n + " ERR " + t.getClass().getSimpleName() + ":" + t.getMessage() + " avail=" + avail;
      Log.w(TAG, msg, t);
      status.setText(msg);
    }
  }
}
