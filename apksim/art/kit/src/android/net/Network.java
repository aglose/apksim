package android.net;

import android.os.Parcel;
import android.os.Parcelable;
import java.io.FileDescriptor;
import java.io.IOException;
import java.net.DatagramSocket;
import java.net.InetAddress;
import java.net.Proxy;
import java.net.Socket;
import java.net.SocketException;
import java.net.URL;
import java.net.URLConnection;
import java.net.UnknownHostException;
import javax.net.SocketFactory;

/** A network the device is on. There is one here, so binding to it changes nothing. */
public class Network implements Parcelable {
  final int id;

  Network(int id) { this.id = id; }

  public InetAddress[] getAllByName(String host) throws UnknownHostException { return InetAddress.getAllByName(host); }
  public InetAddress getByName(String host) throws UnknownHostException { return InetAddress.getByName(host); }
  public SocketFactory getSocketFactory() { return SocketFactory.getDefault(); }
  public URLConnection openConnection(URL url) throws IOException { return url.openConnection(); }
  public URLConnection openConnection(URL url, Proxy proxy) throws IOException {
    if (proxy == null) throw new IllegalArgumentException("proxy is null");
    return url.openConnection(proxy);
  }
  public void bindSocket(Socket socket) throws IOException { if (socket.isConnected()) throw new SocketException("Socket is connected"); }
  public void bindSocket(DatagramSocket socket) throws IOException { if (socket.isConnected()) throw new SocketException("Socket is connected"); }
  public void bindSocket(FileDescriptor socket) throws IOException { if (!socket.valid()) throw new SocketException("Bad file descriptor"); }

  // The low half is a constant that marks a handle.
  public long getNetworkHandle() { return id == 0 ? 0 : (long) id << 32 | 0xcafed00dL; }
  public static Network fromNetworkHandle(long handle) {
    if (handle == 0) throw new IllegalArgumentException("Network.fromNetworkHandle refusing to instantiate NETID_UNSET Network.");
    if ((handle & 0xffffffffL) != 0xcafed00dL) throw new IllegalArgumentException("Value passed to fromNetworkHandle() is not a network handle.");
    return new Network((int) (handle >>> 32));
  }

  @Override public boolean equals(Object o) { return o instanceof Network && ((Network) o).id == id; }
  @Override public int hashCode() { return id * 11; }
  @Override public String toString() { return Integer.toString(id); }
  @Override public int describeContents() { return 0; }
  @Override public void writeToParcel(Parcel to, int flags) { to.writeInt(id); }
  public static final Creator<Network> CREATOR = new Creator<Network>() {
    @Override public Network createFromParcel(Parcel from) { return new Network(from.readInt()); }
    @Override public Network[] newArray(int n) { return new Network[n]; }
  };
}
