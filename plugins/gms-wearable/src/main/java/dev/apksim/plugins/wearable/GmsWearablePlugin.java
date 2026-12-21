package dev.apksim.plugins.wearable;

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
import android.os.Bundle;
import android.os.IBinder;
import android.os.OutcomeReceiver;
import android.os.Parcel;
import android.os.RemoteException;
import com.google.wear.services.remoteinteractions.RemoteInteractionsManager;
import dev.apksim.plugin.ApksimPlugin;
import dev.apksim.plugin.PluginContext;
import java.io.BufferedReader;
import java.io.IOException;
import java.io.InputStreamReader;
import java.io.PrintWriter;
import java.net.InetAddress;
import java.net.InetSocketAddress;
import java.net.SocketAddress;
import java.net.StandardProtocolFamily;
import java.net.UnixDomainSocketAddress;
import java.nio.channels.Channels;
import java.nio.channels.ServerSocketChannel;
import java.nio.channels.SocketChannel;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.security.MessageDigest;
import java.util.Base64;
import java.util.Collections;
import java.util.LinkedHashMap;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.concurrent.CopyOnWriteArrayList;
import java.util.concurrent.Executor;
import java.util.concurrent.atomic.AtomicInteger;

/**
 * Opt-in GMS Wearable Data Layer plugin ({@code --plugin gms-wearable}).
 *
 * <p>Implements real GMS {@code IGmsServiceBroker.getService} (tx 46) → {@code IWearableService}
 * SafeParcelable Binder IPC ({@code NodeClient}, {@code MessageClient}, {@code DataClient},
 * {@code CapabilityClient}, live {@code IWearableListener} callbacks, and
 * {@code WearableListenerService} delivery), integrates with {@link RemoteInteractionsManager},
 * and bridges paired phone and watch JVMs over a loopback TCP broker.
 */
public final class GmsWearablePlugin implements ApksimPlugin {
  public static final String GMS_PACKAGE = "com.google.android.gms";
  public static final String ACTION_BIND = "com.google.android.gms.wearable.BIND";
  public static final String ACTION_MESSAGE_RECEIVED = "com.google.android.gms.wearable.MESSAGE_RECEIVED";
  public static final String ACTION_DATA_CHANGED = "com.google.android.gms.wearable.DATA_CHANGED";
  public static final String ACTION_CAPABILITY_CHANGED = "com.google.android.gms.wearable.CAPABILITY_CHANGED";

  public static final String DESCRIPTOR = "com.google.android.gms.wearable.internal.IWearableService";
  private static final String GMS_BROKER_DESCRIPTOR = "com.google.android.gms.common.internal.IGmsServiceBroker";
  private static final String GMS_CALLBACKS_DESCRIPTOR = "com.google.android.gms.common.internal.IGmsCallbacks";
  private static final String WEARABLE_CALLBACKS_DESCRIPTOR = "com.google.android.gms.wearable.internal.IWearableCallbacks";
  private static final String WEARABLE_LISTENER_DESCRIPTOR = "com.google.android.gms.wearable.internal.IWearableListener";

  public static final ComponentName COMPONENT =
      new ComponentName(GMS_PACKAGE, GMS_PACKAGE + ".wearable.service.WearableService");

  // Real GMS IWearableService transaction codes
  private static final int TX_GMS_GET_SERVICE = 46;
  private static final int GMS_TX_PUT_DATA_ITEM = 6;
  private static final int GMS_TX_SEND_MESSAGE = 12;
  private static final int GMS_TX_GET_LOCAL_NODE = 14;
  private static final int GMS_TX_GET_CONNECTED_NODES = 15;
  private static final int GMS_TX_ADD_LISTENER = 16;
  private static final int GMS_TX_REMOVE_LISTENER = 17;

  // Real GMS IWearableCallbacks transaction codes
  private static final int CB_ON_PUT_DATA_ITEM = 6;
  private static final int CB_ON_SEND_MESSAGE = 7;
  private static final int CB_ON_GET_LOCAL_NODE = 9;
  private static final int CB_ON_GET_CONNECTED_NODES = 10;
  private static final int CB_ON_STATUS = 11;

  // Real GMS IWearableListener transaction codes
  private static final int LISTENER_ON_MESSAGE_RECEIVED = 2;

