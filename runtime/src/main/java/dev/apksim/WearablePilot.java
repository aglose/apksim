package dev.apksim;

import android.app.Application;
import android.content.ComponentName;
import android.content.Intent;
import android.content.IntentFilter;
import android.content.pm.ApplicationInfo;
import android.content.pm.PackageInfo;
import android.content.pm.ResolveInfo;
import android.content.pm.ServiceInfo;
import android.content.pm.Signature;
import android.os.Binder;
import android.os.IBinder;
import android.os.Parcel;
import android.os.RemoteException;
import java.io.BufferedReader;
import java.io.Closeable;
import java.io.IOException;
import java.io.InputStreamReader;
import java.io.PrintWriter;
import java.net.StandardProtocolFamily;
import java.net.UnixDomainSocketAddress;
import java.nio.channels.Channels;
import java.nio.channels.ServerSocketChannel;
import java.nio.channels.SocketChannel;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.ArrayList;
import java.util.Base64;
import java.util.Collections;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.concurrent.CopyOnWriteArrayList;
import java.util.concurrent.atomic.AtomicInteger;

/**
 * Opt-in GMS Wearable Data Layer pilot ({@code --experimental-gms-wearable}) for issue #1026 / #1054.
 *
 * <p>Registered strictly on opt-in cold launches so ordinary launches and standbys never load this
 * class. Uses {@link ExternalBinders} for synthetic Play Services package/service discovery and
 * lazy {@code com.google.android.gms.wearable.BIND} Binder hand-off. Supports single-instance
 * checks as well as two paired apksim instances bridged over a Unix domain socket via
 * {@code -Dapksim.experimental.wearablePeer=listen:/path.sock} and {@code connect:/path.sock}.
 */
final class WearablePilot {
  private static final String GMS_PACKAGE = "com.google.android.gms";
  private static final String VENDING_PACKAGE = "com.android.vending";
  private static final long GMS_VERSION_CODE = 243635000L;
  private static final String ACTION_BIND = "com.google.android.gms.wearable.BIND";
  private static final ComponentName COMPONENT =
      new ComponentName(GMS_PACKAGE, GMS_PACKAGE + ".wearable.service.WearableService");

  private static final String DESCRIPTOR = "com.google.android.gms.wearable.internal.IWearableService";
  private static final String GMS_BROKER_DESCRIPTOR = "com.google.android.gms.common.internal.IGmsServiceBroker";
  private static final String GMS_CALLBACKS_DESCRIPTOR = "com.google.android.gms.common.internal.IGmsCallbacks";
  private static final String WEARABLE_CALLBACKS_DESCRIPTOR =
      "com.google.android.gms.wearable.internal.IWearableCallbacks";
  private static final String WEARABLE_LISTENER_DESCRIPTOR =
      "com.google.android.gms.wearable.internal.IWearableListener";

  // GMS IGmsServiceBroker / IWearableService transaction codes
  private static final int TX_GMS_GET_SERVICE = 46;
  private static final int TX_SEND_MESSAGE = 12;
  private static final int TX_GET_LOCAL_NODE = 14;
  private static final int TX_GET_CONNECTED_NODES = 15;
  private static final int TX_ADD_LISTENER = 16;
  private static final int TX_REMOVE_LISTENER = 17;

  // GMS IWearableCallbacks transaction codes
  private static final int CB_ON_SEND_MESSAGE = 7;
  private static final int CB_ON_GET_LOCAL_NODE = 9;
  private static final int CB_ON_GET_CONNECTED_NODES = 10;
  private static final int CB_ON_STATUS = 11;

  // GMS IWearableListener transaction codes
  private static final int LISTENER_ON_MESSAGE_RECEIVED = 2;

  // WearableStatusCodes.TARGET_NODE_NOT_CONNECTED
  private static final int STATUS_TARGET_NODE_NOT_CONNECTED = 4000;
  private static final int SAFE_PARCEL_MAGIC = 0x4f45;

