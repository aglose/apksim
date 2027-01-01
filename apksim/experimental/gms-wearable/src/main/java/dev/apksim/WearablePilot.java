package dev.apksim;

import static dev.apksim.SafeParcels.beginSafeParcel;
import static dev.apksim.SafeParcels.finishSafeParcel;
import static dev.apksim.SafeParcels.writeBoolField;
import static dev.apksim.SafeParcels.writeByteArrayField;
import static dev.apksim.SafeParcels.writeIntField;
import static dev.apksim.SafeParcels.writeListField;
import static dev.apksim.SafeParcels.writeLongField;
import static dev.apksim.SafeParcels.writeParcelableField;
import static dev.apksim.SafeParcels.writeStringField;

import android.app.Application;
import android.content.ComponentName;
import android.content.IntentFilter;
import android.content.pm.ApplicationInfo;
import android.content.pm.PackageInfo;
import android.content.pm.PackageManager;
import android.content.pm.ResolveInfo;
import android.content.pm.ServiceInfo;
import android.content.pm.Signature;
import android.os.Binder;
import android.net.Uri;
import android.os.IBinder;
import android.os.Parcel;
import android.os.ParcelFileDescriptor;
import android.os.RemoteException;
import android.os.UserHandle;
import java.io.BufferedReader;
import java.io.Closeable;
import java.io.IOException;
import java.io.InputStreamReader;
import java.io.OutputStream;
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
import java.util.concurrent.LinkedBlockingQueue;
import java.util.concurrent.RejectedExecutionException;
import java.util.concurrent.ScheduledThreadPoolExecutor;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.atomic.AtomicInteger;
import java.util.function.Consumer;
import org.robolectric.shadows.ShadowBinder;

/**
 * Opt-in GMS Wearable pilot for issue #1026 / #1054, built into
 * {@code work/experimental/gms-wearable.jar} (outside the default {@code work/apksim.jar}) and
 * loaded only when {@code --experimental-gms-wearable} is passed.
 *
 * <p>Backed by {@link ExternalBinders}. Serves unmodified
 * {@code com.google.android.gms:play-services-wearable} clients for {@code NodeClient},
 * {@code MessageClient} and, through {@link WearableData}, {@link WearableCapabilities} and
 * {@link WearableChannels}, {@code DataClient}, {@code CapabilityClient} and {@code ChannelClient}, and
 * {@code RemoteActivityHelper} through {@link WearableActivities}.
 * Messages are routed strictly to the requested {@code targetNode} (never broadcast to other
 * peers), and Unix domain socket listeners refuse to overwrite an existing socket path so parallel
 * CI runs stay isolated.
 */
public final class WearablePilot {
  private static final String GMS_PACKAGE = "com.google.android.gms";
  private static final String VENDING_PACKAGE = "com.android.vending";
  private static final long GMS_VERSION_CODE = 243635000L;
  private static final String COMPANION_PACKAGE = "com.google.android.apps.wear.companion";
  private static final String ACTION_BIND = "com.google.android.gms.wearable.BIND";
  private static final ComponentName COMPONENT =
      new ComponentName(GMS_PACKAGE, "com.google.android.gms.wearable.service.WearableService");

  private static final String DESCRIPTOR = "com.google.android.gms.wearable.internal.IWearableService";
  private static final String GMS_BROKER_DESCRIPTOR = "com.google.android.gms.common.internal.IGmsServiceBroker";
  private static final String GMS_CALLBACKS_DESCRIPTOR = "com.google.android.gms.common.internal.IGmsCallbacks";
  private static final String WEARABLE_CALLBACKS_DESCRIPTOR =
      "com.google.android.gms.wearable.internal.IWearableCallbacks";
  private static final String WEARABLE_LISTENER_DESCRIPTOR =
      "com.google.android.gms.wearable.internal.IWearableListener";