  private static final int SAFE_PARCEL_MAGIC = 0x4f45;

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

  private PluginContext ctx;
  private String nodeId;
  private String nodeDisplayName;
  private String peerNodeId;
  private String peerDisplayName;
  private final Map<String, byte[]> dataItems = Collections.synchronizedMap(new LinkedHashMap<>());
  private final Set<String> capabilities = Collections.synchronizedSet(new LinkedHashSet<>());
  private final List<String> receivedMessages = new CopyOnWriteArrayList<>();
  private final List<IBinder> liveListeners = new CopyOnWriteArrayList<>();
  private final AtomicInteger nextRequestId = new AtomicInteger(1);

  private record PeerNode(String id, String displayName) {}

  private volatile ServerSocketChannel brokerServer;
  private volatile Path ownedUnixSocket;
  private volatile String brokerEndpointDesc = "none";
  private final List<PrintWriter> brokerClients = new CopyOnWriteArrayList<>();
  private final Map<String, PeerNode> connectedPeers = Collections.synchronizedMap(new LinkedHashMap<>());
  private final Map<PrintWriter, String> clientNodeIds = new java.util.concurrent.ConcurrentHashMap<>();
  private final java.util.ArrayDeque<String> heldFrames = new java.util.ArrayDeque<>();
  private int heldBytes;
  private int maxHeldBytes = DEFAULT_MAX_HELD_BYTES;
  private volatile SocketChannel peerChannel;
  private volatile PrintWriter peerOut;
  private volatile boolean running;

  public static final int DEFAULT_TCP_PORT = 17420;
  public static final int DEFAULT_MAX_HELD_BYTES = 1024 * 1024;

  @Override
  public String id() {
    return "gms-wearable";
  }

  @Override
  public void onInstall(PluginContext ctx) throws Exception {
    this.ctx = ctx;
    String role = ctx.options().getOrDefault("role", ctx.deviceRole());
    this.nodeId = ctx.options().getOrDefault("nodeId", role + "-node");
    this.nodeDisplayName = ctx.options().getOrDefault("displayName", "watch".equals(role) ? "Pixel Watch" : "Pixel Phone");
    this.peerNodeId = ctx.options().getOrDefault("peerNodeId", "watch".equals(role) ? "phone-node" : "watch-node");
    this.peerDisplayName = ctx.options().getOrDefault("peerDisplayName", "watch".equals(role) ? "Pixel Phone" : "Pixel Watch");

    registerSyntheticGms(ctx);
    ctx.addBoundService(COMPONENT, this::matchesWearableBind, intent -> new WearableBinder());
    ctx.addCommand("wearable", this::handleCommand);

    String brokerListen = ctx.options().get("brokerListen");
    String brokerConnect = ctx.options().getOrDefault("broker", ctx.scenePeerSocket());
    String pairName = ctx.options().get("pair");
    boolean listenOff = "off".equalsIgnoreCase(brokerListen) || "none".equalsIgnoreCase(brokerListen);
    boolean connectOff = "off".equalsIgnoreCase(brokerConnect) || "none".equalsIgnoreCase(brokerConnect);
    boolean explicitListen = brokerListen != null && !brokerListen.isEmpty() && !listenOff;
    boolean explicitConnect = brokerConnect != null && !brokerConnect.isEmpty() && !connectOff;

    if (explicitListen) {
      startBroker(parseEndpoint(brokerListen, true), false);
    } else if (!explicitConnect && !listenOff && !connectOff) {
      // Default: project-scoped Unix domain socket hosted by the mobile (phone) apksim;
      // watch connects/reconnects automatically. Use broker=tcp or brokerListen=tcp:PORT for TCP.
      BrokerEndpoint def = BrokerEndpoint.unix(defaultUnixSocketPath(pairName));
      if ("watch".equals(role)) {
        connectToBroker(def);
      } else {
        startBroker(def, true);
      }
    }
    if (explicitConnect) {
      BrokerEndpoint ep = parseEndpoint(brokerConnect, false);
      if (ep != null) connectToBroker(ep);
    }

    RemoteInteractionsManager.setCompanionTransport(new RemoteInteractionsManager.CompanionTransport() {
      @Override
      public int status() {
        return isPeerConnected()
            ? RemoteInteractionsManager.STATUS_AVAILABLE
            : RemoteInteractionsManager.STATUS_UNAVAILABLE;
      }

      @Override
      public void startRemoteActivity(
          Intent intent, String targetNode, Executor executor, OutcomeReceiver<Void, Throwable> callback) {
        String uri = intent != null && intent.getDataString() != null ? intent.getDataString() : "";
        broadcastLine("REMOTE_ACT " + (targetNode != null ? targetNode : peerNodeId) + " " + encode(uri.getBytes(StandardCharsets.UTF_8)));
        if (callback != null) executor.execute(() -> callback.onResult(null));
      }
    });
  }

