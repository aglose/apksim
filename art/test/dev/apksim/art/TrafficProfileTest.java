package dev.apksim.art;

import dev.apksim.net.TrafficProfile;
import java.io.*;
import java.net.*;
import java.nio.file.*;
import java.util.*;
import static java.nio.charset.StandardCharsets.UTF_8;

/** The clock measures the delays a guest would experience. No server or wall-clock timing is needed. */
public final class TrafficProfileTest {
  private static void expect(Object want, Object got) {
    if (!Objects.equals(want, got)) throw new AssertionError("expected " + want + ", got " + got);
  }

  private static final class Clock implements Traffic.Delay {
    long ms;
    public void sleep(long delay) { ms += delay; }
  }

  public static void main(String[] args) throws IOException {
    Vm vm = new Vm(List.of(), "fixture");
    Clock clock = new Clock();
    vm.state(Traffic.Delay.class, unused -> clock);
    Connectivity.Profile.parse("3g").initialize(vm);
    Path har = Files.createTempFile("art-conditions-", ".har");
    try {
      Files.writeString(har, """
          {"log":{"entries":[{"request":{"method":"GET","url":"https://shaped.invalid/"},
          "response":{"status":200,"content":{"text":"abcdefgh"}}}]}}
          """);
      HarReplay.install(vm, HarReplay.load(har));
    } finally { Files.deleteIfExists(har); }
    expect(false, vm.network);
    expect(750, Connectivity.bandwidth(vm, true, 30000));
    expect(250, Connectivity.bandwidth(vm, false, 12000));
    Object net = Connectivity.active(vm);
    Object manager = vm.framework.context.instance(Connectivity.MANAGER);
    Object snapshot = vm.call(manager, "getNetworkCapabilities", "(Landroid/net/Network;)Landroid/net/NetworkCapabilities;", net);
    expect(750, vm.call(snapshot, "getLinkDownstreamBandwidthKbps", "()I"));
    expect(250, vm.call(snapshot, "getLinkUpstreamBandwidthKbps", "()I"));
    URL test = GuestNet.url(vm, null, "https://shaped.invalid/");
    HttpURLConnection timeout = (HttpURLConnection) test.openConnection();
    timeout.setConnectTimeout(80);
    try { timeout.connect(); throw new AssertionError("missed connection timeout"); }
    catch (SocketTimeoutException expected) { }
    expect(80L, clock.ms);
    HttpURLConnection get = (HttpURLConnection) test.openConnection();
    expect(200, get.getResponseCode());
    expect(680L, clock.ms);
    expect("abcdefgh", new String(get.getInputStream().readAllBytes(), UTF_8));
    expect(680L, clock.ms);
    Connectivity.command(vm, "offline");
    Connectivity.command(vm, "airplane-off");
    expect(750, Connectivity.bandwidth(vm, true, 30000));
    Connectivity.command(vm, "bandwidth 8");
    expect(8, Connectivity.bandwidth(vm, true, 30000));
    expect(750, vm.call(snapshot, "getLinkDownstreamBandwidthKbps", "()I"));
    expect("abcdefgh", new String(test.openStream().readAllBytes(), UTF_8));
    expect(688L, clock.ms);
    Connectivity.command(vm, "latency 37");
    try (GuestSocket socket = new GuestSocket(vm)) {
      socket.connect(new InetSocketAddress(GuestNet.addresses(vm, "shaped.invalid")[0], 443));
      expect(725L, clock.ms);
      socket.wire.secure();
      socket.getOutputStream().write("GET / HTTP/1.1\r\nHost: shaped.invalid\r\n\r\n".getBytes(UTF_8));
      expect(true, new String(socket.getInputStream().readAllBytes(), UTF_8).endsWith("abcdefgh"));
      expect(762L, clock.ms);
    }
    Connectivity.command(vm, "bandwidth:16");
    Traffic flow = new Traffic(vm);
    OutputStream out = flow.output(OutputStream.nullOutputStream());
    for (int i = 0; i < 200; i++) out.write(i);
    expect(862L, clock.ms);
    Connectivity.command(vm, "lossy");
    TrafficProfile lossy = Connectivity.profile(vm);
    expect(1000, lossy.rate(false));
    expect(1000, lossy.rate(true));
    expect(true, lossy.describe().contains("2.0% refused, 3.0% reset"));
    int rtt = lossy.rtt();
    expect(true, rtt >= 50 && rtt <= 250);
    expect(true, Connectivity.command(vm, "bandwidth -1").startsWith("error:"));
    expect(lossy, Connectivity.profile(vm));
    Connectivity.command(vm, "online");
    expect(30000, Connectivity.bandwidth(vm, true, 30000));
    expect(false, vm.network);
    expect(null, HarReplay.takeUnmatched(vm));
    Vm locked = new Vm(List.of(), "fixture");
    Connectivity.Profile.BLOCKED.initialize(locked);
    expect(true, Connectivity.command(locked, "3g").startsWith("error:"));
    expect(false, Connectivity.online(locked));
    Vm limited = new Vm(List.of(), "fixture");
    Connectivity.Profile.parse("bandwidth:64").blockedLaunch().initialize(limited);
    expect(64, Connectivity.bandwidth(limited, true, 30000));
    expect(true, Connectivity.active(limited) != null);
    expect(true, Connectivity.command(limited, "3g").startsWith("error: --no-network"));
    expect(false, limited.network);
    expect(false, Connectivity.online(limited));
    System.out.println("ART traffic profile checks passed");
  }
}