  // Valid X.509 certificate for synthetic com.google.android.gms PackageInfo.
  private static final String GMS_CERTIFICATE =
      "MIIEQzCCAyugAwIBAgIJAMLgh0ZkSjCNMA0GCSqGSIb3DQEBBAUAMHQxCzAJBgNVBAYTAlVTMRMwEQYD"
          + "VQQIEwpDYWxpZm9ybmlhMRYwFAYDVQQHEw1Nb3VudGFpbiBWaWV3MRQwEgYDVQQKEwtHb29nbGUgSW5j"
          + "LjEQMA4GA1UECxMHQW5kcm9pZDEQMA4GA1UEAxMHQW5kcm9pZDAeFw0wODA4MjEyMzEzMzRaFw0zNjAx"
          + "MDcyMzEzMzRaMHQxCzAJBgNVBAYTAlVTMRMwEQYDVQQIEwpDYWxpZm9ybmlhMRYwFAYDVQQHEw1Nb3Vu"
          + "dGFpbiBWaWV3MRQwEgYDVQQKEwtHb29nbGUgSW5jLjEQMA4GA1UECxMHQW5kcm9pZDEQMA4GA1UEAxMH"
          + "QW5kcm9pZDCCASAwDQYJKoZIhvcNAQEBBQADggENADCCAQgCggEBAKtWLgDYO6IIrgqWbxJOKdoR8qtW"
          + "0I9Y4sypEwPpt1TTcvZApxsdyxMJZ2JORland2qSGT2y5b+3JKkedxiLDmpHpDsz2WCbdxgxRczfey5Y"
          + "ZnTJ4VZbH0xqWVW/8lGmPav5xVwnIiJS6HXk+BVKZF+JcWjAsb/GEuq/eFdpuzSqeYTcfi6idkyugwfY"
          + "wXFU1+5fZKUaRKYCwkkFQVfcAs1fXA5V+++FGfvjJ/CxURaSxaBvGdGDhfXE28LWuT9ozCl5xw4Yq5OG"
          + "azvV24mZVSoOO0yZ31j7kYvtwYK6NeADwbSxDdJEqO4k//0zOHKrUiGYXtqw/A0LFFtqoZKFjnkCAQOj"
          + "gdkwgdYwHQYDVR0OBBYEFMd9jMIhF1Ylmn/Tgt9r45jk14alMIGmBgNVHSMEgZ4wgZuAFMd9jMIhF1Yl"
          + "mn/Tgt9r45jk14aloXikdjB0MQswCQYDVQQGEwJVUzETMBEGA1UECBMKQ2FsaWZvcm5pYTEWMBQGA1UE"
          + "BxMNTW91bnRhaW4gVmlldzEUMBIGA1UEChMLR29vZ2xlIEluYy4xEDAOBgNVBAsTB0FuZHJvaWQxEDAO"
          + "BgNVBAMTB0FuZHJvaWSCCQDC4IdGZEowjTAMBgNVHRMEBTADAQH/MA0GCSqGSIb3DQEBBAUAA4IBAQBt"
          + "0lLO74UwLDYKqs6Tm8/yzKkEu116FmH4rkaymUIE0P9KaMftGlMexFlaYjzmB2OxZyl6euNXEsQH8gjw"
          + "yxCUKRJNexBiGcCEyj6z+a1fuHHvkiaai+KL8W1EyNmgjmyy8AW7P+LLlkR+ho5zEHatRbM/YAnqGcFh"
          + "5iZBqpknHf1SKMXFh4dd239FJ1jWYfbMDMy3NS5CTMQ2XFI1MvcyUTdZPErjQfTbQe3aDQsQcafEQPD+"
          + "nqActifKZ0Np0IS9L9kR/wbNvyz6ENwPiTrjV2KRkEjH78ZMcUQXg0L3BYHJ3lc69Vs5Ddf9uUGGMYld"
          + "X3WfMBEmh/9iFBDAaTCK";