  @Override
  public void onShutdown() {
    if (running && nodeId != null) {
      sendRaw("BYE " + nodeId);
    }
    running = false;
    RemoteInteractionsManager.setCompanionTransport(null);
    closeQuietly(peerChannel);
    closeQuietly(brokerServer);
    connectedPeers.clear();
    clientNodeIds.clear();
    Path sock = ownedUnixSocket;
    ownedUnixSocket = null;
    if (sock != null) {
      try {
        Files.deleteIfExists(sock);
      } catch (IOException ignored) {
      }
    }
  }

  private boolean isPeerConnected() {
    return peerOut != null || !brokerClients.isEmpty()
        || Boolean.parseBoolean(ctx.options().getOrDefault("paired", "false"));
  }

  private void registerSyntheticGms(PluginContext ctx) {
    Signature gmsSig = new Signature(Base64.getDecoder().decode(GMS_CERTIFICATE));
    PackageInfo pkg = new PackageInfo();
    pkg.packageName = GMS_PACKAGE;
    pkg.versionName = "26.48.32 (260800-1038320082)";
    pkg.setLongVersionCode(264_832_038L);
    pkg.signatures = new Signature[] {gmsSig};
    ApplicationInfo ai = new ApplicationInfo();
    ai.packageName = GMS_PACKAGE;
    ai.name = GMS_PACKAGE;
    ai.enabled = true;
    ai.flags = ApplicationInfo.FLAG_SYSTEM | ApplicationInfo.FLAG_INSTALLED;
    pkg.applicationInfo = ai;
    ResolveInfo ri = new ResolveInfo();
    ServiceInfo si = new ServiceInfo();
    si.packageName = GMS_PACKAGE;
    si.name = COMPONENT.getClassName();
    si.exported = true;
    si.enabled = true;
    ri.serviceInfo = si;
    ri.filter = new IntentFilter(ACTION_BIND);
    ctx.addPackage(pkg, List.of(), List.of(ri));

    PackageInfo vending = new PackageInfo();
    vending.packageName = "com.android.vending";
    vending.versionName = "55.0.19-34";
    vending.setLongVersionCode(85_501_940L);
    vending.signatures = new Signature[] {gmsSig};
    ApplicationInfo vai = new ApplicationInfo();
    vai.packageName = "com.android.vending";
    vai.name = "com.android.vending";
    vai.enabled = true;
    vai.flags = ApplicationInfo.FLAG_SYSTEM | ApplicationInfo.FLAG_INSTALLED;
    vending.applicationInfo = vai;
    ctx.addPackage(vending, List.of(), List.of());
  }

  private boolean matchesWearableBind(Intent intent) {
    if (intent == null) return false;
    if (ACTION_BIND.equals(intent.getAction())) return true;
    ComponentName cn = intent.getComponent();
    return cn != null && COMPONENT.equals(cn);
  }

  private record BrokerEndpoint(boolean isUnix, Path unixPath, String host, int port) {
    static BrokerEndpoint unix(Path p) {
      return new BrokerEndpoint(true, p, null, 0);
    }

    static BrokerEndpoint tcp(String host, int port) {
      return new BrokerEndpoint(false, null, host, port);
    }

    SocketAddress address() throws IOException {
      if (isUnix) return UnixDomainSocketAddress.of(unixPath);
      return new InetSocketAddress(
          "127.0.0.1".equals(host) || "localhost".equals(host) ? InetAddress.getLoopbackAddress() : InetAddress.getByName(host),
          port);
    }

    String describe() {
      return isUnix ? "unix:" + unixPath : "tcp:" + host + ":" + port;
    }
  }

