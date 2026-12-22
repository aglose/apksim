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
import com.google.android.gms.location.LocationServices;
import java.util.Locale;

/**
 * Minimal unmodified {@code play-services-location:21.3.0} pilot app for issue #1011.
 * Calls {@link FusedLocationProviderClient#getLastLocation()} on launch and on button tap,
 * displaying the exact outcome (fix, null, SecurityException, or ApiException).
 */
public final class MainActivity extends Activity {
  private static final String TAG = "FusedLocFixture";
  private TextView status;
  private FusedLocationProviderClient client;
  private int seq;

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

    setContentView(root);
    queryLastLocation();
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