  // GMS IGmsServiceBroker / IWearableService transaction codes
  private static final int TX_GMS_GET_SERVICE = 46;
  /** IGmsCallbacks.onPostInitCompleteWithConnectionInfo */
  private static final int TX_GMS_CONNECTED = 3;
  private static final int TX_PUT_DATA = 6;
  private static final int TX_GET_DATA_ITEM = 7;
  private static final int TX_GET_ALL_DATA_ITEMS = 8;
  private static final int TX_SEND_MESSAGE = 12;
  private static final int TX_GET_FD_FOR_ASSET = 13;
  private static final int TX_GET_LOCAL_NODE = 14;
  private static final int TX_GET_CONNECTED_NODES = 15;
  private static final int TX_ADD_LISTENER = 16;
  private static final int TX_REMOVE_LISTENER = 17;
  private static final int TX_OPEN_CHANNEL = 31;
  private static final int TX_CLOSE_CHANNEL = 32;
  private static final int TX_CLOSE_CHANNEL_WITH_ERROR = 33;
  private static final int TX_GET_CHANNEL_INPUT = 34;
  private static final int TX_GET_CHANNEL_OUTPUT = 35;
  private static final int TX_CHANNEL_RECEIVE_FILE = 38;
  private static final int TX_CHANNEL_SEND_FILE = 39;
  private static final int TX_GET_DATA_ITEMS = 40;
  private static final int TX_DELETE_DATA_ITEMS = 41;
  private static final int TX_GET_CAPABILITY = 42;
  private static final int TX_GET_ALL_CAPABILITIES = 43;
  private static final int TX_ADD_LOCAL_CAPABILITY = 46;
  private static final int TX_REMOVE_LOCAL_CAPABILITY = 47;
  private static final int TX_SEND_REQUEST = 58;
  /** sendMessage with MessageOptions (a priority), which 20.x no longer has. */
  private static final int TX_SEND_MESSAGE_WITH_OPTIONS = 59;
  private static final int TX_GET_COMPANION_PACKAGE = 63;
  private static final int TX_GET_NODE_ID = 67;

  // GMS IWearableCallbacks transaction codes
  private static final int CB_ON_SEND_MESSAGE = 7;
  private static final int CB_ON_GET_LOCAL_NODE = 9;
  private static final int CB_ON_GET_CONNECTED_NODES = 10;
  private static final int CB_ON_STATUS = 11;
  private static final int CB_ON_GET_COMPANION_PACKAGE = 37;
  private static final int CB_ON_GET_NODE_ID = 39;

  // GMS IWearableListener transaction codes
  private static final int LISTENER_ON_MESSAGE_RECEIVED = 2;
  private static final int LISTENER_ON_PEER_CONNECTED = 3;
  private static final int LISTENER_ON_PEER_DISCONNECTED = 4;

  private static final List<String> FEATURES = List.of("wear3_oem_companion", "wear_get_node_id", "wearable_services");

  static final String ACTION_MESSAGE_RECEIVED = "com.google.android.gms.wearable.MESSAGE_RECEIVED";

  private static final int STATUS_INTERNAL_ERROR = 8;
  private static final int STATUS_DEVELOPER_ERROR = 10;
  private static final int STATUS_ERROR = 13;
  // WearableStatusCodes.TARGET_NODE_NOT_CONNECTED
  private static final int STATUS_TARGET_NODE_NOT_CONNECTED = 4000;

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

  /** The largest message: a longer one does not fit the binder call that carries it on a device. */
  private static final int MAX_MESSAGE_BYTES = 1_040_160;

  /** Whom the app's listeners see calling: a service checks that it is Play services. */
  private static final int GMS_UID = 10_900;
  private static final ShadowBinder.CallingIdentity GMS_IDENTITY = ShadowBinder.CallingIdentity.newBuilder()
      .setUid(GMS_UID).setPid(GMS_UID).setUserHandle(UserHandle.getUserHandleForUid(GMS_UID)).build();

  private record PeerNode(String id, String displayName) {}

  /** A listener the client added, the events it asked for, and the one channel it is for or null. */
  private record Listener(IBinder binder, List<IntentFilter> filters, String channel) {
    boolean accepts(String action, Uri uri, String ofChannel) {
      if (channel != null && !channel.equals(ofChannel)) return false;
      for (IntentFilter f : filters) if (f.match(action, null, uri.getScheme(), uri, null, "apksim") >= 0) return true;
      return false;
    }
  }

  /**
   * One connection's lines out, written by a thread of its own. Two nodes that each write a large item from the thread
   * that reads would otherwise wait for each other once the socket's buffers are full.
   */
  private static final class WireOut {
    private static final String END = "";
    private final LinkedBlockingQueue<String> lines = new LinkedBlockingQueue<>();
    private final Thread writer;
    private volatile boolean failed;
    private int unwritten;
    private boolean ended;

    WireOut(OutputStream out) {
      writer = new Thread(() -> {
        try {
          for (String line; (line = lines.take()) != END; ) {
            out.write((line + "\n").getBytes(StandardCharsets.UTF_8));
            written();
          }
        } catch (IOException | InterruptedException e) {
          failed = true;
        }
        ended();
      }, "apksim-wearable-pilot-writer");
      writer.setDaemon(true);
      writer.start();
    }

    void println(String line) {
      synchronized (this) {
        unwritten++;
      }
      lines.add(line);
    }

    private synchronized void written() {
      unwritten--;
      notifyAll();
    }

    private synchronized void ended() {
      ended = true;
      notifyAll();
    }

    /** Waits until at most {@code left} lines are still to be written, or none will be any more. */
    synchronized void awaitWritten(int left) throws InterruptedException {
      while (unwritten > left && !ended) wait();
    }

    boolean checkError() {
      return failed;
    }

