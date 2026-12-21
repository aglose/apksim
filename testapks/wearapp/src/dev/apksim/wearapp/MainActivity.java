package dev.apksim.wearapp;

import android.app.Activity;
import android.content.BroadcastReceiver;
import android.content.ComponentName;
import android.content.Context;
import android.content.Intent;
import android.content.IntentFilter;
import android.content.ServiceConnection;
import android.content.pm.PackageManager;
import android.os.Bundle;
import android.os.IBinder;
import android.os.Parcel;
import android.provider.Settings;
import android.util.Log;
import android.view.InputDevice;
import android.view.KeyEvent;
import android.view.MotionEvent;
import android.view.ViewConfiguration;
import android.widget.LinearLayout;
import android.widget.ScrollView;
import android.widget.TextView;
import com.google.android.wearable.compat.WearableActivityController;
import com.google.wear.Sdk;
import com.google.wear.services.ambient.AmbientManager;
import com.google.wear.services.remoteinteractions.RemoteInteractionsManager;

public class MainActivity extends Activity {
  private static final String TAG = "WearApp";
  private TextView status;
  private ScrollView scroll;
  private WearableActivityController legacyAmbient;
  private boolean ambientActive;
  private boolean burnIn;
  private boolean lowBit;
  private int stemCount;
  private int rotaryCount;
  private int whsApiVersion = -1;
  private String weatherSummary = "none";
  private String lastWearableMsg = "none";

  private final AmbientManager.AmbientCallback modernAmbientCb = new AmbientManager.AmbientCallback() {
    @Override
    public void onEnterAmbient(Bundle details) {
      ambientActive = true;
      burnIn = details.getBoolean(AmbientManager.EXTRA_BURN_IN_PROTECTION, false);
      lowBit = details.getBoolean(AmbientManager.EXTRA_LOWBIT_AMBIENT, false);
      updateStatus();
    }

    @Override
    public void onExitAmbient() {
      ambientActive = false;
      updateStatus();
    }
  };

  private final BroadcastReceiver wearableReceiver = new BroadcastReceiver() {
    @Override
    public void onReceive(Context context, Intent intent) {
      String path = intent.getStringExtra("path");
      String payload = intent.getStringExtra("payload");
      lastWearableMsg = path + "=" + payload;
      Log.i(TAG, "wearable-msg: " + lastWearableMsg);
      updateStatus();
    }
  };

  @Override
  protected void onCreate(Bundle savedInstanceState) {
    super.onCreate(savedInstanceState);
    scroll = new ScrollView(this);
    LinearLayout box = new LinearLayout(this);
    box.setOrientation(LinearLayout.VERTICAL);
    status = new TextView(this);
    status.setPadding(24, 48, 24, 48);
    box.addView(status);
    for (int i = 0; i < 20; i++) {
      TextView item = new TextView(this);
      item.setText("Row " + i);
      item.setPadding(24, 18, 24, 18);
      box.addView(item);
    }
    scroll.addView(box);
    setContentView(scroll);

    legacyAmbient = new WearableActivityController(TAG, this, new WearableActivityController.AmbientCallback() {
      @Override public void onEnterAmbient(Bundle details) { updateStatus(); }
      @Override public void onExitAmbient() { updateStatus(); }
    });
    legacyAmbient.setAmbientEnabled();
    legacyAmbient.onCreate();

    AmbientManager am = Sdk.getWearManager(this, AmbientManager.class);
    if (am != null) am.registerAmbientCallback(getMainExecutor(), modernAmbientCb);

    registerReceiver(wearableReceiver, new IntentFilter("com.google.android.gms.wearable.MESSAGE_RECEIVED"),
        Context.RECEIVER_NOT_EXPORTED);

    bindExternalServices();
    updateStatus();
  }