  private record PeerNode(String id, String displayName) {}

  private final String nodeId;
  private final String nodeDisplayName;
  private final AtomicInteger nextRequestId = new AtomicInteger(1);
  private final CopyOnWriteArrayList<IBinder> liveListeners = new CopyOnWriteArrayList<>();
  private final Map<String, PeerNode> connectedPeers = Collections.synchronizedMap(new LinkedHashMap<>());
  private final CopyOnWriteArrayList<PrintWriter> brokerClients = new CopyOnWriteArrayList<>();
  private final Map<PrintWriter, String> clientNodeIds = Collections.synchronizedMap(new LinkedHashMap<>());
  private volatile PrintWriter peerOut;
  private volatile ServerSocketChannel brokerServer;
  private volatile Path ownedUnixSocket;
  private volatile boolean running;
  private volatile WearableBinder binder;

  private WearablePilot(String nodeId, String nodeDisplayName) {
    this.nodeId = nodeId;
    this.nodeDisplayName = nodeDisplayName;
  }

  static void install(Application app) {
    String peerSpec = System.getProperty("apksim.experimental.wearablePeer", "").trim();
    boolean isListen = peerSpec.startsWith("listen:");
    boolean isConnect = peerSpec.startsWith("connect:");
    String defaultId = isListen ? "phone-1" : (isConnect ? "watch-1" : "local-1");
    String id = System.getProperty("apksim.experimental.wearableNodeId", defaultId);
    WearablePilot pilot = new WearablePilot(id, id);

    PackageInfo gmsPkg = syntheticPackage(GMS_PACKAGE, GMS_VERSION_CODE, "24.36.35", GMS_CERTIFICATE);
    PackageInfo vendingPkg = syntheticPackage(VENDING_PACKAGE, 84000000L, "40.0.0", GMS_CERTIFICATE);

    ServiceInfo si = new ServiceInfo();
    si.packageName = COMPONENT.getPackageName();
    si.name = COMPONENT.getClassName();
    si.exported = true;
    si.enabled = true;
    si.applicationInfo = gmsPkg.applicationInfo;
    ResolveInfo ri = new ResolveInfo();
    ri.serviceInfo = si;
    ri.filter = new IntentFilter(ACTION_BIND);

    ExternalBinders.registerPackage(app, gmsPkg, List.of(), List.of(ri));
    ExternalBinders.registerPackage(app, vendingPkg, List.of(), List.of());
    ExternalBinders.register(
        COMPONENT,
        intent -> ACTION_BIND.equals(intent.getAction()) || COMPONENT.equals(intent.getComponent()),
        intent -> pilot.getOrCreateBinder());

    if (isListen) {
      pilot.startUnixBroker(Path.of(peerSpec.substring("listen:".length())));
    } else if (isConnect) {
      pilot.connectUnixBroker(Path.of(peerSpec.substring("connect:".length())));
    }
    Runtime.getRuntime().addShutdownHook(new Thread(pilot::shutdown, "apksim-wearable-pilot-shutdown"));
  }

  private static PackageInfo syntheticPackage(String pkg, long versionCode, String versionName, String certB64) {
    PackageInfo pi = new PackageInfo();
    pi.packageName = pkg;
    pi.versionName = versionName;
    pi.setLongVersionCode(versionCode);
    pi.signatures = new Signature[] {new Signature(Base64.getDecoder().decode(certB64))};
    ApplicationInfo ai = new ApplicationInfo();
    ai.packageName = pkg;
    ai.enabled = true;
    ai.flags = ApplicationInfo.FLAG_INSTALLED | ApplicationInfo.FLAG_SYSTEM;
    pi.applicationInfo = ai;
    return pi;
  }

  private synchronized IBinder getOrCreateBinder() {
    if (binder == null) {
      binder = new WearableBinder();
    }
    return binder;
  }

