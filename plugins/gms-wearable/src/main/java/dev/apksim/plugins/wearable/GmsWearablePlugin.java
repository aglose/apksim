package dev.apksim.plugins.wearable;

import android.app.Application;
import android.content.ComponentName;
import android.content.Intent;
import android.content.IntentFilter;
import android.content.pm.PackageInfo;
import android.content.pm.ResolveInfo;
import android.content.pm.ServiceInfo;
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
import java.net.InetSocketAddress;
import java.net.ServerSocket;
import java.net.Socket;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.Base64;
import java.util.Collections;
import java.util.LinkedHashMap;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.concurrent.CopyOnWriteArrayList;
import java.util.concurrent.Executor;

/**
 * Opt-in GMS Wearable Data Layer plugin ({@code --plugin gms-wearable}).
 *
 * <p>Implements {@code com.google.android.gms.wearable.BIND} ({@code MessageClient},
 * {@code DataClient}, {@code CapabilityClient}, {@code NodeClient}, and
 * {@code WearableListenerService} delivery), integrates with {@link RemoteInteractionsManager},
 * and bridges paired phone and watch JVMs over a lightweight loopback TCP broker.
 */
public final class GmsWearablePlugin implements ApksimPlugin {
  public static final String GMS_PACKAGE = "com.google.android.gms";
  public static final String ACTION_BIND = "com.google.android.gms.wearable.BIND";
  public static final String ACTION_MESSAGE_RECEIVED = "com.google.android.gms.wearable.MESSAGE_RECEIVED";
  public static final String ACTION_DATA_CHANGED = "com.google.android.gms.wearable.DATA_CHANGED";
  public static final String ACTION_CAPABILITY_CHANGED = "com.google.android.gms.wearable.CAPABILITY_CHANGED";
  public static final String DESCRIPTOR = "com.google.android.gms.wearable.internal.IWearableService";
  public static final ComponentName COMPONENT =
      new ComponentName(GMS_PACKAGE, GMS_PACKAGE + ".wearable.service.WearableService");

  public static final int TX_GET_CONNECTED_NODES = IBinder.FIRST_CALL_TRANSACTION;
  public static final int TX_SEND_MESSAGE = IBinder.FIRST_CALL_TRANSACTION + 1;
  public static final int TX_PUT_DATA_ITEM = IBinder.FIRST_CALL_TRANSACTION + 2;
  public static final int TX_GET_DATA_ITEMS = IBinder.FIRST_CALL_TRANSACTION + 3;
  public static final int TX_ADD_CAPABILITY = IBinder.FIRST_CALL_TRANSACTION + 4;
  public static final int TX_GET_CAPABILITIES = IBinder.FIRST_CALL_TRANSACTION + 5;

  private PluginContext ctx;
  private String nodeId;
  private String peerNodeId;
  private final Map<String, String> dataItems = Collections.synchronizedMap(new LinkedHashMap<>());
  private final Set<String> capabilities = Collections.synchronizedSet(new LinkedHashSet<>());
  private final List<String> receivedMessages = new CopyOnWriteArrayList<>();

  private volatile ServerSocket brokerServer;
  private final List<PrintWriter> brokerClients = new CopyOnWriteArrayList<>();
  private volatile Socket peerSocket;
  private volatile PrintWriter peerOut;
  private volatile boolean running;

  @Override
  public String id() {
    return "gms-wearable";
  }

  @Override
  public void onInstall(PluginContext ctx) throws Exception {
    this.ctx = ctx;
    String role = ctx.options().getOrDefault("role", ctx.deviceRole());
    this.nodeId = ctx.options().getOrDefault("nodeId", role + "-node");
    this.peerNodeId = ctx.options().getOrDefault("peerNodeId", "watch".equals(role) ? "phone-node" : "watch-node");

    registerSyntheticGms(ctx);
    ctx.addBoundService(COMPONENT, this::matchesWearableBind, intent -> new WearableBinder());
    ctx.addCommand("wearable", this::handleCommand);

    String brokerListen = ctx.options().get("brokerListen");
    String brokerConnect = ctx.options().getOrDefault("broker", ctx.scenePeerSocket());
    if (brokerListen != null && !brokerListen.isEmpty()) {
      startBroker(Integer.parseInt(brokerListen));
    }
    if (brokerConnect != null && !brokerConnect.isEmpty() && brokerConnect.contains(":")) {
      connectToBroker(brokerConnect);
    }

    RemoteInteractionsManager.setCompanionTransport(new RemoteInteractionsManager.CompanionTransport() {
      @Override
      public int status() {
        return (peerOut != null || !brokerClients.isEmpty() || Boolean.parseBoolean(ctx.options().getOrDefault("paired", "false")))
            ? RemoteInteractionsManager.STATUS_AVAILABLE
            : RemoteInteractionsManager.STATUS_UNAVAILABLE;
      }

      @Override
      public void startRemoteActivity(
          Intent intent, String targetNode, Executor executor, OutcomeReceiver<Void, Throwable> callback) {
        String uri = intent != null && intent.getDataString() != null ? intent.getDataString() : "";
        broadcastLine("REMOTE_ACT " + (targetNode != null ? targetNode : peerNodeId) + " " + encode(uri));
        if (callback != null) executor.execute(() -> callback.onResult(null));
      }
    });
  }