  private void bindExternalServices() {
    // 1. Bind Wear Health Services
    Intent whs = new Intent("com.google.android.wearable.healthservices.BIND");
    whs.setPackage("com.google.android.wearable.healthservices");
    bindService(whs, new ServiceConnection() {
      @Override
      public void onServiceConnected(ComponentName name, IBinder service) {
        Parcel d = Parcel.obtain();
        Parcel r = Parcel.obtain();
        try {
          service.transact(IBinder.FIRST_CALL_TRANSACTION, d, r, 0);
          r.readException();
          whsApiVersion = r.readInt();
        } catch (Throwable t) {
          Log.w(TAG, "whs transact failed", t);
        } finally {
          d.recycle();
          r.recycle();
        }
        updateStatus();
      }
      @Override public void onServiceDisconnected(ComponentName name) {}
    }, Context.BIND_AUTO_CREATE);

    // 2. Bind Wear Weather Provider
    Intent weather = new Intent("com.google.android.wearable.dwf.weather.BIND");
    weather.setPackage("com.google.android.wearable.dwf.weather");
    bindService(weather, new ServiceConnection() {
      @Override
      public void onServiceConnected(ComponentName name, IBinder service) {
        Parcel d = Parcel.obtain();
        Parcel r = Parcel.obtain();
        try {
          d.writeInterfaceToken("com.google.android.wearable.dwf.weather.IWeatherProviderService");
          service.transact(IBinder.FIRST_CALL_TRANSACTION, d, r, 0);
          r.readException();
          if (r.readInt() != 0) {
            Bundle b = Bundle.CREATOR.createFromParcel(r);
            weatherSummary = b.getString("condition") + ":" + Math.round(b.getFloat("temp_c"));
          }
        } catch (Throwable t) {
          Log.w(TAG, "weather transact failed", t);
        } finally {
          d.recycle();
          r.recycle();
        }
        updateStatus();
      }
      @Override public void onServiceDisconnected(ComponentName name) {}
    }, Context.BIND_AUTO_CREATE);
  }

  @Override
  protected void onResume() {
    super.onResume();
    if (legacyAmbient != null) legacyAmbient.onResume();
  }

  @Override
  protected void onPause() {
    if (legacyAmbient != null) legacyAmbient.onPause();
    super.onPause();
  }

  @Override
  protected void onDestroy() {
    unregisterReceiver(wearableReceiver);
    if (legacyAmbient != null) legacyAmbient.onDestroy();
    super.onDestroy();
  }

  @Override
  public boolean onGenericMotionEvent(MotionEvent event) {
    if ((event.getSource() & InputDevice.SOURCE_ROTARY_ENCODER) != 0
        && event.getAction() == MotionEvent.ACTION_SCROLL) {
      rotaryCount++;
      float delta = -event.getAxisValue(MotionEvent.AXIS_SCROLL)
          * ViewConfiguration.get(this).getScaledVerticalScrollFactor();
      scroll.scrollBy(0, Math.round(delta));
      updateStatus();
      return true;
    }
    return super.onGenericMotionEvent(event);
  }

  @Override
  public boolean onKeyDown(int keyCode, KeyEvent event) {
    if (keyCode == KeyEvent.KEYCODE_STEM_PRIMARY || keyCode == KeyEvent.KEYCODE_STEM_1) {
      stemCount++;
      updateStatus();
      return true;
    }
    return super.onKeyDown(keyCode, event);
  }

  private void updateStatus() {
    int sdk = Sdk.VERSION.WEAR_SDK_INT;
    String dwfProp = "none";
    try {
      PackageManager.Property p = getPackageManager().getProperty("com.google.wear.watchface.format.version", getPackageName());
      dwfProp = String.valueOf(p.isInteger() ? p.getInteger() : p.getString());
    } catch (Throwable ignored) {}
    String wearVer = Settings.Global.getString(getContentResolver(), "wear_os_version_string");
    float vScroll = ViewConfiguration.get(this).getScaledVerticalScrollFactor();
    boolean hasRotaryDev = false;
    for (int id : InputDevice.getDeviceIds()) {
      InputDevice d = InputDevice.getDevice(id);
      if (d != null && (d.getSources() & InputDevice.SOURCE_ROTARY_ENCODER) != 0) hasRotaryDev = true;
    }
    RemoteInteractionsManager rim = Sdk.getWearManager(this, RemoteInteractionsManager.class);
    int remoteStatus = rim != null ? rim.getStatus() : -1;
    String line = "sdk=" + sdk
        + " dwf=" + dwfProp
        + " wearOs=" + wearVer
        + " vScroll=" + Math.round(vScroll)
        + " rotaryDev=" + hasRotaryDev
        + " rotary=" + rotaryCount
        + " scrollY=" + scroll.getScrollY()
        + " stem=" + stemCount
        + " ambient=" + ambientActive + "/" + burnIn + "/" + lowBit
        + " whs=" + whsApiVersion
        + " weather=" + weatherSummary
        + " remote=" + remoteStatus
        + " msg=" + lastWearableMsg;
    status.setText(line);
    Log.i(TAG, "STATUS " + line);
  }
}
