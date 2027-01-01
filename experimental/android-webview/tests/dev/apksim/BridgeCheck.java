package dev.apksim;

import android.os.IBinder;
import java.lang.reflect.Field;
import java.lang.reflect.Proxy;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.Map;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.ConcurrentMap;

public final class BridgeCheck {
  private BridgeCheck() {}

  private static IBinder fakeBinder(String descriptor) {
    return (IBinder)
        Proxy.newProxyInstance(
            IBinder.class.getClassLoader(),
            new Class<?>[] {IBinder.class},
            (proxy, method, args) -> {
              if ("getInterfaceDescriptor".equals(method.getName())) {
                return descriptor;
              }
              return null;
            });
  }

  public static void main(String[] args) throws Exception {
    if (!"com.android.webview".equals(Bridge.TARGET.getPackageName())
        || !"org.chromium.content.app.SandboxedProcessService1"
            .equals(Bridge.TARGET.getClassName())) {
      throw new AssertionError("unexpected Bridge.TARGET: " + Bridge.TARGET);
    }
    for (String good :
        new String[] {
          "1:0 1",
          "54321:ff 7\n",
          "65535:ffffffffffffffff 2147483647",
          "8080:a1b2c3d4e5f60789 42"
        }) {
      Bridge.Endpoint ep = Bridge.parseEndpoint(good);
      if (ep.port < 1 || ep.port > 65535 || ep.handle <= 0) {
        throw new AssertionError("unexpected parsed endpoint for: " + good);
      }
    }

    for (String bad :
        new String[] {
          null,
          "",
          "54321 1",
          "54321:secret 7",
          "54321:ff 0",
          "54321:10000000000000000 7",
          "54321:FF 7",
          "05432:ff 7",
          "54321:ff 07",
          "54321",
          "54321:ff",
          "54321: 7",
          ":ff 7",
          "abc:ff 7",
          "0:ff 7",
          "70000:ff 7",
          "54321:ff -1",
          "54321:ff 2147483648",
          "54321:ff nope",
          "54321:a:b 7",
          "54321:ff 7 extra"
        }) {
      try {
        Bridge.parseEndpoint(bad);
        throw new AssertionError("expected failure for endpoint");
      } catch (IllegalArgumentException expected) {
        if (bad != null && !bad.isEmpty() && expected.getMessage().contains(bad)) {
          throw new AssertionError("exception message leaked raw endpoint");
        }
      }
    }

    if (!"0".equals(Bridge.parseSlot("0")) || !"12".equals(Bridge.parseSlot("12"))) {
      throw new AssertionError("valid slot rejected");
    }
    for (String badSlot :
        new String[] {null, "", "-1", "00", "01", "../0", "0/1", "slot0", " 0", "0 "}) {
      try {
        Bridge.parseSlot(badSlot);
        throw new AssertionError("expected failure for slot: " + badSlot);
      } catch (IllegalArgumentException expected) {
      }
    }

    Field peersField = Bridge.class.getDeclaredField("peers");
    peersField.setAccessible(true);
    @SuppressWarnings("unchecked")
    Map<String, IBinder> peers = (Map<String, IBinder>) peersField.get(null);

    Path tmp = Files.createTempDirectory("bridge-check");
    try {
      System.setProperty("apksim.experimental.androidWebView.dir", tmp.toString());
      ConcurrentMap<Integer, Integer> channels = new ConcurrentHashMap<>();

      // Negative pipe rejected
      System.setProperty("apksim.experimental.androidWebView.pipe0", "-5");
      Files.writeString(tmp.resolve("0"), "54321:ff 1");
      if (Bridge.resolvePeer(
              "inst0",
              channels,
              parsed -> {
                throw new AssertionError("negative pipe must not connect");
              })
          != null) {
        throw new AssertionError("negative pipe should fail");
      }
      if (!channels.isEmpty() || !peers.isEmpty()) {
        throw new AssertionError("negative pipe mutated state");
      }

      // Malformed endpoint rejected without leaking
      System.setProperty("apksim.experimental.androidWebView.pipe0", "99");
      Files.writeString(tmp.resolve("0"), "54321:secret 7");
      if (Bridge.resolvePeer(
              "inst0",
              channels,
              parsed -> {
                throw new AssertionError("malformed endpoint must not connect");
              })
          != null) {
        throw new AssertionError("malformed endpoint should fail");
      }
      if (!channels.isEmpty() || !peers.isEmpty()) {
        throw new AssertionError("malformed endpoint mutated state");
      }

      // Pre-existing conflicting Rights.channels entry is never overwritten or removed on failure
      Files.writeString(tmp.resolve("0"), "54321:ffffffffffffffff 7");
      channels.put(54321, 11);
      if (Bridge.resolvePeer(
              "inst0",
              channels,
              parsed -> {
                throw new AssertionError("conflicting channel must not connect");
              })
          != null) {
        throw new AssertionError("conflicting channel should fail");
      }
      if (!Integer.valueOf(11).equals(channels.get(54321)) || !peers.isEmpty()) {
        throw new AssertionError("existing channel entry was overwritten or removed");
      }

      // Failed bind after putIfAbsent removes only the association registered by this attempt
      channels.clear();
      if (Bridge.resolvePeer("inst0", channels, parsed -> fakeBinder("wrong.Descriptor")) != null) {
        throw new AssertionError("wrong descriptor should fail");
      }
      if (!channels.isEmpty() || !peers.isEmpty()) {
        throw new AssertionError("failed attempt leaked channel or peer");
      }

      // Successful bind registers slot 0 and reuses same instance without new slot
      IBinder valid = fakeBinder("org.chromium.base.process_launcher.IChildProcessService");
      IBinder first = Bridge.resolvePeer("inst0", channels, parsed -> valid);
      if (first != valid || !Integer.valueOf(99).equals(channels.get(54321)) || peers.size() != 1) {
        throw new AssertionError("valid bind failed");
      }
      System.clearProperty("apksim.experimental.androidWebView.pipe0");
      System.clearProperty("apksim.experimental.androidWebView.pipe1");
      IBinder reused =
          Bridge.resolvePeer(
              "inst0",
              channels,
              parsed -> {
                throw new AssertionError("cached instance must not reconnect");
              });
      if (reused != valid || peers.size() != 1) {
        throw new AssertionError("instance reuse failed");
      }
      if (Bridge.resolvePeer("inst1", channels, parsed -> valid) != null) {
        throw new AssertionError("unallocated slot 1 should return null");
      }

      // Direct Rights.channels integration when channelMap is null
      peers.clear();
      Rights.channels.clear();
      System.setProperty("apksim.experimental.androidWebView.pipe0", "77");
      IBinder viaRights = Bridge.resolvePeer("instRights", null, parsed -> valid);
      if (viaRights != valid || !Integer.valueOf(77).equals(Rights.channels.get(54321))) {
        throw new AssertionError("direct Rights.channels registration failed");
      }
    } finally {
      peers.clear();
      Rights.channels.clear();
      System.clearProperty("apksim.experimental.androidWebView.dir");
      System.clearProperty("apksim.experimental.androidWebView.pipe0");
      System.clearProperty("apksim.experimental.androidWebView.pipe1");
      Files.deleteIfExists(tmp.resolve("0"));
      Files.deleteIfExists(tmp);
    }
  }
}
