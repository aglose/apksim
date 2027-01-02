package dev.apksim;

import android.accessibilityservice.AccessibilityServiceInfo;
import android.app.Activity;
import android.app.AlertDialog;
import android.content.ComponentName;
import android.graphics.drawable.GradientDrawable;
import android.os.Bundle;
import android.provider.Settings;
import android.view.Gravity;
import android.view.View;
import android.view.WindowManager;
import android.view.accessibility.AccessibilityManager;
import android.widget.LinearLayout;
import android.widget.ScrollView;
import android.widget.Switch;
import android.widget.TextView;
import android.window.OnBackInvokedDispatcher;

/** A Settings list and its detail page. The caller resumes only after Back leaves the list. */
public final class SpecialAccessActivity extends Activity {
  private boolean overlay;
  private ComponentName selected;
  private LinearLayout body;
  private boolean dark;
  private int ink, secondary, surface, accent;

  static void pin(Activity a, android.app.PictureInPictureParams params) {
    var display = a.getResources().getDisplayMetrics();
    float ratio = params != null && params.getAspectRatio() != null ? params.getAspectRatioFloat() : 16f / 9;
    if (!(ratio >= 0.4f && ratio <= 2.5f)) ratio = 16f / 9;
    WindowManager.LayoutParams lp = a.getWindow().getAttributes();
    int edge = Math.min(Math.round(220 * display.density), Math.min(display.widthPixels, display.heightPixels) / 2);
    lp.width = Math.round(edge * Math.min(1, ratio));
    lp.height = Math.round(edge / Math.max(1, ratio));
    lp.gravity = Gravity.RIGHT | Gravity.BOTTOM;
    lp.x = Math.round(12 * display.density);
    lp.y = Math.round(48 * display.density);
    lp.flags |= WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE | WindowManager.LayoutParams.FLAG_NOT_TOUCHABLE;
    a.getWindow().setAttributes(lp);
  }

  @Override protected void onCreate(Bundle state) {
    super.onCreate(state);
    overlay = SpecialAccess.overlay(getIntent().getAction());
    dark = getResources().getConfiguration().isNightModeActive();
    ink = dark ? 0xffe4e4ed : 0xff191c23;
    secondary = dark ? 0xffc4c6d0 : 0xff454951;
    surface = dark ? 0xff24272f : 0xffffffff;
    accent = dark ? 0xffacc7ff : 0xff275b9e;
    if (state != null) selected = state.getParcelable("selected", ComponentName.class);
    else if (Settings.ACTION_ACCESSIBILITY_DETAILS_SETTINGS.equals(getIntent().getAction())) {
      String name = getIntent().getStringExtra(android.content.Intent.EXTRA_COMPONENT_NAME);
      if (name != null) selected = ComponentName.unflattenFromString(name);
    }
    getOnBackInvokedDispatcher().registerOnBackInvokedCallback(OnBackInvokedDispatcher.PRIORITY_DEFAULT, this::back);
    render();
  }

  @Override protected void onSaveInstanceState(Bundle state) {
    super.onSaveInstanceState(state);
    state.putParcelable("selected", selected);
  }

  @Override public void onBackPressed() { back(); }

  private void back() {
    if (selected == null || Settings.ACTION_ACCESSIBILITY_DETAILS_SETTINGS.equals(getIntent().getAction())) finish();
    else {
      selected = null;
      render();
    }
  }

