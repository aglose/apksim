package dev.apksim.accessfixture;

import android.accessibilityservice.AccessibilityService;
import android.accessibilityservice.AccessibilityServiceInfo;
import android.app.Activity;
import android.app.PictureInPictureParams;
import android.content.ComponentName;
import android.content.Intent;
import android.content.res.Configuration;
import android.net.Uri;
import android.os.Bundle;
import android.provider.Settings;
import android.provider.Settings.Secure;
import android.util.Rational;
import android.view.Gravity;
import android.view.accessibility.AccessibilityEvent;
import android.view.accessibility.AccessibilityManager;
import android.widget.Button;
import android.widget.LinearLayout;
import android.widget.TextView;

public class Guide extends Activity {
  public static class Reader extends AccessibilityService {
    @Override public void onAccessibilityEvent(AccessibilityEvent event) {}
    @Override public void onInterrupt() {}
  }
  public static class Invalid extends Reader {}

  public static class ShortRequest extends Activity {
    @Override protected void onCreate(Bundle state) {
      super.onCreate(state);
      requestPermissions(new String[] {android.Manifest.permission.CAMERA}, 10);
      finish();
    }
  }

  private boolean enterOnLeave;
  private int returns, resumes, transitions;
  private TextView state;
  private LinearLayout buttons;
  private TextView guide;

  @Override public void onCreate(Bundle saved) {
    super.onCreate(saved);
    buttons = new LinearLayout(this);
    buttons.setOrientation(LinearLayout.VERTICAL);
    buttons.setGravity(Gravity.CENTER);
    state = new TextView(this);
    buttons.addView(state);
    guide = new TextView(this);
    guide.setGravity(Gravity.CENTER);
    guide.setTextColor(0xffffffff);
    guide.setBackgroundColor(0xff174236);
    guide.setText("Choose Guide demo");
    guide.setTextSize(16);
    Intent overlay = new Intent(Settings.ACTION_MANAGE_OVERLAY_PERMISSION, Uri.parse("package:" + getPackageName()));
    Intent services = new Intent(Settings.ACTION_ACCESSIBILITY_SETTINGS);
    add("Overlay", overlay, false);
    add("With guide", overlay, true);
    add("Services", services, false);
    Button camera = new Button(this);
    camera.setText("Camera");
    camera.setOnClickListener(v -> requestPermissions(new String[] {android.Manifest.permission.CAMERA}, 7));
    buttons.addView(camera);
    Button home = new Button(this);
    home.setText("Guide on leave");
    home.setOnClickListener(v -> enterOnLeave = true);
    buttons.addView(home);
    Button finish = new Button(this);
    finish.setText("Ask and finish");
    finish.setOnClickListener(v -> startActivity(new Intent(this, ShortRequest.class)));
    buttons.addView(finish);
    setContentView(buttons);
  }

  private void add(String label, Intent intent, boolean pip) {
    Button b = new Button(this);
    b.setAllCaps(false);
    b.setText(label);
    b.setOnClickListener(v -> {
      if (pip) enterPictureInPictureMode(new PictureInPictureParams.Builder().setAspectRatio(new Rational(16, 9)).build());
      if (pip) startActivity(intent);
      else startActivityForResult(intent, 23);
    });
    if (intent.resolveActivity(getPackageManager()) != null && (!pip || getPackageManager().hasSystemFeature(
        android.content.pm.PackageManager.FEATURE_PICTURE_IN_PICTURE))) buttons.addView(b);
  }

  @Override protected void onUserLeaveHint() {
    if (enterOnLeave) {
      enterOnLeave = false;
      enterPictureInPictureMode();
    }
  }

  @Override public void onRequestPermissionsResult(int request, String[] names, int[] grants) {
    state.setText("Camera result " + request + " = " + grants[0]);
  }

  @Override protected void onActivityResult(int request, int result, Intent data) {
    if (request == 23 && result == RESULT_CANCELED) returns++;
  }

  @Override public void onPictureInPictureModeChanged(boolean now, Configuration config) {
    super.onPictureInPictureModeChanged(now, config);
    transitions++;
    setContentView(now ? guide : buttons);
  }

  @Override protected void onResume() {
    super.onResume();
    ComponentName name = new ComponentName(this, Reader.class);
    AccessibilityManager am = getSystemService(AccessibilityManager.class);
    boolean active = false;
    for (AccessibilityServiceInfo info : am.getEnabledAccessibilityServiceList(AccessibilityServiceInfo.FEEDBACK_ALL_MASK)) {
      if (name.flattenToShortString().equals(info.getId())) active = true;
    }
    String enabled = Secure.getString(getContentResolver(), Secure.ENABLED_ACCESSIBILITY_SERVICES);
    state.setText("overlay=" + Settings.canDrawOverlays(this) + " active=" + active
        + " secure=" + (enabled != null && enabled.contains(name.flattenToString()))
        + " flag=" + Secure.getInt(getContentResolver(), Secure.ACCESSIBILITY_ENABLED, 0)
        + " manager=" + am.isEnabled() + " installed=" + am.getInstalledAccessibilityServiceList().size()
        + " returns=" + returns + " resumes=" + (++resumes)
        + " pip=" + isInPictureInPictureMode() + " transitions=" + transitions);
  }
}