  private void startUnixBroker(Path sockPath) {
    running = true;
    try {
      if (sockPath.getParent() != null) Files.createDirectories(sockPath.getParent());
      Files.deleteIfExists(sockPath);
      ServerSocketChannel ssc = ServerSocketChannel.open(StandardProtocolFamily.UNIX);
      ssc.bind(UnixDomainSocketAddress.of(sockPath));
      brokerServer = ssc;
      ownedUnixSocket = sockPath;
      Thread accept = new Thread(() -> {
        while (running && ssc.isOpen()) {
          try {
            SocketChannel ch = ssc.accept();
            PrintWriter pw = new PrintWriter(Channels.newOutputStream(ch), true, StandardCharsets.UTF_8);
            brokerClients.add(pw);
            pw.println(helloLine());
            Thread reader = new Thread(() -> readLoop(ch, pw, true), "apksim-wearable-pilot-client");
            reader.setDaemon(true);
            reader.start();
          } catch (IOException e) {
            break;
          }
        }
      }, "apksim-wearable-pilot-broker");
      accept.setDaemon(true);
      accept.start();
    } catch (IOException e) {
      System.err.println("[wearable-pilot] failed to bind " + sockPath + ": " + e.getMessage());
    }
  }

  private void connectUnixBroker(Path sockPath) {
    running = true;
    Thread t = new Thread(() -> {
      int attempts = 0;
      while (running) {
        try {
          SocketChannel ch = SocketChannel.open(StandardProtocolFamily.UNIX);
          ch.connect(UnixDomainSocketAddress.of(sockPath));
          attempts = 0;
          PrintWriter pw = new PrintWriter(Channels.newOutputStream(ch), true, StandardCharsets.UTF_8);
          peerOut = pw;
          pw.println(helloLine());
          readLoop(ch, pw, false);
          peerOut = null;
          String removed = clientNodeIds.remove(pw);
          if (removed != null) connectedPeers.remove(removed);
        } catch (IOException ignored) {
          attempts++;
        }
        if (!running) return;
        try {
          Thread.sleep(attempts < 20 ? 100 : 500);
        } catch (InterruptedException ie) {
          return;
        }
      }
    }, "apksim-wearable-pilot-peer");
    t.setDaemon(true);
    t.start();
  }

  private void shutdown() {
    running = false;
    closeQuietly(brokerServer);
    if (ownedUnixSocket != null) {
      try {
        Files.deleteIfExists(ownedUnixSocket);
      } catch (IOException ignored) {
      }
    }
  }

  private String helloLine() {
    return "HELLO " + nodeId + " " + encode(nodeDisplayName.getBytes(StandardCharsets.UTF_8));
  }

  private void readLoop(SocketChannel ch, PrintWriter sender, boolean relay) {
    try (BufferedReader br =
        new BufferedReader(new InputStreamReader(Channels.newInputStream(ch), StandardCharsets.UTF_8))) {
      String line;
      while (running && (line = br.readLine()) != null) {
        if (relay) {
          for (PrintWriter client : brokerClients) {
            if (client != sender) client.println(line);
          }
        }
        handleWireLine(line, sender);
      }
    } catch (IOException ignored) {
    } finally {
      brokerClients.remove(sender);
      String removedId = clientNodeIds.remove(sender);
      if (removedId != null) {
        connectedPeers.remove(removedId);
        if (relay) {
          for (PrintWriter client : brokerClients) client.println("BYE " + removedId);
        }
      }
      closeQuietly(ch);
    }
  }

  private void handleWireLine(String line, PrintWriter sender) {
    String[] parts = line.split(" ", 4);
    if (parts.length < 2) return;
    switch (parts[0]) {
      case "HELLO" -> {
        if (parts.length < 3) return;
        String id = parts[1];
        String name = new String(Base64.getDecoder().decode(parts[2]), StandardCharsets.UTF_8);
        if (!id.equals(nodeId)) {
          connectedPeers.put(id, new PeerNode(id, name));
          if (sender != null) clientNodeIds.put(sender, id);
        }
      }
      case "BYE" -> connectedPeers.remove(parts[1]);
      case "MSG" -> {
        if (parts.length < 3) return;
        String path = parts[1];
        byte[] payload = Base64.getDecoder().decode(parts[2]);
        String source = sender != null ? clientNodeIds.getOrDefault(sender, "peer") : "peer";
        deliverMessageToListeners(nextRequestId.getAndIncrement(), path, payload, source);
      }
      default -> {}
    }
  }

