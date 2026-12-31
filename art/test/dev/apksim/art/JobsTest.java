package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import java.net.ConnectException;
import java.net.InetSocketAddress;
import java.net.UnknownHostException;
import java.util.List;

/** ConnectivityManager on and off the network (its callbacks are in the java-core fixture), and what JobInfo reports and refuses. */
public final class JobsTest {
  private static final String BUILDER = Jobs.BUILDER, INFO = Jobs.INFO;

  private static void expect(Object expected, Object actual) {
    if (!java.util.Objects.equals(expected, actual)) throw new AssertionError("expected " + expected + ", got " + actual);
  }

  // A simulated network is visible to Android even when the launch forbids every host connection.
  private static void blockedLaunch() throws Exception {
    Vm vm = new Vm(List.of(), "blocked");
    var profile = Connectivity.Profile.ONLINE.blockedLaunch();
    profile.initialize(vm);
    vm.framework.launch("Landroid/app/Activity;");
    Object manager = vm.framework.context.instance(Connectivity.MANAGER);
    Object wifi = vm.framework.context.instance(Connectivity.WIFI);
    Object network = vm.call(manager, "getActiveNetwork", "()" + Connectivity.NETWORK);
    expect(true, network != null);
    expect(0, vm.call(manager, "isActiveNetworkMetered", "()Z"));
    expect(1, vm.call(wifi, "isWifiEnabled", "()Z"));
    expect("1\n", DeviceSettings.shell(vm, List.of("settings", "get", "global", "wifi_on")));
    Connectivity.command(vm, "wifi signal -71");
    Object caps = vm.call(manager, "getNetworkCapabilities", "(Landroid/net/Network;)Landroid/net/NetworkCapabilities;", network);
    expect(-71, vm.call(caps, "getSignalStrength", "()I"));
    expect(1, vm.call(caps, "hasTransport", "(I)Z", 1));
    Connectivity.command(vm, "reconnect");
    expect(false, vm.networkAllowed);
    expect(false, vm.network);
    expect(false, Connectivity.online(vm));
    expect(false, Connectivity.track(vm, new Object()));
    Obj builder = vm.construct(BUILDER, "(ILandroid/content/ComponentName;)V", 7, Component.peer(new Component("blocked", "blocked.Work")));
    vm.call(builder, "setRequiredNetworkType", "(I)" + BUILDER, 1);
    Obj scheduler = vm.allocate(Jobs.SCHEDULER);
    expect(1, vm.call(scheduler, "schedule", "(" + INFO + ")I", vm.call(builder, "build", "()" + INFO)));
    expect(6, vm.call(scheduler, "getPendingJobReason", "(I)I", 7)); // still waiting for network access
    try { GuestNet.addresses(vm, "blocked.invalid"); throw new AssertionError("allowed DNS"); }
    catch (UnknownHostException expected) { }
    try (GuestSocket socket = new GuestSocket(vm)) {
      socket.connect(InetSocketAddress.createUnresolved("blocked.invalid", 443));
      throw new AssertionError("allowed TCP");
    } catch (ConnectException expected) {
      expect(true, expected.getMessage().contains("ENETUNREACH"));
    }
    Connectivity.command(vm, "offline");
    expect(null, Connectivity.active(vm));
    expect(null, vm.call(manager, "getNetworkCapabilities", "(Landroid/net/Network;)Landroid/net/NetworkCapabilities;", network));
    expect(true, Connectivity.command(vm, "online").startsWith("error: --no-network"));
    expect(null, Connectivity.active(vm));
    expect(false, vm.network);

    // A restart creates a fresh guest from the launch profile, including its traffic restriction.
    Vm next = new Vm(List.of(), "blocked");
    profile.initialize(next);
    expect(true, Connectivity.active(next) != null);
    expect(false, next.network);
    expect(false, next.networkAllowed);
  }

  private static void networkTypes(Vm vm) {
    String network = "Landroid/net/NetworkRequest;";
    Obj builder = vm.construct(BUILDER, "(I" + Component.TYPE + ")V", 9, Component.peer(new Component("fixture", "fixture.Work")));
    for (int type : new int[]{1, 2, 3, 4, 0}) {
      vm.call(builder, "setRequiredNetworkType", "(I)" + BUILDER, type);
      Object job = vm.call(builder, "build", "()" + INFO);
      Object request = vm.call(job, "getRequiredNetwork", "()" + network);
      if (type == 0) expect(null, request);
      else {
        expect(1, vm.call(request, "hasCapability", "(I)Z", 12)); // internet
        expect(1, vm.call(request, "hasCapability", "(I)Z", 16)); // validated
        expect(type == 2 ? 1 : 0, vm.call(request, "hasCapability", "(I)Z", 11));
        expect(type == 3 ? 1 : 0, vm.call(request, "hasCapability", "(I)Z", 18));
        expect(type == 4 ? 1 : 0, vm.call(request, "hasTransport", "(I)Z", 0));
      }
      vm.call(builder, "setRequiredNetwork", "(" + network + ")" + BUILDER, request);
      expect(type, vm.call(vm.call(builder, "build", "()" + INFO), "getNetworkType", "()I"));
    }
  }