  private static BrokerEndpoint parseEndpoint(String raw, boolean listen) {
    String s = raw.trim();
    if (s.startsWith("unix:")) {
      return BrokerEndpoint.unix(Path.of(s.substring("unix:".length())));
    }
    if (s.equalsIgnoreCase("tcp")) {
      return BrokerEndpoint.tcp("127.0.0.1", DEFAULT_TCP_PORT);
    }
    if (s.startsWith("tcp:")) {
      String rest = s.substring("tcp:".length());
      int colon = rest.lastIndexOf(':');
      if (colon > 0) {
        return BrokerEndpoint.tcp(rest.substring(0, colon), Integer.parseInt(rest.substring(colon + 1)));
      }
      return BrokerEndpoint.tcp("127.0.0.1", Integer.parseInt(rest));
    }
    if (s.startsWith("/") || s.startsWith("./") || s.endsWith(".sock")) {
      return BrokerEndpoint.unix(Path.of(s));
    }
    if (listen && s.matches("\\d+")) {
      return BrokerEndpoint.tcp("127.0.0.1", Integer.parseInt(s));
    }
    int colon = s.lastIndexOf(':');
    if (colon > 0) {
      return BrokerEndpoint.tcp(s.substring(0, colon), Integer.parseInt(s.substring(colon + 1)));
    }
    return BrokerEndpoint.unix(Path.of(s));
  }

  /**
   * Computes a short, project-scoped Unix socket path under {@code /tmp/apksim-wear-<user>/}
   * (outside {@code $HOME} so macOS {@code sandbox-exec} allows it, never dirties {@code git status},
   * and stays well under macOS's 104-byte {@code sun_path} limit).
   */
  private static Path defaultUnixSocketPath(String pairName) {
    String user = System.getProperty("user.name", "user").replaceAll("[^a-zA-Z0-9._-]", "_");
    Path base = Files.isDirectory(Path.of("/tmp")) && Files.isWritable(Path.of("/tmp"))
        ? Path.of("/tmp", "apksim-wear-" + user)
        : Path.of(System.getProperty("java.io.tmpdir", "/tmp"), "apksim-wear-" + user);
    if (pairName != null && !pairName.isEmpty()) {
      String clean = pairName.replaceAll("[^a-zA-Z0-9._-]", "_");
      if (clean.length() > 32) clean = clean.substring(0, 32);
      return base.resolve("pair-" + clean + ".sock");
    }
    Path cwd = Path.of(System.getProperty("apksim.cwd", System.getProperty("user.dir", "."))).toAbsolutePath().normalize();
    Path projectRoot = findProjectRoot(cwd);
    String slug = projectRoot.getFileName() != null ? projectRoot.getFileName().toString() : "default";
    slug = slug.replaceAll("[^a-zA-Z0-9._-]", "_");
    if (slug.length() > 20) slug = slug.substring(0, 20);
    String hash = shortHash(projectRoot.toString());
    return base.resolve(slug + "-" + hash + ".sock");
  }

  private static Path findProjectRoot(Path start) {
    Path cur = start;
    while (cur != null) {
      if (Files.exists(cur.resolve(".git"))
          || Files.exists(cur.resolve("settings.gradle.kts"))
          || Files.exists(cur.resolve("settings.gradle"))
          || Files.exists(cur.resolve("build.gradle.kts"))
          || Files.exists(cur.resolve("build.gradle"))
          || Files.exists(cur.resolve("MODULE.bazel"))
          || Files.exists(cur.resolve("WORKSPACE"))) {
        return cur;
      }
      cur = cur.getParent();
    }
    return start;
  }

  private static String shortHash(String input) {
    try {
      byte[] d = MessageDigest.getInstance("SHA-256").digest(input.getBytes(StandardCharsets.UTF_8));
      StringBuilder sb = new StringBuilder(8);
      for (int i = 0; i < 4; i++) sb.append(String.format("%02x", d[i] & 0xff));
      return sb.toString();
    } catch (Exception e) {
      return Integer.toHexString(input.hashCode());
    }
  }

  private static boolean isUnixSocketAlive(Path p) {
    if (!Files.exists(p)) return false;
    try (SocketChannel probe = SocketChannel.open(StandardProtocolFamily.UNIX)) {
      probe.connect(UnixDomainSocketAddress.of(p));
      return true;
    } catch (IOException e) {
      return false;
    }
  }

