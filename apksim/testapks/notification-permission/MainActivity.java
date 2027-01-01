package dev.apksim.notificationprobe;

import android.app.Activity;
import android.app.Notification;
import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.content.pm.PackageManager;
import android.os.Build;
import android.os.Bundle;
import android.service.notification.StatusBarNotification;
import android.widget.Button;
import android.widget.LinearLayout;
import android.widget.TextView;

/** One request and one ordinary notification per fresh launch. Read back delivery separately. */
public final class MainActivity extends Activity {
  private static final String POST = "android.permission.POST_NOTIFICATIONS";
  private static final String CHANNEL = "probe";
  private static final int ID = 1016;
  private NotificationManager manager;
  private TextView report;
  private Button check;

  @Override public void onCreate(Bundle state) {
    super.onCreate(state);
    manager = getSystemService(NotificationManager.class);
    LinearLayout layout = new LinearLayout(this);
    layout.setOrientation(LinearLayout.VERTICAL);
    Button run = new Button(this);
    run.setText("Run probe");
    run.setAllCaps(false);
    layout.addView(run);
    check = new Button(this);
    check.setText("Check delivery");
    check.setAllCaps(false);
    check.setEnabled(false);
    layout.addView(check);
    report = new TextView(this);
    report.setTextSize(16);
    layout.addView(report);
    setContentView(layout);
    line("runtime=" + Build.VERSION.SDK_INT + " target=" + getApplicationInfo().targetSdkVersion);
    line("initial " + status());
    run.setOnClickListener(v -> {
      run.setEnabled(false);
      manager.createNotificationChannel(new NotificationChannel(CHANNEL, "Probe",
          NotificationManager.IMPORTANCE_DEFAULT));
      if (Build.VERSION.SDK_INT >= 33) {
        line("request=POST_NOTIFICATIONS");
        requestPermissions(new String[] {POST}, ID);
      } else {
        line("request=unsupported callback=none");
        post();
      }
    });
    // notify() returning says nothing about delivery. Let the device process the post first.
    check.setOnClickListener(v -> {
      boolean active = false;
      for (StatusBarNotification n : manager.getActiveNotifications()) {
        if (n.getId() == ID && n.getTag() == null) active = true;
      }
      line("active=" + active);
    });
  }

  private String status() {
    String permission = Build.VERSION.SDK_INT < 33 ? "unsupported"
        : checkSelfPermission(POST) == PackageManager.PERMISSION_GRANTED ? "granted" : "denied";
    return "permission=" + permission + " enabled=" + manager.areNotificationsEnabled();
  }

  @Override public void onRequestPermissionsResult(int code, String[] names, int[] results) {
    super.onRequestPermissionsResult(code, names, results);
    if (code != ID) return;
    if (names.length != 1 || !POST.equals(names[0]) || results.length != 1) {
      line("callback=cancelled-or-unexpected");
      return;
    }
    line("callback=" + (results[0] == PackageManager.PERMISSION_GRANTED ? "granted" : "denied"));
    post();
  }

  private void post() {
    line("before post " + status());
    try {
      manager.notify(ID, new Notification.Builder(this, CHANNEL)
          .setSmallIcon(android.R.drawable.ic_dialog_info)
          .setContentTitle("Probe 1016").setContentText("Local test").build());
      line("notify=returned");
    } catch (SecurityException denied) {
      line("notify=SecurityException");
    }
    check.setEnabled(true);
  }

  private void line(String value) {
    report.append(value + "\n");
  }
}