  private boolean broadcastLine(String line) {
    boolean sent = false;
    PrintWriter out = peerOut;
    if (out != null) {
      out.println(line);
      sent = true;
    }
    for (PrintWriter client : brokerClients) {
      client.println(line);
      sent = true;
    }
    return sent;
  }

  private void deliverMessageToListeners(int requestId, String path, byte[] payload, String sourceNode) {
    for (IBinder listener : liveListeners) {
      Parcel data = Parcel.obtain();
      try {
        data.writeInterfaceToken(WEARABLE_LISTENER_DESCRIPTOR);
        data.writeInt(1); // MessageEventParcelable non-null
        int hdr = beginSafeParcel(data);
        writeIntField(data, 2, requestId);
        writeStringField(data, 3, path);
        writeByteArrayField(data, 4, payload == null ? new byte[0] : payload);
        writeStringField(data, 5, sourceNode);
        finishSafeParcel(data, hdr);
        listener.transact(LISTENER_ON_MESSAGE_RECEIVED, data, null, IBinder.FLAG_ONEWAY);
      } catch (RemoteException ignored) {
      } finally {
        data.recycle();
      }
    }
  }

  private final class WearableBinder extends Binder {
    WearableBinder() {
      attachInterface(null, DESCRIPTOR);
    }

    @Override
    protected boolean onTransact(int code, Parcel data, Parcel reply, int flags) throws RemoteException {
      if (code == INTERFACE_TRANSACTION) {
        reply.writeString(DESCRIPTOR);
        return true;
      }
      if (code == TX_GMS_GET_SERVICE) {
        data.enforceInterface(GMS_BROKER_DESCRIPTOR);
        IBinder callbacks = data.readStrongBinder();
        if (callbacks != null) {
          Parcel cbData = Parcel.obtain();
          Parcel cbReply = Parcel.obtain();
          try {
            cbData.writeInterfaceToken(GMS_CALLBACKS_DESCRIPTOR);
            cbData.writeInt(0); // ConnectionResult.SUCCESS
            cbData.writeStrongBinder(this);
            cbData.writeInt(0); // null Bundle
            callbacks.transact(IBinder.FIRST_CALL_TRANSACTION, cbData, cbReply, 0);
          } finally {
            cbData.recycle();
            cbReply.recycle();
          }
        }
        if (reply != null) reply.writeNoException();
        return true;
      }
      switch (code) {
        case TX_GET_LOCAL_NODE -> {
          data.enforceInterface(DESCRIPTOR);
          IBinder cb = data.readStrongBinder();
          if (cb != null) sendLocalNodeCallback(cb);
          if (reply != null) reply.writeNoException();
          return true;
        }
        case TX_GET_CONNECTED_NODES -> {
          data.enforceInterface(DESCRIPTOR);
          IBinder cb = data.readStrongBinder();
          if (cb != null) sendConnectedNodesCallback(cb);
          if (reply != null) reply.writeNoException();
          return true;
        }
        case TX_SEND_MESSAGE -> {
          data.enforceInterface(DESCRIPTOR);
          IBinder cb = data.readStrongBinder();
          String targetNode = data.readString();
          String path = data.readString();
          byte[] payload = data.createByteArray();
          int reqId = nextRequestId.getAndIncrement();
          boolean hasTarget = targetNode != null && connectedPeers.containsKey(targetNode);
          int status;
          if (!hasTarget) {
            status = STATUS_TARGET_NODE_NOT_CONNECTED;
          } else {
            boolean delivered = path != null
                && broadcastLine("MSG " + path + " " + encode(payload == null ? new byte[0] : payload));
            status = delivered ? 0 : STATUS_TARGET_NODE_NOT_CONNECTED;
          }
          if (cb != null) sendMessageCallback(cb, status, status == 0 ? reqId : -1);
          if (reply != null) reply.writeNoException();
          return true;
        }
        case TX_ADD_LISTENER -> {
          data.enforceInterface(DESCRIPTOR);
          IBinder cb = data.readStrongBinder();
          IBinder listener = readFirstBinderFromSafeParcel(data);
          if (listener != null && !liveListeners.contains(listener)) {
            liveListeners.add(listener);
          }
          if (cb != null) sendStatusCallback(cb, 0);
          if (reply != null) reply.writeNoException();
          return true;
        }
        case TX_REMOVE_LISTENER -> {
          data.enforceInterface(DESCRIPTOR);
          IBinder cb = data.readStrongBinder();
          IBinder listener = readFirstBinderFromSafeParcel(data);
          if (listener != null) liveListeners.remove(listener);
          if (cb != null) sendStatusCallback(cb, 0);
          if (reply != null) reply.writeNoException();
          return true;
        }
        default -> {
          return super.onTransact(code, data, reply, flags);
        }
      }
    }
  }