  private void startBroker(BrokerEndpoint ep, boolean bestEffort) throws IOException {
    running = true;
    try {
      ServerSocketChannel ssc;
      if (ep.isUnix()) {
        Path p = ep.unixPath();
        if (p.getParent() != null) Files.createDirectories(p.getParent());
        if (Files.exists(p)) {
          if (isUnixSocketAlive(p)) {
            if (bestEffort) {
              System.err.println("[gms-wearable] broker already active at " + ep.describe());
              return;
            }
            throw new IOException("broker already active at " + p);
          }
          Files.deleteIfExists(p);
        }
        ssc = ServerSocketChannel.open(StandardProtocolFamily.UNIX);
        ssc.bind(ep.address());
        ownedUnixSocket = p;
      } else {
        ssc = ServerSocketChannel.open(StandardProtocolFamily.INET);
        ssc.socket().setReuseAddress(true);
        ssc.bind(ep.address());
      }
      brokerServer = ssc;
      brokerEndpointDesc = ep.describe();
    } catch (IOException e) {
      if (bestEffort) {
        System.err.println("[gms-wearable] default broker " + ep.describe() + " unavailable: " + e.getMessage());
        return;
      }
      throw e;
    }
    Thread accept = new Thread(() -> {
      while (running && brokerServer != null && brokerServer.isOpen()) {
        try {
          SocketChannel ch = brokerServer.accept();
          PrintWriter pw = new PrintWriter(Channels.newOutputStream(ch), true, StandardCharsets.UTF_8);
          brokerClients.add(pw);
          pw.println(helloLine());
          drainHeldFrames(pw);
          RemoteInteractionsManager.notifyStatus(RemoteInteractionsManager.STATUS_AVAILABLE);
          Thread reader = new Thread(() -> readLoop(ch, pw, true), "apksim-wearable-broker-client");
          reader.setDaemon(true);
          reader.start();
        } catch (IOException e) {
          break;
        }
      }
    }, "apksim-wearable-broker");
    accept.setDaemon(true);
    accept.start();
  }

  private void connectToBroker(BrokerEndpoint ep) {
    running = true;
    brokerEndpointDesc = ep.describe();
    Thread t = new Thread(() -> {
      int attempts = 0;
      while (running) {
        try {
          SocketChannel ch = SocketChannel.open(ep.isUnix() ? StandardProtocolFamily.UNIX : StandardProtocolFamily.INET);
          ch.connect(ep.address());
          attempts = 0;
          peerChannel = ch;
          PrintWriter pw = new PrintWriter(Channels.newOutputStream(ch), true, StandardCharsets.UTF_8);
          peerOut = pw;
          pw.println(helloLine());
          drainHeldFrames(pw);
          RemoteInteractionsManager.notifyStatus(RemoteInteractionsManager.STATUS_AVAILABLE);
          readLoop(ch, pw, false);
          peerChannel = null;
          peerOut = null;
          String removed = clientNodeIds.remove(pw);
          if (removed != null) connectedPeers.remove(removed);
          if (!isPeerConnected()) {
            RemoteInteractionsManager.notifyStatus(RemoteInteractionsManager.STATUS_UNAVAILABLE);
          }
        } catch (IOException e) {
          attempts++;
        }
        if (!running) return;
        try {
          Thread.sleep(attempts < 20 ? 100 : 500);
        } catch (InterruptedException ie) {
          return;
        }
      }
    }, "apksim-wearable-peer");
    t.setDaemon(true);
    t.start();
  }

  private String helloLine() {
    return "HELLO " + nodeId + " " + encode(nodeDisplayName.getBytes(StandardCharsets.UTF_8));
  }