  private void render() {
    ScrollView page = new ScrollView(this);
    page.setBackgroundColor(dark ? 0xff11141b : 0xfff3f5fb);
    page.setOnApplyWindowInsetsListener((v, insets) -> {
      var bars = insets.getInsets(android.view.WindowInsets.Type.systemBars());
      v.setPadding(bars.left, bars.top, bars.right, bars.bottom);
      return insets;
    });
    body = new LinearLayout(this);
    body.setOrientation(LinearLayout.VERTICAL);
    body.setPadding(dp(20), dp(8), dp(20), dp(48));
    page.addView(body);
    TextView back = text("←", 28, ink);
    back.setContentDescription("Back");
    back.setGravity(Gravity.CENTER);
    back.setLayoutParams(new LinearLayout.LayoutParams(dp(48), dp(48)));
    back.setOnClickListener(v -> back());
    boolean found = false;
    if (overlay) {
      String pkg = getDataPackage();
      if ((pkg == null || pkg.equals(getPackageName())) && SpecialAccess.asksOverlay(this)) {
        found = true;
        String label = getApplicationInfo().loadLabel(getPackageManager()).toString();
        if (selected == null) {
          heading("Display over other apps");
          row(label, Settings.canDrawOverlays(this), getComponentName());
        } else {
          heading(label);
          toggle("Allow display over other apps", Settings.canDrawOverlays(this), null);
          note("Allow this app to appear on top of other apps you’re using. It may interfere with how you use those apps.");
        }
      }
    } else {
      if (selected == null) {
        heading("Accessibility");
        text("Downloaded apps", 15, accent).setPadding(dp(12), dp(12), 0, dp(12));
      }
      var enabled = SpecialAccess.enabled(this);
      for (AccessibilityServiceInfo info : getSystemService(AccessibilityManager.class).getInstalledAccessibilityServiceList()) {
        ComponentName name = info.getComponentName();
        if (name == null || !getPackageName().equals(name.getPackageName())) continue;
        String label = info.getResolveInfo().serviceInfo.loadLabel(getPackageManager()).toString();
        if (selected == null) row(label, enabled.contains(name), name);
        else if (selected.equals(name)) {
          heading(label);
          toggle(label, enabled.contains(name), name);
          String description = info.loadDescription(getPackageManager());
          note(description != null && !description.isBlank() ? description
              : "This service is provided by " + info.getResolveInfo().serviceInfo.applicationInfo.loadLabel(getPackageManager()) + ".");
        } else continue;
        found = true;
      }
    }
    if (!found) {
      if (overlay) heading("Display over other apps");
      note(overlay ? "No apps requested this access." : "No matching accessibility services.");
    }
    setContentView(page);
  }

  private String getDataPackage() {
    return getIntent().getData() == null ? null : getIntent().getData().getSchemeSpecificPart();
  }

  private void row(String label, boolean enabled, ComponentName name) {
    LinearLayout row = new LinearLayout(this);
    row.setOrientation(LinearLayout.VERTICAL);
    card(row);
    TextView title = new TextView(this);
    title.setText(label);
    title.setTextSize(19);
    title.setTextColor(ink);
    row.addView(title);
    TextView status = new TextView(this);
    status.setText(overlay ? (enabled ? "Allowed" : "Not allowed") : (enabled ? "On" : "Off"));
    status.setTextSize(15);
    status.setTextColor(secondary);
    row.addView(status);
    row.setOnClickListener(v -> {
      selected = name;
      render();
    });
  }

  private void toggle(String label, boolean enabled, ComponentName service) {
    Switch control = new Switch(this);
    control.setText(service == null ? label : "Use " + label);
    control.setTextSize(18);
    control.setTextColor(ink);
    control.setThumbTintList(new android.content.res.ColorStateList(
        new int[][] {{android.R.attr.state_checked}, {}}, new int[] {accent, secondary}));
    control.setChecked(enabled);
    card(control);
    control.setOnClickListener(v -> {
      if (service == null) SpecialAccess.overlay(this, control.isChecked());
      else if (!control.isChecked()) SpecialAccess.service(this, service, false);
      else {
        control.setChecked(false);
        new AlertDialog.Builder(this, dark ? android.R.style.Theme_Material_Dialog_Alert : android.R.style.Theme_Material_Light_Dialog_Alert)
            .setTitle("Allow " + label + " to have full control of your device?")
            .setMessage("Accessibility services can view your screen and perform actions on your behalf. Only allow services you trust.")
            .setNegativeButton("Don’t allow", null)
            .setPositiveButton("Allow", (dialog, which) -> {
              SpecialAccess.service(this, service, true);
              control.setChecked(true);
            }).show();
      }
    });
  }

  private void card(View v) {
    GradientDrawable bg = new GradientDrawable();
    bg.setCornerRadius(dp(22));
    bg.setColor(surface);
    v.setBackground(bg);
    v.setPadding(dp(20), dp(20), dp(20), dp(20));
    var lp = new LinearLayout.LayoutParams(-1, -2);
    lp.bottomMargin = dp(6);
    body.addView(v, lp);
  }

  private void heading(String title) {
    TextView heading = text(title, 32, ink);
    heading.setAccessibilityHeading(true);
    heading.setPadding(dp(10), dp(30), dp(10), dp(32));
  }

  private void note(String message) {
    TextView note = text(message, 15, secondary);
    note.setLineSpacing(dp(3), 1);
    note.setPadding(dp(16), dp(16), dp(16), 0);
  }

  private TextView text(String label, int size, int color) {
    TextView v = new TextView(this);
    v.setText(label);
    v.setTextSize(size);
    v.setTextColor(color);
    body.addView(v);
    return v;
  }

  private int dp(int value) { return Math.round(value * getResources().getDisplayMetrics().density); }
}