  public static void main(String[] args) throws Exception {
    blockedLaunch();
    Vm vm = new Vm(List.of(), "fixture");
    vm.framework.launch("Landroid/app/Activity;");
    networkTypes(vm);
    Obj manager = (Obj) vm.call(vm.framework.app, "getSystemService", "(Ljava/lang/String;)Ljava/lang/Object;", "connectivity");
    Object network = vm.call(manager, "getActiveNetwork", "()" + Connectivity.NETWORK);
    Object can = vm.call(manager, "getNetworkCapabilities", "(" + Connectivity.NETWORK + ")" + "Landroid/net/NetworkCapabilities;", network);
    expect(1, vm.call(can, "hasCapability", "(I)Z", 12));
    expect(1, vm.call(can, "hasTransport", "(I)Z", 1));
    expect(0, vm.call(can, "hasTransport", "(I)Z", 0));
    expect(0, vm.call(manager, "isActiveNetworkMetered", "()Z"));
    Obj wifi = vm.framework.context.instance(Connectivity.WIFI);
    Object original = vm.call(wifi, "getConnectionInfo", "()Landroid/net/wifi/WifiInfo;");
    expect(-50, vm.call(original, "getRssi", "()I"));
    Connectivity.command(vm, "wifi signal level 2");
    expect(-71, vm.call(vm.call(wifi, "getConnectionInfo", "()Landroid/net/wifi/WifiInfo;"), "getRssi", "()I"));
    expect(-50, vm.call(original, "getRssi", "()I")); // existing objects are snapshots
    expect(true, Connectivity.command(vm, "wifi signal level 5").startsWith("error:"));
    java.net.Socket socket = new java.net.Socket(); // unconnected, never contacts a host
    expect(true, Connectivity.track(vm, socket));
    Connectivity.command(vm, "cellular on");
    expect(false, socket.isClosed()); // Wi-Fi still default
    expect(2, ((Object[]) vm.call(manager, "getAllNetworks", "()[Landroid/net/Network;")).length);
    expect(network, Connectivity.active(vm));
    Connectivity.command(vm, "wifi off");
    expect(true, socket.isClosed());
    Object mobile = Connectivity.active(vm);
    expect(1, vm.call(manager, "isActiveNetworkMetered", "()Z"));
    expect(0, vm.call(wifi, "isWifiEnabled", "()Z"));
    Object cell = vm.call(manager, "getNetworkCapabilities", "(Landroid/net/Network;)Landroid/net/NetworkCapabilities;", mobile);
    expect(1, vm.call(cell, "hasTransport", "(I)Z", 0));
    expect(0, vm.call(cell, "hasCapability", "(I)Z", 11));
    Connectivity.command(vm, "offline");
    expect(false, vm.network);
    Connectivity.command(vm, "airplane-off");
    expect(mobile, Connectivity.active(vm));
    Connectivity.command(vm, "mobile off");
    Connectivity.command(vm, "online");
    expect(false, vm.network); // both radios remain off
    expect(null, vm.call(manager, "getActiveNetwork", "()" + Connectivity.NETWORK));
    expect(null, vm.call(manager, "getActiveNetworkInfo", "()" + "Landroid/net/NetworkInfo;"));

    Obj builder = vm.construct(BUILDER, "(ILandroid/content/ComponentName;)V", 7, Component.peer(new Component("fixture", "fixture.Work")));
    vm.call(builder, "setRequiresCharging", "(Z)" + BUILDER, 1);
    vm.call(builder, "setRequiredNetworkType", "(I)" + BUILDER, 1);
    vm.call(builder, "setPeriodic", "(J)" + BUILDER, 1000L);
    Object info = vm.call(builder, "build", "()" + INFO);
    expect(1, vm.call(info, "isRequireCharging", "()Z"));
    expect(900_000L, vm.call(info, "getIntervalMillis", "()J"));
    expect(30_000L, vm.call(info, "getInitialBackoffMillis", "()J"));
    Obj scheduler = vm.allocate(Jobs.SCHEDULER);
    expect(1, vm.call(scheduler, "schedule", "(" + INFO + ")I", info));
    expect(6, vm.call(scheduler, "getPendingJobReason", "(I)I", 7)); // the network it asked for
    Connectivity.command(vm, "wifi on");
    expect(true, vm.network);
    expect(9, vm.call(scheduler, "getPendingJobReason", "(I)I", 7));
    vm.call(scheduler, "cancel", "(I)V", 7);
    expect(null, vm.call(scheduler, "getPendingJob", "(I)" + INFO, 7));
    vm.call(builder, "setMinimumLatency", "(J)" + BUILDER, 5L);
    try {
      vm.call(builder, "build", "()" + INFO);
      throw new AssertionError("a periodic job took a latency");
    } catch (Vm.Thrown expected) { }
    Vm paused = new Vm(List.of(), "paused");
    Connectivity.Profile.OFFLINE.initialize(paused);
    paused.framework.launch("Landroid/app/Activity;");
    expect(false, Connectivity.online(paused));
    expect(null, Connectivity.active(paused));
    expect(false, Connectivity.track(paused, new Object()));
    expect(true, Connectivity.radios(paused).airplane());
    Connectivity.command(paused, "online");
    expect(true, Connectivity.online(paused));
    expect(1, Connectivity.radios(paused).transport());
    expect(true, Connectivity.active(paused) != null);

    Vm offline = new Vm(List.of(), "offline");
    Connectivity.Profile.BLOCKED.initialize(offline);
    expect(true, Connectivity.radios(offline).airplane());
    expect(true, Connectivity.radios(offline).wifi());
    expect(null, Connectivity.active(offline));
    for (String command : List.of("wifi on", "mobile toggle", "airplane-off", "online")) {
      expect(true, Connectivity.command(offline, command).startsWith("error:"));
      expect(false, offline.network);
      expect(null, Connectivity.active(offline));
    }
    System.out.println("job and connectivity checks passed");
  }
}