  @Override
  public void onShutdown() {
    running = false;
    RemoteInteractionsManager.setCompanionTransport(null);
    closeQuietly(peerSocket);
    closeQuietly(brokerServer);
  }

  private void registerSyntheticGms(PluginContext ctx) {
    PackageInfo pkg = new PackageInfo();
    pkg.packageName = GMS_PACKAGE;
    pkg.versionName = "24.45.0";
    pkg.setLongVersionCode(244500000L);
    ResolveInfo ri = new ResolveInfo();
    ServiceInfo si = new ServiceInfo();
    si.packageName = GMS_PACKAGE;
    si.name = COMPONENT.getClassName();
    si.exported = true;
    si.enabled = true;
    ri.serviceInfo = si;
    ri.filter = new IntentFilter(ACTION_BIND);
    ctx.addPackage(pkg, List.of(), List.of(ri));
  }

  private boolean matchesWearableBind(Intent intent) {
    if (intent == null) return false;
    if (ACTION_BIND.equals(intent.getAction())) return true;
    ComponentName cn = intent.getComponent();
    return cn != null && COMPONENT.equals(cn);
  }

  private void startBroker(int port) throws IOException {
    running = true;
    brokerServer = new ServerSocket(port);
    Thread accept = new Thread(() -> {
      while (running && !brokerServer.isClosed()) {
        try {
          Socket s = brokerServer.accept();
          PrintWriter pw = new PrintWriter(s.getOutputStream(), true, StandardCharsets.UTF_8);
          brokerClients.add(pw);
          RemoteInteractionsManager.notifyStatus(RemoteInteractionsManager.STATUS_AVAILABLE);
          Thread reader = new Thread(() -> readLoop(s, pw, true), "apksim-wearable-broker-client");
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

  private void connectToBroker(String hostPort) {
    String[] parts = hostPort.split(":");
    String host = parts[0];
    int port = Integer.parseInt(parts[1]);
    running = true;
    Thread t = new Thread(() -> {
      for (int attempt = 0; attempt < 20 && running; attempt++) {
        try {
          Socket s = new Socket();
          s.connect(new InetSocketAddress(host, port), 1000);
          peerSocket = s;
          peerOut = new PrintWriter(s.getOutputStream(), true, StandardCharsets.UTF_8);
          RemoteInteractionsManager.notifyStatus(RemoteInteractionsManager.STATUS_AVAILABLE);
          readLoop(s, peerOut, false);
          return;
        } catch (IOException e) {
          try {
            Thread.sleep(100);
          } catch (InterruptedException ie) {
            return;
          }
        }
      }
    }, "apksim-wearable-peer");
    t.setDaemon(true);
    t.start();
  }

  private void readLoop(Socket s, PrintWriter sender, boolean relay) {
    try (BufferedReader br = new BufferedReader(new InputStreamReader(s.getInputStream(), StandardCharsets.UTF_8))) {
      String line;
      while (running && (line = br.readLine()) != null) {
        if (relay) {
          for (PrintWriter client : brokerClients) {
            if (client != sender) client.println(line);
          }
        }
        handleWireLine(line);
      }
    } catch (IOException ignored) {
    } finally {
      brokerClients.remove(sender);
      closeQuietly(s);
    }
  }

  private void handleWireLine(String line) {
    String[] parts = line.split(" ", 4);
    if (parts.length < 3) return;
    switch (parts[0]) {
      case "MSG" -> {
        String path = parts[1];
        String payload = decode(parts[2]);
        receivedMessages.add(path + "=" + payload);
        notifyWearableListeners(ACTION_MESSAGE_RECEIVED, path, payload);
      }
      case "DATA" -> {
        String path = parts[1];
        String val = decode(parts[2]);
        dataItems.put(path, val);
        notifyWearableListeners(ACTION_DATA_CHANGED, path, val);
      }
      case "CAP" -> {
        String op = parts[1];
        String cap = parts[2];
        if ("ADD".equals(op)) capabilities.add(cap);
        else capabilities.remove(cap);
        notifyWearableListeners(ACTION_CAPABILITY_CHANGED, cap, op);
      }
      default -> {}
    }
  }

  private void notifyWearableListeners(String action, String path, String payload) {
    Application app = ctx != null ? ctx.application() : null;
    if (app == null) return;
    Intent event = new Intent(action);
    event.setPackage(app.getPackageName());
    event.putExtra("path", path);
    event.putExtra("payload", payload);
    event.putExtra("source_node", peerNodeId);
    app.sendBroadcast(event);
  }

  private void broadcastLine(String line) {
    PrintWriter out = peerOut;
    if (out != null) out.println(line);
    for (PrintWriter client : brokerClients) client.println(line);
  }

  private String handleCommand(String[] a) {
    if (a.length < 2 || "status".equals(a[1])) {
      boolean connected = peerOut != null || !brokerClients.isEmpty();
      return "wearable node=" + nodeId + " peer=" + peerNodeId + " connected=" + connected
          + " messages=" + receivedMessages.size() + " data=" + dataItems.size()
          + " caps=" + capabilities.size();
    }
    return switch (a[1]) {
      case "nodes" -> "nodes " + nodeId + " " + peerNodeId;
      case "send" -> {
        if (a.length < 4) yield "error: usage: wearable send PATH PAYLOAD";
        String path = a[2];
        String payload = a[3];
        broadcastLine("MSG " + path + " " + encode(payload));
        yield "ok sent " + path;
      }
      case "put" -> {
        if (a.length < 4) yield "error: usage: wearable put PATH VALUE";
        String path = a[2];
        String val = a[3];
        dataItems.put(path, val);
        broadcastLine("DATA " + path + " " + encode(val));
        yield "ok put " + path;
      }
      case "cap" -> {
        if (a.length < 4) yield "error: usage: wearable cap add|remove NAME";
        String op = a[2].toUpperCase();
        String name = a[3];
        if ("ADD".equals(op)) capabilities.add(name);
        else capabilities.remove(name);
        broadcastLine("CAP " + op + " " + name);
        yield "ok cap " + op + " " + name;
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
      switch (code) {
        case TX_GET_CONNECTED_NODES -> {
          data.enforceInterface(DESCRIPTOR);
          reply.writeNoException();
          reply.writeStringArray(new String[] {peerNodeId});
          return true;
        }
        case TX_SEND_MESSAGE -> {
          data.enforceInterface(DESCRIPTOR);
          String target = data.readString();
          String path = data.readString();
          byte[] payload = data.createByteArray();
          String text = payload == null ? "" : new String(payload, StandardCharsets.UTF_8);
          broadcastLine("MSG " + path + " " + encode(text));
          reply.writeNoException();
          reply.writeInt(1); // requestId
          return true;
        }
        case TX_PUT_DATA_ITEM -> {
          data.enforceInterface(DESCRIPTOR);
          String path = data.readString();
          String value = data.readString();
          dataItems.put(path, value);
          broadcastLine("DATA " + path + " " + encode(value));
          reply.writeNoException();
          reply.writeInt(1);
          return true;
        }
        case TX_GET_DATA_ITEMS -> {
          data.enforceInterface(DESCRIPTOR);
          Bundle b = new Bundle();
          synchronized (dataItems) {
            for (var e : dataItems.entrySet()) b.putString(e.getKey(), e.getValue());
          }
          reply.writeNoException();
          reply.writeInt(1);
          b.writeToParcel(reply, 0);
          return true;
        }
        case TX_ADD_CAPABILITY -> {
          data.enforceInterface(DESCRIPTOR);
          String cap = data.readString();
          capabilities.add(cap);
          broadcastLine("CAP ADD " + cap);
          reply.writeNoException();
          return true;
        }
        case TX_GET_CAPABILITIES -> {
          data.enforceInterface(DESCRIPTOR);
          reply.writeNoException();
          reply.writeStringArray(capabilities.toArray(String[]::new));
          return true;
        }
        default -> {
          return super.onTransact(code, data, reply, flags);
        }
      }
    }
  }

  private static String encode(String s) {
    return Base64.getEncoder().encodeToString((s == null ? "" : s).getBytes(StandardCharsets.UTF_8));
  }

  private static String decode(String b64) {
    return new String(Base64.getDecoder().decode(b64), StandardCharsets.UTF_8);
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