  private void sendLocalNodeCallback(IBinder cb) {
    Parcel p = Parcel.obtain();
    Parcel r = Parcel.obtain();
    try {
      p.writeInterfaceToken(WEARABLE_CALLBACKS_DESCRIPTOR);
      p.writeInt(1);
      int hdr = beginSafeParcel(p);
      writeIntField(p, 2, 0);
      writeParcelableField(p, 3, out -> writeNodeParcelable(out, nodeId, nodeDisplayName, 0, true));
      finishSafeParcel(p, hdr);
      cb.transact(CB_ON_GET_LOCAL_NODE, p, r, 0);
    } catch (RemoteException ignored) {
    } finally {
      p.recycle();
      r.recycle();
    }
  }

  private void sendConnectedNodesCallback(IBinder cb) {
    Parcel p = Parcel.obtain();
    Parcel r = Parcel.obtain();
    try {
      p.writeInterfaceToken(WEARABLE_CALLBACKS_DESCRIPTOR);
      p.writeInt(1);
      int hdr = beginSafeParcel(p);
      writeIntField(p, 2, 0);
      int listPos = beginField(p, 3);
      List<PeerNode> peers;
      synchronized (connectedPeers) {
        peers = new ArrayList<>(connectedPeers.values());
      }
      p.writeInt(peers.size());
      for (PeerNode peer : peers) {
        int itemPos = p.dataPosition();
        p.writeInt(0);
        int start = p.dataPosition();
        writeNodeParcelable(p, peer.id(), peer.displayName(), 1, true);
        int end = p.dataPosition();
        p.setDataPosition(itemPos);
        p.writeInt(end - start);
        p.setDataPosition(end);
      }
      finishField(p, listPos);
      finishSafeParcel(p, hdr);
      cb.transact(CB_ON_GET_CONNECTED_NODES, p, r, 0);
    } catch (RemoteException ignored) {
    } finally {
      p.recycle();
      r.recycle();
    }
  }

  private void sendMessageCallback(IBinder cb, int statusCode, int requestId) {
    Parcel p = Parcel.obtain();
    Parcel r = Parcel.obtain();
    try {
      p.writeInterfaceToken(WEARABLE_CALLBACKS_DESCRIPTOR);
      p.writeInt(1);
      int hdr = beginSafeParcel(p);
      writeIntField(p, 2, statusCode);
      writeIntField(p, 3, requestId);
      finishSafeParcel(p, hdr);
      cb.transact(CB_ON_SEND_MESSAGE, p, r, 0);
    } catch (RemoteException ignored) {
    } finally {
      p.recycle();
      r.recycle();
    }
  }