  private void readLoop(SocketChannel ch, PrintWriter sender, boolean relay) {
    try (BufferedReader br = new BufferedReader(new InputStreamReader(Channels.newInputStream(ch), StandardCharsets.UTF_8))) {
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
      if (!isPeerConnected()) {
        RemoteInteractionsManager.notifyStatus(RemoteInteractionsManager.STATUS_UNAVAILABLE);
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
          RemoteInteractionsManager.notifyStatus(RemoteInteractionsManager.STATUS_AVAILABLE);
        }
      }
      case "BYE" -> {
        String id = parts[1];
        connectedPeers.remove(id);
        if (!isPeerConnected()) {
          RemoteInteractionsManager.notifyStatus(RemoteInteractionsManager.STATUS_UNAVAILABLE);
        }
      }
      case "MSG" -> {
        if (parts.length < 3) return;
        String path = parts[1];
        byte[] payload = Base64.getDecoder().decode(parts[2]);
        String source = sender != null ? clientNodeIds.getOrDefault(sender, peerNodeId) : peerNodeId;
        String text = new String(payload, StandardCharsets.UTF_8);
        receivedMessages.add(path + "=" + text);
        deliverMessageToListeners(nextRequestId.getAndIncrement(), path, payload, source);
        notifyWearableBroadcast(ACTION_MESSAGE_RECEIVED, path, text);
      }
      case "DATA" -> {
        if (parts.length < 3) return;
        String path = parts[1];
        byte[] val = Base64.getDecoder().decode(parts[2]);
        String source = sender != null ? clientNodeIds.getOrDefault(sender, peerNodeId) : peerNodeId;
        dataItems.put(path, val);
        deliverDataToListeners(path, val, source);
        notifyWearableBroadcast(ACTION_DATA_CHANGED, path, new String(val, StandardCharsets.UTF_8));
      }
      case "CAP" -> {
        if (parts.length < 3) return;
        String op = parts[1];
        String cap = parts[2];
        if ("ADD".equals(op)) capabilities.add(cap);
        else capabilities.remove(cap);
        notifyWearableBroadcast(ACTION_CAPABILITY_CHANGED, cap, op);
      }
      default -> {}
    }
  }

  private void deliverDataToListeners(String path, byte[] payload, String sourceNode) {
    if (liveListeners.isEmpty()) return;
    Application app = ctx != null ? ctx.application() : null;
    if (app == null) return;
    try {
      ClassLoader cl = app.getClassLoader();
      Class<?> dhCls = cl.loadClass("com.google.android.gms.common.data.DataHolder");
      String[] cols = {"event_type", "path", "data", "tags", "asset_id", "asset_key"};
      for (IBinder listener : liveListeners) {
        try {
          java.lang.reflect.Method onData = findOnDataChanged(listener.getClass(), dhCls);
          if (onData != null) {
            Object builder = dhCls.getMethod("builder", String[].class).invoke(null, (Object) cols);
            android.content.ContentValues cv = new android.content.ContentValues();
            cv.put("event_type", 1); // DataEvent.TYPE_CHANGED
            cv.put("path", "wear://" + sourceNode + (path.startsWith("/") ? path : "/" + path));
            cv.put("data", payload == null ? new byte[0] : payload);
            builder.getClass().getMethod("withRow", android.content.ContentValues.class).invoke(builder, cv);
            Object dataHolder = builder.getClass().getMethod("build", int.class).invoke(builder, 0);
            onData.setAccessible(true);
            onData.invoke(listener, dataHolder);
          }
        } catch (Throwable ignored) {
        }
      }
    } catch (Throwable t) {
      System.err.println("[gms-wearable] deliverDataToListeners failed: " + t);
    }
  }

  private static java.lang.reflect.Method findOnDataChanged(Class<?> cls, Class<?> dhCls) {
    for (Class<?> c = cls; c != null && c != Object.class; c = c.getSuperclass()) {
      for (java.lang.reflect.Method m : c.getDeclaredMethods()) {
        if (m.getParameterCount() == 1 && m.getParameterTypes()[0] == dhCls) {
          return m;
        }
      }
    }
    return null;
  }

  private void deliverMessageToListeners(int requestId, String path, byte[] payload, String sourceNode) {
    for (IBinder listener : liveListeners) {
      Parcel data = Parcel.obtain();
      try {
        data.writeInterfaceToken(WEARABLE_LISTENER_DESCRIPTOR);
        data.writeInt(1); // non-null MessageEventParcelable
        int hdr = beginSafeParcel(data);
        writeIntField(data, 2, requestId);
        writeStringField(data, 3, path);
        writeByteArrayField(data, 4, payload);
        writeStringField(data, 5, sourceNode);
        finishSafeParcel(data, hdr);
        listener.transact(LISTENER_ON_MESSAGE_RECEIVED, data, null, IBinder.FLAG_ONEWAY);
      } catch (RemoteException e) {
        liveListeners.remove(listener);
      } finally {
        data.recycle();
      }
    }
  }

  private void notifyWearableBroadcast(String action, String path, String payload) {
    Application app = ctx != null ? ctx.application() : null;
    if (app == null) return;
    Intent event = new Intent(action);
    event.setPackage(app.getPackageName());
    event.putExtra("path", path);
    event.putExtra("payload", payload);
    event.putExtra("source_node", peerNodeId);
    app.sendBroadcast(event);
  }

  private void sendRaw(String line) {
    PrintWriter out = peerOut;
    if (out != null) out.println(line);
    for (PrintWriter client : brokerClients) client.println(line);
  }

  private void broadcastLine(String line) {
    PrintWriter out = peerOut;
    boolean delivered = false;
    if (out != null) {
      out.println(line);
      delivered = true;
    }
    if (!brokerClients.isEmpty()) {
      for (PrintWriter client : brokerClients) client.println(line);
      delivered = true;
    }
    if (!delivered && isHoldable(line)) {
      enqueueHeld(line);
    }
  }

  private static boolean isHoldable(String line) {
    return line.startsWith("MSG ") || line.startsWith("DATA ")
        || line.startsWith("CAP ") || line.startsWith("REMOTE_ACT ");
  }

  private void enqueueHeld(String line) {
    int size = line.length() + 1;
    if (size > maxHeldBytes) return;
    synchronized (heldFrames) {
      while (heldBytes + size > maxHeldBytes && !heldFrames.isEmpty()) {
        String dropped = heldFrames.removeFirst();
        heldBytes -= dropped.length() + 1;
      }
      heldFrames.addLast(line);
      heldBytes += size;
    }
  }

  private void drainHeldFrames(PrintWriter target) {
    List<String> drained;
    synchronized (heldFrames) {
      if (heldFrames.isEmpty()) return;
      drained = new java.util.ArrayList<>(heldFrames);
      heldFrames.clear();
      heldBytes = 0;
    }
    for (String line : drained) {
      target.println(line);
    }
  }

  private List<PeerNode> snapshotConnectedPeers() {
    synchronized (connectedPeers) {
      if (!connectedPeers.isEmpty()) {
        return new java.util.ArrayList<>(connectedPeers.values());
      }
    }
    if (isPeerConnected()) {
      return List.of(new PeerNode(peerNodeId, peerDisplayName));
    }
    return List.of();
  }

  private String handleCommand(String[] a) {
    if (a.length < 2 || "status".equals(a[1])) {
      int held;
      synchronized (heldFrames) {
        held = heldFrames.size();
      }
      return "wearable node=" + nodeId + " peers=" + snapshotConnectedPeers().size()
          + " connected=" + isPeerConnected()
          + " broker=" + brokerEndpointDesc
          + " held=" + held
          + " listeners=" + liveListeners.size()
          + " messages=" + receivedMessages.size() + " data=" + dataItems.size()
          + " caps=" + capabilities.size();
    }
    return switch (a[1]) {
      case "nodes" -> {
        StringBuilder sb = new StringBuilder("nodes ").append(nodeId);
        for (PeerNode p : snapshotConnectedPeers()) sb.append(' ').append(p.id());
        yield sb.toString();
      }
      case "send" -> {
        if (a.length < 4) yield "error: usage: wearable send PATH PAYLOAD";
        broadcastLine("MSG " + a[2] + " " + encode(a[3].getBytes(StandardCharsets.UTF_8)));
        yield "ok sent " + a[2];
      }
      case "put" -> {
        if (a.length < 4) yield "error: usage: wearable put PATH VALUE";
        byte[] bytes = a[3].getBytes(StandardCharsets.UTF_8);
        dataItems.put(a[2], bytes);
        broadcastLine("DATA " + a[2] + " " + encode(bytes));
        yield "ok put " + a[2];
      }
      case "cap" -> {
        if (a.length < 4) yield "error: usage: wearable cap add|remove NAME";
        String op = a[2].toUpperCase();
        if ("ADD".equals(op)) capabilities.add(a[3]);
        else capabilities.remove(a[3]);
        broadcastLine("CAP " + op + " " + a[3]);
        yield "ok cap " + op + " " + a[3];
      }
      case "inbox" -> receivedMessages.isEmpty() ? "inbox: empty" : "inbox: " + String.join(" ", receivedMessages);
      default -> "error: usage: wearable status|nodes|send PATH PAYLOAD|put PATH VALUE|cap add|remove NAME|inbox";
    };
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
        case GMS_TX_GET_LOCAL_NODE -> {
          data.enforceInterface(DESCRIPTOR);
          IBinder cb = data.readStrongBinder();
          if (cb != null) sendLocalNodeCallback(cb);
          if (reply != null) reply.writeNoException();
          return true;
        }
        case GMS_TX_GET_CONNECTED_NODES -> {
          data.enforceInterface(DESCRIPTOR);
          IBinder cb = data.readStrongBinder();
          if (cb != null) sendConnectedNodesCallback(cb);
          if (reply != null) reply.writeNoException();
          return true;
        }
        case GMS_TX_SEND_MESSAGE -> {
          data.enforceInterface(DESCRIPTOR);
          IBinder cb = data.readStrongBinder();
          String targetNode = data.readString();
          String path = data.readString();
          byte[] payload = data.createByteArray();
          int reqId = nextRequestId.getAndIncrement();
          if (path != null) {
            broadcastLine("MSG " + path + " " + encode(payload == null ? new byte[0] : payload));
          }
          if (cb != null) sendMessageCallback(cb, 0, reqId);
          if (reply != null) reply.writeNoException();
          return true;
        }
        case GMS_TX_PUT_DATA_ITEM -> {
          data.enforceInterface(DESCRIPTOR);
          IBinder cb = data.readStrongBinder();
          String[] parsedPath = new String[1];
          byte[][] parsedBytes = new byte[1][];
          readPutDataRequest(data, parsedPath, parsedBytes);
          if (parsedPath[0] != null) {
            byte[] bytes = parsedBytes[0] == null ? new byte[0] : parsedBytes[0];
            dataItems.put(parsedPath[0], bytes);
            broadcastLine("DATA " + parsedPath[0] + " " + encode(bytes));
          }
          if (cb != null) sendPutDataCallback(cb, 0);
          if (reply != null) reply.writeNoException();
          return true;
        }
        case GMS_TX_ADD_LISTENER -> {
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
        case GMS_TX_REMOVE_LISTENER -> {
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
      List<PeerNode> peers = snapshotConnectedPeers();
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

  private void sendPutDataCallback(IBinder cb, int statusCode) {
    Parcel p = Parcel.obtain();
    Parcel r = Parcel.obtain();
    try {
      p.writeInterfaceToken(WEARABLE_CALLBACKS_DESCRIPTOR);
      p.writeInt(1);
      int hdr = beginSafeParcel(p);
      writeIntField(p, 2, statusCode);
      finishSafeParcel(p, hdr);
      cb.transact(CB_ON_PUT_DATA_ITEM, p, r, 0);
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

  private static void readPutDataRequest(Parcel data, String[] outPath, byte[][] outBytes) {
    if (data.dataAvail() < 4 || data.readInt() == 0) return;
    int header = data.readInt();
    if ((header & 0xFFFF) != SAFE_PARCEL_MAGIC) return;
    int size = (header >>> 16) == 0xFFFF ? data.readInt() : (header >>> 16);
    int end = data.dataPosition() + size;
    while (data.dataPosition() < end) {
      int fieldHeader = data.readInt();
      int fieldId = fieldHeader & 0xFFFF;
      int fieldSize = (fieldHeader >>> 16) == 0xFFFF ? data.readInt() : (fieldHeader >>> 16);
      int next = data.dataPosition() + fieldSize;
      if (fieldId == 2 && fieldSize > 0) {
        android.net.Uri uri = android.net.Uri.CREATOR.createFromParcel(data);
        if (uri != null) outPath[0] = uri.getPath();
      } else if (fieldId == 5 && fieldSize > 0) {
        outBytes[0] = data.createByteArray();
      }
      data.setDataPosition(next);
    }
  }

  // Minimal GMS SafeParcel writer helpers (zero external deps)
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

  private static void closeQuietly(java.io.Closeable c) {
    if (c != null) {
      try {
        c.close();
      } catch (IOException ignored) {
      }
    }
  }
}