    /** Ends the thread once it has written what is queued. */
    void end() {
      lines.add(END);
    }

    void awaitEnd(long millis) {
      end();
      try {
        writer.join(millis);
      } catch (InterruptedException e) {
        Thread.currentThread().interrupt();
      }
    }
  }

  private final String nodeId;
  private final String nodeDisplayName;
  private final AtomicInteger nextRequestId = new AtomicInteger(1);
  private final CopyOnWriteArrayList<Listener> liveListeners = new CopyOnWriteArrayList<>();
  private final Map<String, PeerNode> connectedPeers = Collections.synchronizedMap(new LinkedHashMap<>());
  private final CopyOnWriteArrayList<WireOut> brokerClients = new CopyOnWriteArrayList<>();
  private final Map<WireOut, String> clientNodeIds = Collections.synchronizedMap(new LinkedHashMap<>());
  private final Map<String, WireOut> nodeWriters = Collections.synchronizedMap(new LinkedHashMap<>());
  private volatile WireOut peerOut;
  private volatile ServerSocketChannel brokerServer;
  private final CopyOnWriteArrayList<SocketChannel> openChannels = new CopyOnWriteArrayList<>();
  private volatile Path ownedUnixSocket;
  private volatile boolean running;
  private final java.util.concurrent.atomic.AtomicBoolean shutdownDone =
      new java.util.concurrent.atomic.AtomicBoolean();
  private final IBinder broker = new BrokerBinder();
  private final IBinder service = new WearableBinder();
  /** The process has one. */
  private static volatile WearablePilot current;

  /** Events reach the app's listeners one at a time, in the order they happened. */
  private final ScheduledThreadPoolExecutor delivery = new ScheduledThreadPoolExecutor(1, r -> {
    Thread t = new Thread(r, "apksim-wearable-pilot-delivery");
    t.setDaemon(true);
    return t;
  });
  private final WearableData data;
  private final WearableCapabilities capabilities;
  private final WearableChannels channels = new WearableChannels(this);
  private final WearableServices services = new WearableServices(this);
  private final WearableRequests requests = new WearableRequests(this);
  private final WearableActivities activities = new WearableActivities(this);
  private final boolean watch;

  private WearablePilot(Application app, String nodeId, String nodeDisplayName) {
    this.nodeId = nodeId;
    this.nodeDisplayName = nodeDisplayName;
    services.of(app);
    this.data = new WearableData(this, app.getClassLoader());
    this.capabilities = new WearableCapabilities(this, app);
    this.watch = app.getPackageManager().hasSystemFeature(PackageManager.FEATURE_WATCH);
  }

  /**
   * Registers the service. Called before the app's content providers and {@code Application.onCreate} (as Play services
   * is there before any app on a device), once per launch and, under {@code --instrument}, before every test. A run's
   * tests share one service, as they do on a device: the client in the app keeps its connection from test to test.
   */
  public static void install(Application app) {
    WearablePilot pilot = current;
    boolean first = pilot == null;
    if (first) current = pilot = create(app);
    WearablePilot installed = pilot;
    if (!first) pilot.onDeliveryThread(() -> installed.services.of(app));
    pilot.activities.of(app);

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
    ExternalBinders.registerLasting(
        COMPONENT,
        intent -> ACTION_BIND.equals(intent.getAction()) || COMPONENT.equals(intent.getComponent()),
        intent -> installed.broker);

    if (first) {
      Standby.onHalt(pilot::shutdown);
      Runtime.getRuntime().addShutdownHook(new Thread(pilot::shutdown, "apksim-wearable-pilot-shutdown"));
    }
  }

  /** The service, listening for its peers or looking for them as {@code apksim.experimental.wearablePeer} says. */
  private static WearablePilot create(Application app) {
    String peerSpec = System.getProperty("apksim.experimental.wearablePeer", "").trim();
    boolean isListen = peerSpec.startsWith("listen:");
    boolean isConnect = peerSpec.startsWith("connect:");
    String defaultId = isListen ? "phone-1" : (isConnect ? "watch-1" : "local-1");
    String id = System.getProperty("apksim.experimental.wearableNodeId", defaultId);
    if (id == null || id.isBlank() || id.chars().anyMatch(Character::isWhitespace)) {
      throw new IllegalArgumentException(
          "apksim.experimental.wearableNodeId must be non-empty and contain no whitespace: " + id);
    }
    WearablePilot pilot = new WearablePilot(app, id, id);
    if (isListen) {
      pilot.startUnixBroker(Path.of(peerSpec.substring("listen:".length())));
    } else if (isConnect) {
      pilot.connectUnixBroker(Path.of(peerSpec.substring("connect:".length())));
    }
    return pilot;
  }

