package dev.apksim.blefeed;

import android.app.Activity;
import android.bluetooth.BluetoothDevice;
import android.bluetooth.BluetoothGatt;
import android.bluetooth.BluetoothGattCallback;
import android.bluetooth.BluetoothGattCharacteristic;
import android.bluetooth.BluetoothGattDescriptor;
import android.bluetooth.BluetoothGattService;
import android.bluetooth.BluetoothManager;
import android.bluetooth.le.BluetoothLeScanner;
import android.bluetooth.le.ScanCallback;
import android.bluetooth.le.ScanResult;
import android.os.Bundle;
import android.widget.Button;
import android.widget.LinearLayout;
import android.widget.TextView;
import java.util.UUID;

/**
 * Connects to the first BLE peripheral that a scan finds, and shows the last thing that it was told (scripts/blewatch-check.py).
 * A button for each request of GATT, on characteristic FFF1 of service FFF0. It shows notifications on a line of their own.
 */
public class Talk extends Activity {
  private static final UUID SERVICE = uuid(0xfff0), VALUE = uuid(0xfff1), CCC = uuid(0x2902);
  private TextView said, heard;
  private BluetoothGatt gatt;
  private int count;

  private static UUID uuid(int id) {
    return new UUID(((long) id << 32) | 0x1000L, 0x800000805f9b34fbL);
  }

  private static String hex(byte[] bytes) {
    StringBuilder b = new StringBuilder();
    for (byte x : bytes) b.append(String.format("%02X", x));
    return b.length() == 0 ? "-" : b.toString();
  }

  private BluetoothGattCharacteristic value() {
    return gatt.getService(SERVICE).getCharacteristic(VALUE);
  }

  /** The count tells an answer from the same one before. */
  private void say(String what) {
    runOnUiThread(() -> said.setText(++count + " " + what));
  }

  private final BluetoothGattCallback callback = new BluetoothGattCallback() {
    @Override public void onConnectionStateChange(BluetoothGatt g, int status, int state) {
      if (state != BluetoothGatt.STATE_CONNECTED) say("disconnected " + status);
      else if (g.getServices().isEmpty()) g.discoverServices();
    }

    @Override public void onServicesDiscovered(BluetoothGatt g, int status) {
      StringBuilder b = new StringBuilder("connected");
      for (BluetoothGattService s : g.getServices()) b.append(' ').append(s.getCharacteristics().size());
      say(b.toString());
    }

    @Override public void onMtuChanged(BluetoothGatt g, int mtu, int status) {
      say("mtu " + mtu + " " + status);
    }

    @Override public void onCharacteristicRead(BluetoothGatt g, BluetoothGattCharacteristic c, byte[] value, int status) {
      say("read " + hex(value) + " " + status);
    }

    @Override public void onCharacteristicWrite(BluetoothGatt g, BluetoothGattCharacteristic c, int status) {
      say("wrote " + status);
    }

    @Override public void onDescriptorWrite(BluetoothGatt g, BluetoothGattDescriptor d, int status) {
      say("subscribed " + status);
    }

    @Override public void onCharacteristicChanged(BluetoothGatt g, BluetoothGattCharacteristic c, byte[] value) {
      runOnUiThread(() -> heard.setText("heard " + hex(value)));
    }
  };

  private void connect() {
    BluetoothLeScanner scanner = getSystemService(BluetoothManager.class).getAdapter().getBluetoothLeScanner();
    scanner.startScan(new ScanCallback() {
      @Override public void onScanResult(int type, ScanResult result) {
        scanner.stopScan(this);
        if (gatt == null) gatt = result.getDevice().connectGatt(Talk.this, false, callback, BluetoothDevice.TRANSPORT_LE);
      }
    });
  }

  private void subscribe(byte[] how) {
    gatt.setCharacteristicNotification(value(), how[0] != 0);
    gatt.writeDescriptor(value().getDescriptor(CCC), how);
  }

  private void button(LinearLayout to, String label, Runnable press) {
    Button b = new Button(this);
    b.setText(label);
    b.setAllCaps(false);
    b.setOnClickListener(v -> press.run());
    to.addView(b);
  }

  @Override protected void onCreate(Bundle state) {
    super.onCreate(state);
    LinearLayout all = new LinearLayout(this);
    all.setOrientation(LinearLayout.VERTICAL);
    all.addView(said = new TextView(this));
    all.addView(heard = new TextView(this));
    said.setText("0 idle");
    button(all, "Connect", this::connect);
    button(all, "Again", () -> gatt.connect());
    button(all, "Mtu", () -> gatt.requestMtu(185));
    button(all, "Read", () -> gatt.readCharacteristic(value()));
    button(all, "Write", () -> gatt.writeCharacteristic(value(), new byte[] {1, 2}, BluetoothGattCharacteristic.WRITE_TYPE_DEFAULT));
    button(all, "Send", () -> gatt.writeCharacteristic(value(), new byte[] {3}, BluetoothGattCharacteristic.WRITE_TYPE_NO_RESPONSE));
    button(all, "Follow", () -> subscribe(BluetoothGattDescriptor.ENABLE_NOTIFICATION_VALUE));
    button(all, "Ignore", () -> subscribe(BluetoothGattDescriptor.DISABLE_NOTIFICATION_VALUE));
    button(all, "Leave", () -> {
      gatt.close();
      gatt = null;
      say("left");
    });
    setContentView(all);
  }
}
