package dev.apksim.vpnfixture;

import android.app.Activity;
import android.content.Intent;
import android.net.Uri;
import android.os.Bundle;
import android.view.Gravity;
import android.widget.TextView;

/**
 * Minimal VpnService fixture for Linux TUN tests. Starts idle on plain launch so a {@code restart} command leaves no
 * tunnel running; {@code vpnfixture://start} starts {@link FixtureVpnService} and {@code vpnfixture://stop} stops it.
 */
public class MainActivity extends Activity {
  private TextView status;

  @Override
  protected void onCreate(Bundle state) {
    super.onCreate(state);
    status = new TextView(this);
    status.setGravity(Gravity.CENTER);
    status.setText("vpn-fixture: idle");
    setContentView(status);
    if (state == null) handle(getIntent());
  }

  @Override
  protected void onNewIntent(Intent intent) {
    super.onNewIntent(intent);
    handle(intent);
  }

  private void handle(Intent intent) {
    Uri uri = intent == null ? null : intent.getData();
    if (uri == null) return;
    String action = uri.getHost();
    if ("start".equals(action)) {
      Intent svc = new Intent(this, FixtureVpnService.class);
      svc.setAction(FixtureVpnService.ACTION_START);
      svc.putExtra(FixtureVpnService.EXTRA_UPSTREAM, uri.getQueryParameter("upstream"));
      svc.putExtra(FixtureVpnService.EXTRA_EXCLUDE_SELF, "1".equals(uri.getQueryParameter("excludeSelf")));
      svc.putExtra(FixtureVpnService.EXTRA_BLOCKING, !"0".equals(uri.getQueryParameter("blocking")));
      startService(svc);
      status.setText("vpn-fixture: starting");
    } else if ("stop".equals(action)) {
      Intent svc = new Intent(this, FixtureVpnService.class);
      svc.setAction(FixtureVpnService.ACTION_STOP);
      startService(svc);
      status.setText("vpn-fixture: stopping");
    }
  }
}