  private static PackageInfo syntheticPackage(String pkg, long versionCode, String versionName, String certB64) {
    PackageInfo pi = new PackageInfo();
    pi.packageName = pkg;
    pi.versionName = versionName;
    pi.setLongVersionCode(versionCode);
    pi.signatures = new Signature[] {new Signature(Base64.getDecoder().decode(certB64))};
    ApplicationInfo ai = new ApplicationInfo();
    ai.packageName = pkg;
    ai.uid = GMS_UID;
    ai.enabled = true;
    ai.flags = ApplicationInfo.FLAG_INSTALLED | ApplicationInfo.FLAG_SYSTEM;
    pi.applicationInfo = ai;
    return pi;
  }

  private void startUnixBroker(Path sockPath) {
    running = true;
    try {
      if (sockPath.getParent() != null) Files.createDirectories(sockPath.getParent());
      if (Files.exists(sockPath)) {
        System.err.println(
            "[wearable-pilot] socket already exists: " + sockPath
                + " (refusing to overwrite; pass a unique per-run socket path)");
        return;
      }
      ServerSocketChannel ssc = ServerSocketChannel.open(StandardProtocolFamily.UNIX);
      try {
        ssc.bind(UnixDomainSocketAddress.of(sockPath));
      } catch (IOException e) {
        closeQuietly(ssc);
        System.err.println("[wearable-pilot] failed to bind " + sockPath + ": " + e.getMessage());
        return;
      }
      brokerServer = ssc;
      ownedUnixSocket = sockPath;
      Thread accept = new Thread(() -> {
        while (running && ssc.isOpen()) {
          try {
            SocketChannel ch = ssc.accept();
            WireOut pw = new WireOut(Channels.newOutputStream(ch));
            brokerClients.add(pw);
            pw.println(helloLine(nodeId, nodeDisplayName));
            List<PeerNode> existing;
            synchronized (connectedPeers) {
              existing = new ArrayList<>(connectedPeers.values());
            }
            for (PeerNode peer : existing) {
              pw.println(helloLine(peer.id(), peer.displayName()));
            }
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
      System.err.println("[wearable-pilot] failed to prepare socket dir for " + sockPath + ": " + e.getMessage());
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
          WireOut pw = new WireOut(Channels.newOutputStream(ch));
          peerOut = pw;
          pw.println(helloLine(nodeId, nodeDisplayName));
          readLoop(ch, pw, false);
          peerOut = null;
          clientNodeIds.remove(pw);
          // Broker disconnected: drop the broker and any peers relayed through it.
          for (String id : peerIds()) disconnected(id);
          nodeWriters.clear();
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
    if (!shutdownDone.compareAndSet(false, true)) return;
    running = false;
    closeQuietly(brokerServer);
    // What the app sent just before the exit still goes out.
    for (WireOut out : brokerClients) out.awaitEnd(200);
    WireOut out = peerOut;
    if (out != null) out.awaitEnd(200);
    for (SocketChannel ch : openChannels) closeQuietly(ch);
    delivery.shutdownNow();
    if (ownedUnixSocket != null) {
      try {
        Files.deleteIfExists(ownedUnixSocket);
      } catch (IOException ignored) {
      }
    }
  }

  private static String helloLine(String id, String displayName) {
    return "HELLO " + id + " " + encode(displayName.getBytes(StandardCharsets.UTF_8));
  }

  private void readLoop(SocketChannel ch, WireOut sender, boolean relay) {
    openChannels.add(ch);
    if (!running) closeQuietly(ch);  // shut down while connecting
    try (BufferedReader br =
        new BufferedReader(new InputStreamReader(Channels.newInputStream(ch), StandardCharsets.UTF_8))) {
      String line;
      while (running && (line = br.readLine()) != null) {
        boolean accepted = handleWireLine(line, sender, relay);
        if (accepted && relay && (line.startsWith("HELLO ") || line.startsWith("BYE "))) {
          for (WireOut client : brokerClients) {
            if (client != sender) client.println(line);
          }
        }
      }
    } catch (IOException ignored) {
    } finally {
      brokerClients.remove(sender);
      sender.end();
      String removedId = clientNodeIds.remove(sender);
      if (removedId != null) {
        nodeWriters.remove(removedId, sender);
        disconnected(removedId);
        if (relay) {
          for (WireOut client : brokerClients) client.println("BYE " + removedId);
        }
      }
      closeQuietly(ch);
      openChannels.remove(ch);
    }
  }

  private boolean handleWireLine(String line, WireOut sender, boolean relay) {
    String[] parts = line.split(" ", 5);
    if (parts.length < 2) return false;
    switch (parts[0]) {
      case "HELLO" -> {
        if (parts.length < 3) return false;
        String id = parts[1];
        if (id.isEmpty()) return false;
        if (id.equals(nodeId)) {
          if (relay) {
            System.err.println("[wearable-pilot] ignoring duplicate node id matching broker: " + id);
          }
          return false;
        }
        if (relay && sender != null) {
          WireOut existing = nodeWriters.get(id);
          if (existing != null && existing != sender) {
            System.err.println("[wearable-pilot] ignoring duplicate node id: " + id);
            return false;
          }
        }
        String name;
        try {
          name = new String(Base64.getDecoder().decode(parts[2]), StandardCharsets.UTF_8);
        } catch (IllegalArgumentException ignored) {
          return false;
        }
        boolean added = connectedPeers.put(id, new PeerNode(id, name)) == null;
        if (sender != null) {
          clientNodeIds.put(sender, id);
          nodeWriters.put(id, sender);
        }
        if (added) {
          nodeChanged(id, LISTENER_ON_PEER_CONNECTED);
          capabilities.peerConnected(id);
          data.peerConnected(id);
        }
        return true;
      }
      case "BYE" -> {
        if (relay) return false;  // the listening instance's to say
        String id = parts[1];
        disconnected(id);
        nodeWriters.remove(id);
        return true;
      }
      case "MSG", "REQ", "RSP", "PUT", "DEL", "OWN", "CAP", "CHAN", "ACT", "OPENED" -> {
        // KIND <targetNode> <sourceNode> <fields>...
        if (parts.length < 4) return false;
        // A connection speaks for its own node only: one turned away for its id would else change that node's items.
        if (relay && !parts[2].equals(clientNodeIds.get(sender))) return false;
        String targetNode = parts[1];
        if (targetNode.equals(nodeId)) {
          try {
            switch (parts[0]) {
              case "MSG" -> receiveMessage(parts);
              case "REQ", "RSP" -> requests.received(line.split(" ", -1));
              case "CHAN" -> channels.received(line.split(" ", -1));
              case "CAP" -> capabilities.received(parts);
              case "ACT", "OPENED" -> activities.received(line.split(" ", -1));
              default -> data.received(line.split(" ", -1));
            }
          } catch (IllegalArgumentException | IndexOutOfBoundsException e) {
            System.err.println("[wearable-pilot] unreadable " + parts[0] + " from " + parts[2] + ": " + e);
            return false;
          }
        } else if (relay) {
          WireOut dst = nodeWriters.get(targetNode);
          if (dst != null && dst != sender) {
            dst.println(line);
          }
        }
        return true;
      }
      default -> {
        return false;
      }
    }
  }

  private void disconnected(String id) {
    if (connectedPeers.remove(id) == null) return;
    capabilities.peerDisconnected(id);
    channels.peerDisconnected(id);
    activities.peerDisconnected(id);
    nodeChanged(id, LISTENER_ON_PEER_DISCONNECTED);
  }

  private void nodeChanged(String id, int code) {
    onDeliveryThread(() -> {
      for (ComponentName service : services.ofNodes()) {
        services.call(service, binder -> callListener(binder, "node " + id, code, p -> {
          p.writeInt(1);
          writeNode(p, id);
        }));
      }
    });
  }

  /** MSG <targetNode> <sourceNode> <base64Path> <base64Payload> */
  private void receiveMessage(String[] parts) {
    String path = new String(Base64.getDecoder().decode(parts[3]), StandardCharsets.UTF_8);
    byte[] payload = Base64.getDecoder().decode(parts[4]);
    deliverMessage(nextRequestId.getAndIncrement(), path, payload, parts[2]);
  }

  String nodeId() {
    return nodeId;
  }

  List<String> peerIds() {
    synchronized (connectedPeers) {
      return new ArrayList<>(connectedPeers.keySet());
    }
  }

  static Uri uri(String node, String path) {
    return new Uri.Builder().scheme("wear").authority(node).path(path).build();
  }

  /** Routes a wire message strictly to {@code targetNode}; never broadcasts to unrelated peers. */
  boolean sendToNode(String targetNode, String wireLine) {
    if (brokerServer != null) {
      WireOut dst = nodeWriters.get(targetNode);
      if (dst == null) return false;
      dst.println(wireLine);
      return !dst.checkError();
    }
    WireOut out = peerOut;
    if (out == null) return false;
    out.println(wireLine);
    return !out.checkError();
  }

  /** Waits until at most {@code left} lines to {@code node} are still to be written to the socket. */
  void awaitSent(String node, int left) {
    WireOut out = brokerServer != null ? nodeWriters.get(node) : peerOut;
    try {
      if (out != null) out.awaitWritten(left);
    } catch (InterruptedException e) {
      Thread.currentThread().interrupt();
    }
  }

  private void deliverMessage(int requestId, String path, byte[] payload, String sourceNode) {
    deliver(ACTION_MESSAGE_RECEIVED, uri(sourceNode, path), LISTENER_ON_MESSAGE_RECEIVED,
        p -> writeMessage(p, requestId, path, payload, sourceNode));
  }

  /** A MessageEventParcelable argument. */
  static void writeMessage(Parcel p, int requestId, String path, byte[] payload, String sourceNode) {
    p.writeInt(1);
    int hdr = beginSafeParcel(p);
    writeIntField(p, 2, requestId);
    writeStringField(p, 3, path);
    writeByteArrayField(p, 4, payload);
    writeStringField(p, 5, sourceNode);
    finishSafeParcel(p, hdr);
  }

  /** Calls {@code code} on every listener and service that asked for {@code action} at {@code uri}, on the delivery thread. */
  void deliver(String action, Uri uri, int code, Consumer<Parcel> arguments) {
    deliver(action, uri, null, code, arguments);
  }

  /** {@link #deliver}, for an event of the channel with this token. */
  void deliver(String action, Uri uri, String channel, int code, Consumer<Parcel> arguments) {
    onDeliveryThread(() -> {
      String event = action + " " + uri;
      for (IBinder listener : listeners(action, uri, channel)) callListener(listener, event, code, arguments);
      for (ComponentName service : services.matching(action, uri)) {
        services.call(service, binder -> callListener(binder, event, code, arguments));
      }
    });
  }

  List<IBinder> listeners(String action, Uri uri, String channel) {
    List<IBinder> found = new ArrayList<>();
    for (Listener listener : liveListeners) if (listener.accepts(action, uri, channel)) found.add(listener.binder());
    return found;
  }

  /** One call of IWearableListener, made as Play services. */
  void callListener(IBinder listener, String event, int code, Consumer<Parcel> arguments) {
    Parcel p = Parcel.obtain();
    ShadowBinder.CallingIdentity before = ShadowBinder.setCallingIdentityForCurrentThread(GMS_IDENTITY);
    try {
      p.writeInterfaceToken(WEARABLE_LISTENER_DESCRIPTOR);
      arguments.accept(p);
      listener.transact(code, p, null, IBinder.FLAG_ONEWAY);
    } catch (Throwable e) {
      System.err.println("[wearable-pilot] " + event + " not delivered: " + e);
    } finally {
      ShadowBinder.setCallingIdentityForCurrentThread(before);
      p.recycle();
    }
  }

  void onDeliveryThread(Runnable work) {
    later(0, work);
  }

  void later(long millis, Runnable work) {
    if (!running()) return;
    try {
      delivery.schedule(() -> {
        try {
          work.run();
        } catch (Throwable e) {
          System.err.println("[wearable-pilot] event lost: " + e);
        }
      }, millis, TimeUnit.MILLISECONDS);
    } catch (RejectedExecutionException shutDown) {
      // the process is ending
    }
  }

  WearableServices services() {
    return services;
  }

  WearableRequests requests() {
    return requests;
  }

  int nextRequestId() {
    return nextRequestId.getAndIncrement();
  }

  private boolean running() {
    return !shutdownDone.get();
  }

  /** Answers a client's call: {@code code} of IWearableCallbacks with a response of {@code fields}. */
  void callback(IBinder cb, int code, Consumer<Parcel> fields) {
    if (cb == null) return;
    Parcel p = Parcel.obtain();
    Parcel r = Parcel.obtain();
    try {
      p.writeInterfaceToken(WEARABLE_CALLBACKS_DESCRIPTOR);
      p.writeInt(1);
      if (code == WearableData.CB_ON_DATA_ITEMS) {
        fields.accept(p);  // a DataHolder, not a response with one
      } else {
        int hdr = beginSafeParcel(p);
        fields.accept(p);
        finishSafeParcel(p, hdr);
      }
      cb.transact(code, p, r, 0);
    } catch (RemoteException ignored) {
    } finally {
      p.recycle();
      r.recycle();
    }
  }

  /** What binding answers: every Play services API's broker, which hands over the service itself. */
  private final class BrokerBinder extends Binder {
    BrokerBinder() {
      attachInterface(null, GMS_BROKER_DESCRIPTOR);
    }

    @Override
    protected boolean onTransact(int code, Parcel data, Parcel reply, int flags) throws RemoteException {
      if (code != TX_GMS_GET_SERVICE) return super.onTransact(code, data, reply, flags);
      data.enforceInterface(GMS_BROKER_DESCRIPTOR);
      IBinder callbacks = data.readStrongBinder();
      if (callbacks != null) {
        Parcel cbData = Parcel.obtain();
        Parcel cbReply = Parcel.obtain();
        try {
          cbData.writeInterfaceToken(GMS_CALLBACKS_DESCRIPTOR);
          cbData.writeInt(0); // ConnectionResult.SUCCESS
          cbData.writeStrongBinder(service);
          cbData.writeInt(1);
          writeConnectionInfo(cbData);
          callbacks.transact(TX_GMS_CONNECTED, cbData, cbReply, 0);
        } finally {
          cbData.recycle();
          cbReply.recycle();
        }
      }
      if (reply != null) reply.writeNoException();
      return true;
    }
  }

  /** ConnectionInfo, for its list of features: a call that needs one not listed is not made (in 20.x every message). */
  private static void writeConnectionInfo(Parcel p) {
    int hdr = beginSafeParcel(p);
    writeListField(p, 2, FEATURES, (out, name) -> {
      int feature = beginSafeParcel(out);
      writeStringField(out, 1, name);
      writeIntField(out, 2, 1);  // the version, as an int and a long
      writeLongField(out, 3, 1);
      finishSafeParcel(out, feature);
    });
    finishSafeParcel(p, hdr);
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
        case TX_SEND_MESSAGE, TX_SEND_MESSAGE_WITH_OPTIONS -> {
          data.enforceInterface(DESCRIPTOR);
          IBinder cb = data.readStrongBinder();
          String targetNode = data.readString();
          String path = data.readString();
          byte[] payload = data.createByteArray();
          int reqId = nextRequestId();
          int status = sendMessage(targetNode, path, payload == null ? new byte[0] : payload, reqId);
          if (cb != null) sendMessageCallback(cb, status, status == 0 ? reqId : -1);
          if (reply != null) reply.writeNoException();
          return true;
        }
        case TX_ADD_LISTENER -> {
          data.enforceInterface(DESCRIPTOR);
          IBinder cb = data.readStrongBinder();
          SafeParcels.Fields request = SafeParcels.readArgument(data);
          IBinder listener = request == null ? null : request.binder(2);
          if (listener != null && liveListeners.stream().noneMatch(l -> l.binder().equals(listener))) {
            liveListeners.add(new Listener(listener, request.list(3, IntentFilter.CREATOR), request.string(4)));
          }
          if (cb != null) sendStatusCallback(cb, 0);
          if (reply != null) reply.writeNoException();
          return true;
        }
        case TX_REMOVE_LISTENER -> {
          data.enforceInterface(DESCRIPTOR);
          IBinder cb = data.readStrongBinder();
          SafeParcels.Fields request = SafeParcels.readArgument(data);
          IBinder listener = request == null ? null : request.binder(2);
          if (listener != null) liveListeners.removeIf(l -> l.binder().equals(listener));
          if (cb != null) sendStatusCallback(cb, 0);
          if (reply != null) reply.writeNoException();
          return true;
        }
        case TX_PUT_DATA, TX_GET_DATA_ITEM, TX_GET_ALL_DATA_ITEMS, TX_GET_DATA_ITEMS, TX_DELETE_DATA_ITEMS,
            TX_GET_FD_FOR_ASSET, TX_GET_CAPABILITY, TX_GET_ALL_CAPABILITIES, TX_ADD_LOCAL_CAPABILITY,
            TX_REMOVE_LOCAL_CAPABILITY, TX_GET_COMPANION_PACKAGE, TX_GET_NODE_ID, TX_SEND_REQUEST,
            TX_OPEN_CHANNEL, TX_CLOSE_CHANNEL, TX_CLOSE_CHANNEL_WITH_ERROR,
            TX_GET_CHANNEL_INPUT, TX_GET_CHANNEL_OUTPUT, TX_CHANNEL_RECEIVE_FILE, TX_CHANNEL_SEND_FILE -> {
          data.enforceInterface(DESCRIPTOR);
          IBinder cb = data.readStrongBinder();
          try {
            call(code, cb, data);
          } catch (IOException e) {
            throw new IllegalStateException("wearable call " + code, e);
          }
          if (reply != null) reply.writeNoException();
          return true;
        }
        default -> {
          if (code >= FIRST_CALL_TRANSACTION && code <= LAST_CALL_TRANSACTION) {
            System.err.println("[wearable-pilot] no answer to call " + code + " of the client: its task never ends");
          }
          return super.onTransact(code, data, reply, flags);
        }
      }
    }
  }

  private int sendMessage(String target, String path, byte[] payload, int requestId) {
    if (path == null || target == null) return STATUS_TARGET_NODE_NOT_CONNECTED;
    if (payload.length > MAX_MESSAGE_BYTES) return STATUS_INTERNAL_ERROR;
    if (target.equals(nodeId)) {
      deliverMessage(requestId, path, payload, nodeId);
      return 0;
    }
    boolean sent = connectedPeers.containsKey(target)
        && sendToNode(target, "MSG " + target + " " + nodeId + " " + text(path) + " " + encode(payload));
    return sent ? 0 : STATUS_TARGET_NODE_NOT_CONNECTED;
  }

  private void call(int code, IBinder cb, Parcel args) throws IOException {
    switch (code) {
      case TX_PUT_DATA -> data.put(cb, SafeParcels.readArgument(args));
      case TX_GET_DATA_ITEM -> data.get(cb, readUri(args));
      case TX_GET_ALL_DATA_ITEMS -> data.list(cb, null, 0);
      case TX_GET_DATA_ITEMS -> data.list(cb, readUri(args), args.readInt());
      case TX_DELETE_DATA_ITEMS -> data.delete(cb, readUri(args), args.readInt());
      case TX_GET_FD_FOR_ASSET -> {
        SafeParcels.Fields asset = SafeParcels.readArgument(args);
        data.assetFd(cb, asset == null ? null : asset.string(3));
      }
      case TX_SEND_REQUEST -> {
        String target = args.readString();
        String path = args.readString();
        byte[] payload = args.createByteArray();
        requests.send(cb, target, path, payload == null ? new byte[0] : payload);
      }
      case TX_OPEN_CHANNEL -> channels.open(cb, args.readString(), args.readString());
      case TX_CLOSE_CHANNEL -> channels.close(cb, args.readString(), null);
      case TX_CLOSE_CHANNEL_WITH_ERROR -> channels.close(cb, args.readString(), args.readInt());
      case TX_GET_CHANNEL_INPUT -> channels.inputStream(cb, args.readStrongBinder(), args.readString());
      case TX_GET_CHANNEL_OUTPUT -> channels.outputStream(cb, args.readStrongBinder(), args.readString());
      case TX_CHANNEL_RECEIVE_FILE -> channels.receiveFile(cb, args.readString(), readFile(args));
      case TX_CHANNEL_SEND_FILE ->
          channels.sendFile(cb, args.readString(), readFile(args), args.readLong(), args.readLong());
      case TX_GET_CAPABILITY -> capabilities.get(cb, args.readString());
      case TX_GET_ALL_CAPABILITIES -> capabilities.getAll(cb);
      case TX_ADD_LOCAL_CAPABILITY -> capabilities.add(cb, args.readString());
      case TX_REMOVE_LOCAL_CAPABILITY -> capabilities.remove(cb, args.readString());
      case TX_GET_COMPANION_PACKAGE -> {
        // A watch's Play services refuses; a phone names the app that manages the watch.
        boolean known = !watch && connectedPeers.containsKey(args.readString());
        callback(cb, CB_ON_GET_COMPANION_PACKAGE, p -> {
          writeIntField(p, 2, known ? 0 : STATUS_DEVELOPER_ERROR);
          if (known) writeStringField(p, 3, COMPANION_PACKAGE);
        });
      }
      // By Bluetooth address, which no node here has.
      case TX_GET_NODE_ID -> callback(cb, CB_ON_GET_NODE_ID, p -> writeIntField(p, 2, STATUS_ERROR));
      default -> throw new IllegalArgumentException("" + code);
    }
  }

  private static Uri readUri(Parcel args) {
    return args.readInt() == 0 ? null : Uri.CREATOR.createFromParcel(args);
  }

  private static ParcelFileDescriptor readFile(Parcel args) {
    return args.readInt() == 0 ? null : ParcelFileDescriptor.CREATOR.createFromParcel(args);
  }

  private void sendLocalNodeCallback(IBinder cb) {
    callback(cb, CB_ON_GET_LOCAL_NODE, p -> {
      writeIntField(p, 2, 0);
      writeParcelableField(p, 3, out -> writeNode(out, nodeId));
    });
  }

  private void sendConnectedNodesCallback(IBinder cb) {
    List<String> peers = peerIds();
    callback(cb, CB_ON_GET_CONNECTED_NODES, p -> {
      writeIntField(p, 2, 0);
      writeListField(p, 3, peers, this::writeNode);
    });
  }

  private void sendMessageCallback(IBinder cb, int statusCode, int requestId) {
    callback(cb, CB_ON_SEND_MESSAGE, p -> {
      writeIntField(p, 2, statusCode);
      writeIntField(p, 3, requestId);
    });
  }

  private void sendStatusCallback(IBinder cb, int statusCode) {
    callback(cb, CB_ON_STATUS, p -> {
      writeIntField(p, 1, statusCode);
      writeIntField(p, 1000, 1);
    });
  }

  /** NodeParcelable: this node, or a peer (one that has just left by its id alone). */
  void writeNode(Parcel p, String id) {
    boolean here = id.equals(nodeId);
    PeerNode peer = connectedPeers.get(id);
    int hdr = beginSafeParcel(p);
    writeStringField(p, 2, id);
    writeStringField(p, 3, here ? nodeDisplayName : peer == null ? id : peer.displayName());
    writeIntField(p, 4, here ? 0 : 1);
    writeBoolField(p, 5, true);
    finishSafeParcel(p, hdr);
  }

  static String text(String s) {
    return encode(s.getBytes(StandardCharsets.UTF_8));
  }

  static String untext(String s) {
    return new String(Base64.getDecoder().decode(s), StandardCharsets.UTF_8);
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
