package dev.apksim.portable;

import android.app.Activity;
import android.content.ComponentName;
import android.content.Intent;
import android.content.ServiceConnection;
import android.content.pm.PackageInfo;
import android.content.pm.PackageManager;
import android.os.Bundle;
import android.os.Handler;
import android.os.IBinder;
import android.os.Message;
import android.os.Messenger;
import android.os.Parcel;
import android.os.RemoteException;
import android.widget.TextView;
import androidx.health.services.client.HealthServices;
import androidx.health.services.client.data.DataType;
import com.google.android.gms.wearable.Wearable;
import java.nio.charset.StandardCharsets;
import java.util.Arrays;

public final class MainActivity extends Activity {
  private static TextView result;

  static void show(String line) {
    result.post(() -> result.append("\n" + line));
  }

  @Override protected void onCreate(Bundle saved) {
    super.onCreate(saved);
    result = new TextView(this);
    result.setText("Started");
    setContentView(result);
    String gms = "com.google.android.gms";
    PackageManager pm = getPackageManager();
    try {
      PackageInfo info = pm.getPackageInfo(gms, PackageManager.GET_SIGNING_CERTIFICATES
          | PackageManager.GET_SIGNATURES | PackageManager.GET_SERVICES);
      byte[] cert = info.signatures[0].toByteArray();
      if (info.services != null && Arrays.stream(info.services).anyMatch(s -> s.name.endsWith(".GcmService"))
          && Arrays.stream(info.services).anyMatch(s -> s.name.endsWith(".WearableService"))) show("Services OK");
      if (Arrays.equals(cert, info.signingInfo.getApkContentsSigners()[0].toByteArray())
          && pm.hasSigningCertificate(gms, cert, PackageManager.CERT_INPUT_RAW_X509)
          && pm.hasSigningCertificate(gms, java.security.MessageDigest.getInstance("SHA-256").digest(cert),
              PackageManager.CERT_INPUT_SHA256)
          && !pm.hasSigningCertificate(gms, new byte[]{0}, PackageManager.CERT_INPUT_RAW_X509)
          && info.getLongVersionCode() == 264832038L
          && pm.checkSignatures(gms, "com.android.vending") == PackageManager.SIGNATURE_MATCH) show("Signing OK");
    } catch (Exception e) { show("Signing " + e); }

    Bundle payload = new Bundle();
    payload.putBoolean("ok", true);
    payload.putByteArray("bytes", new byte[]{-1, 0, 7});
    probe(new Intent().setClassName("example.extras", "example.extras.Echo").addCategory("check")
        .putExtra("source", "bound").putExtra("payload", payload), service -> {
      Parcel request = Parcel.obtain(), reply = Parcel.obtain();
      try {
        request.writeInterfaceToken("example.extras.Echo");
        Bundle body = new Bundle();
        body.putLong("number", 0x100000001L);
        request.writeBundle(body);
        if (!service.transact(IBinder.FIRST_CALL_TRANSACTION, request, reply, 0)) return;
        reply.readException();
        Bundle result = reply.readBundle();
        Bundle nested = result.getBundle("payload");
        if (result.getLong("number") == 0x100000001L && nested.getBoolean("ok")
            && Arrays.equals(nested.getByteArray("bytes"), new byte[]{-1, 0, 7})) show("Extras OK");
      } finally {
        request.recycle();
        reply.recycle();
      }
    });

    probe(new Intent("com.google.android.c2dm.intent.REGISTER").setPackage(gms), service -> {
      Message request = Message.obtain(null, 2, 42, 0);
      request.getData().putBundle("data", new Bundle());
      request.replyTo = new Messenger(new Handler(getMainLooper(), reply -> {
        if (reply.arg1 == 42 && reply.getData().getBoolean("ack")) show("Ack OK");
        return true;
      }));
      new Messenger(service).send(request);
    });

    var messages = Wearable.getMessageClient(this);
    messages.addListener(event -> {
      if ("/echo".equals(event.getPath()) && "local-1".equals(event.getSourceNodeId()))
        show("Received " + new String(event.getData(), StandardCharsets.UTF_8));
    }).onSuccessTask(ignored -> messages.sendMessage("local-1", "/echo", new byte[]{65, 66}))
        .addOnSuccessListener(id -> show("Sent " + id)).addOnFailureListener(e -> show("Wear " + e));
    if (pm.hasSystemFeature(PackageManager.FEATURE_WATCH)) {
      // The built-in Android-only service matches the action. Bind by component alone to test the plugin too.
      String health = "com.google.android.wearable.healthservices";
      probe(new Intent().setClassName(health, health + ".MeasureService"), service -> {
        Parcel request = Parcel.obtain(), reply = Parcel.obtain();
        try {
          request.writeInterfaceToken("androidx.health.services.client.impl.IMeasureApiService");
          if (!service.transact(4, request, reply, 0)) return;
          reply.readException();
          if (reply.readInt() == 1 && new String(reply.createByteArray(), StandardCharsets.UTF_8).contains("HeartRate"))
            show("Measure binder OK");
        } finally {
          request.recycle();
          reply.recycle();
        }
      });
      var caps = HealthServices.getClient(this).getMeasureClient().getCapabilitiesAsync();
      caps.addListener(() -> {
        try {
          if (caps.get().getSupportedDataTypesMeasure().contains(DataType.HEART_RATE_BPM)) show("Heart rate supported");
        } catch (Exception e) { show("Health " + e); }
      }, getMainExecutor());
    }
  }

  private interface Probe { void check(IBinder service) throws RemoteException; }

  private void probe(Intent intent, Probe probe) {
    if (!bindService(intent, new ServiceConnection() {
      @Override public void onServiceConnected(ComponentName component, IBinder service) {
        try { probe.check(service); }
        catch (RemoteException e) { show("Probe " + e); }
        finally { unbindService(this); }
      }
      @Override public void onServiceDisconnected(ComponentName component) {}
    }, BIND_AUTO_CREATE)) show("Bind failed " + intent);
  }
}
