package dev.apksim;

import android.app.compat.CompatChanges;
import android.bluetooth.BluetoothDevice;
import android.bluetooth.BluetoothSocket;
import android.os.Build;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.util.UUID;
import org.robolectric.RuntimeEnvironment;
import org.robolectric.annotation.Implementation;
import org.robolectric.annotation.Implements;
import org.robolectric.annotation.RealObject;
import org.robolectric.shadow.api.Shadow;
import org.robolectric.shadows.ShadowBluetoothSocket;
import org.robolectric.util.reflector.Direct;
import org.robolectric.util.reflector.ForType;
import org.robolectric.util.reflector.Reflector;

/** BluetoothSocket over {@link RfcommSockets}, for {@link ClassicBluetooth}'s devices. */
public final class Rfcomm {
  private Rfcomm() {}

  /** BluetoothSocket's compat change, hidden. */
  private static final long MAKE_SOCKET_READ_BEHAVIOR_CONSISTENT = 383671392L;

  /** A new socket for each call, as a device makes one; Robolectric has one for all devices, which no longer connects once closed. */
  public static BluetoothSocket socket(BluetoothDevice device, UUID uuid) {
    BluetoothSocket socket = Shadow.newInstanceOf(BluetoothSocket.class);
    ShadowSimBluetoothSocket shadow = Shadow.extract(socket);
    boolean endIsMinusOne = Build.VERSION.SDK_INT >= 37 && CompatChanges.isChangeEnabled(MAKE_SOCKET_READ_BEHAVIOR_CONSISTENT);
    shadow.device = device;
    shadow.socket = ClassicBluetooth.DEVICES.sockets.socket(device.getAddress(), uuid, endIsMinusOne);
    return socket;
  }

  /** A socket to a device's service. One that is not made here (an L2CAP channel) stays Robolectric's. */
  @Implements(BluetoothSocket.class)
  public static class ShadowSimBluetoothSocket extends ShadowBluetoothSocket {
    @RealObject BluetoothSocket real;
    private BluetoothDevice device;
    private RfcommSockets.Socket socket;

    @Implementation
    @Override
    protected void connect() throws IOException {
      if (socket == null) {
        super.connect();
        return;
      }
      dev.apksim.ble.Ble.enforceConnect("connect", RuntimeEnvironment.getApplication().getAttributionSource());
      socket.connect();
    }

    @Implementation
    @Override
    protected boolean isConnected() {
      return socket == null ? super.isConnected() : socket.isConnected();
    }

    @Implementation
    @Override
    protected void close() throws IOException {
      if (socket == null) super.close();
      else socket.close();
    }

    @Implementation
    protected BluetoothDevice getRemoteDevice() {
      return socket == null ? Reflector.reflector(SocketReflector.class, real).getRemoteDevice() : device;
    }

    @Implementation
    protected int getConnectionType() {
      return socket == null ? Reflector.reflector(SocketReflector.class, real).getConnectionType() : BluetoothSocket.TYPE_RFCOMM;
    }

    @ForType(BluetoothSocket.class)
    interface SocketReflector {
      @Direct
      BluetoothDevice getRemoteDevice();

      @Direct
      int getConnectionType();
    }

    @Implementation
    @Override
    protected InputStream getInputStream() {
      return socket == null ? super.getInputStream() : socket.input();
    }

    @Implementation
    @Override
    protected OutputStream getOutputStream() {
      return socket == null ? super.getOutputStream() : socket.output();
    }
  }
}