  private void sendStatusCallback(IBinder cb, int statusCode) {
    Parcel p = Parcel.obtain();
    Parcel r = Parcel.obtain();
    try {
      p.writeInterfaceToken(WEARABLE_CALLBACKS_DESCRIPTOR);
      p.writeInt(1);
      int hdr = beginSafeParcel(p);
      writeIntField(p, 1, statusCode);
      writeIntField(p, 1000, 1);
      finishSafeParcel(p, hdr);
      cb.transact(CB_ON_STATUS, p, r, 0);
    } catch (RemoteException ignored) {
    } finally {
      p.recycle();
      r.recycle();
    }
  }

  private static void writeNodeParcelable(Parcel p, String id, String name, int hop, boolean nearby) {
    int hdr = beginSafeParcel(p);
    writeStringField(p, 2, id);
    writeStringField(p, 3, name);
    writeIntField(p, 4, hop);
    writeBoolField(p, 5, nearby);
    finishSafeParcel(p, hdr);
  }

  private static IBinder readFirstBinderFromSafeParcel(Parcel data) {
    if (data.dataAvail() < 4 || data.readInt() == 0) return null;
    int header = data.readInt();
    if ((header & 0xFFFF) != SAFE_PARCEL_MAGIC) return null;
    int size = (header >>> 16) == 0xFFFF ? data.readInt() : (header >>> 16);
    int end = data.dataPosition() + size;
    while (data.dataPosition() < end) {
      int fieldHeader = data.readInt();
      int fieldId = fieldHeader & 0xFFFF;
      int fieldSize = (fieldHeader >>> 16) == 0xFFFF ? data.readInt() : (fieldHeader >>> 16);
      int next = data.dataPosition() + fieldSize;
      if (fieldId == 2) {
        return data.readStrongBinder();
      }
      data.setDataPosition(next);
    }
    return null;
  }

  private static int beginSafeParcel(Parcel p) {
    p.writeInt(0xFFFF0000 | SAFE_PARCEL_MAGIC);
    int pos = p.dataPosition();
    p.writeInt(0);
    return pos;
  }

  private static void finishSafeParcel(Parcel p, int pos) {
    int end = p.dataPosition();
    p.setDataPosition(pos);
    p.writeInt(end - pos - 4);
    p.setDataPosition(end);
  }

  private static int beginField(Parcel p, int fieldId) {
    p.writeInt(0xFFFF0000 | (fieldId & 0xFFFF));
    int pos = p.dataPosition();
    p.writeInt(0);
    return pos;
  }

  private static void finishField(Parcel p, int pos) {
    int end = p.dataPosition();
    p.setDataPosition(pos);
    p.writeInt(end - pos - 4);
    p.setDataPosition(end);
  }

  private static void writeIntField(Parcel p, int fieldId, int val) {
    p.writeInt((4 << 16) | (fieldId & 0xFFFF));
    p.writeInt(val);
  }

  private static void writeBoolField(Parcel p, int fieldId, boolean val) {
    p.writeInt((4 << 16) | (fieldId & 0xFFFF));
    p.writeInt(val ? 1 : 0);
  }

  private static void writeStringField(Parcel p, int fieldId, String val) {
    if (val == null) return;
    int pos = beginField(p, fieldId);
    p.writeString(val);
    finishField(p, pos);
  }

  private static void writeByteArrayField(Parcel p, int fieldId, byte[] val) {
    if (val == null) return;
    int pos = beginField(p, fieldId);
    p.writeByteArray(val);
    finishField(p, pos);
  }

  private static void writeParcelableField(Parcel p, int fieldId, java.util.function.Consumer<Parcel> writer) {
    int pos = beginField(p, fieldId);
    writer.accept(p);
    finishField(p, pos);
  }

  private static String encode(byte[] bytes) {
    return Base64.getEncoder().encodeToString(bytes);
  }

  private static void closeQuietly(Closeable c) {
    if (c != null) {
      try {
        c.close();
      } catch (IOException ignored) {
      }
    }
  }
}
