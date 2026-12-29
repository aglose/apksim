package dev.apksim.art;

import dev.apksim.dex.DexFile;
import java.net.InetAddress;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.nio.file.Path;
import java.util.List;
import java.util.Map;
import java.util.Objects;

/** WifiManager and ConnectivityManager report the same simulated access point with different redactions. */
public final class WifiTest {
  private static void expect(Object want, Object got) {
    if (!Objects.equals(want, got)) throw new AssertionError("expected " + want + ", got " + got);
  }

  private static Object info(Vm vm, Object wifi) {
    return vm.call(wifi, "getConnectionInfo", "()Landroid/net/wifi/WifiInfo;");
  }

  private static Object scan(Vm vm, Object wifi) {
    return vm.call(wifi, "getScanResults", "()Ljava/util/List;");
  }

  private static void redacted(Vm vm, Object info) {
    expect("<unknown ssid>", vm.call(info, "getSSID", "()Ljava/lang/String;"));
    expect(-1, vm.call(info, "getNetworkId", "()I"));
    expect(null, vm.call(info, "getInformationElements", "()Ljava/util/List;"));
  }

  private static Object link(Vm vm, Object manager, Object network) {
    return vm.call(manager, "getLinkProperties", "(Landroid/net/Network;)Landroid/net/LinkProperties;", network);
  }

  private static List<?> dns(Vm vm, Object link) {
    return (List<?>) vm.call(link, "getDnsServers", "()Ljava/util/List;");
  }

  private static void leases() {
    Vm vm = new Vm(List.of(), "fixture");
    // Both radios report connected, but no host traffic is allowed.
    Connectivity.Profile.ONLINE.blockedLaunch("true,true,false,-50").initialize(vm);
    Object wifi = vm.framework.context.instance(Connectivity.WIFI);
    Object manager = vm.framework.context.instance(Connectivity.MANAGER);
    Object[] networks = (Object[]) vm.call(manager, "getAllNetworks", "()[Landroid/net/Network;");
    expect(2, networks.length);
    Object wlan = link(vm, manager, networks[0]);
    Object router = vm.call(wlan, "getDhcpServerAddress", "()Ljava/net/Inet4Address;");
    expect(List.of(router), dns(vm, wlan));
    int address = ByteBuffer.wrap(((InetAddress) router).getAddress()).order(ByteOrder.LITTLE_ENDIAN).getInt();
    Object lease = vm.call(wifi, "getDhcpInfo", "()Landroid/net/DhcpInfo;");
    var primary = DexFile.fieldRef("Landroid/net/DhcpInfo;", "I", "dns1");
    expect(address, vm.get(primary, lease));
    expect(0, vm.get(DexFile.fieldRef("Landroid/net/DhcpInfo;", "I", "dns2"), lease));
    vm.call(wlan, "clear", "()V");
    expect(List.of(router), dns(vm, link(vm, manager, networks[0])));

    Object mobile = link(vm, manager, networks[1]);
    expect("rmnet0", vm.call(mobile, "getInterfaceName", "()Ljava/lang/String;"));
    expect(null, vm.call(mobile, "getDhcpServerAddress", "()Ljava/net/Inet4Address;"));
    expect(List.of(router), dns(vm, mobile));
    Connectivity.command(vm, "wifi off");
    expect(null, link(vm, manager, networks[0]));
    expect(List.of(router), dns(vm, link(vm, manager, Connectivity.active(vm))));
    expect(0, vm.get(primary, vm.call(wifi, "getDhcpInfo", "()Landroid/net/DhcpInfo;")));
    expect(address, vm.get(primary, lease)); // the old lease stays a snapshot
    Connectivity.command(vm, "offline");
    expect(null, link(vm, manager, networks[1]));
    expect(false, Connectivity.online(vm));
  }

  public static void main(String[] args) throws Exception {
    leases();
    var manifest = Apk.read(Path.of("testapks/keyboard-fixture/keyboard-fixture.apk")).manifest();
    for (String permission : List.of("ACCESS_NETWORK_STATE", "ACCESS_WIFI_STATE", "ACCESS_FINE_LOCATION", "ACCESS_COARSE_LOCATION")) {
      manifest.startTag("uses-permission", Map.of("android:name", "android.permission." + permission));
      manifest.endTag("uses-permission");
    }
    Vm vm = new Vm(List.of(), manifest.packageName());
    Framework app = vm.framework;
    app.manifest = manifest;
    app.launch("Landroid/app/Activity;");
    Object wifi = app.context.instance(Connectivity.WIFI);
    Object before = info(vm, wifi);
    expect(0, vm.call(before, "getCurrentSecurityType", "()I"));
    redacted(vm, before);
    expect(0, vm.call(scan(vm, wifi), "size", "()I"));
    expect("ok", app.command("permission grant ACCESS_COARSE_LOCATION"));
    redacted(vm, info(vm, wifi));
    expect(0, vm.call(scan(vm, wifi), "size", "()I"));
    expect("ok", app.command("permission grant ACCESS_FINE_LOCATION"));
    redacted(vm, before);
    Object connected = info(vm, wifi);
    expect(0, vm.call(connected, "getNetworkId", "()I"));
    expect(1, vm.call(vm.call(connected, "getInformationElements", "()Ljava/util/List;"), "size", "()I"));
    redacted(vm, vm.call(connected, "makeCopy", "(J)Landroid/net/wifi/WifiInfo;", 1L));
    Object manager = app.context.instance(Connectivity.MANAGER);
    Object caps = vm.call(manager, "getNetworkCapabilities", "(Landroid/net/Network;)Landroid/net/NetworkCapabilities;", Connectivity.active(vm));
    redacted(vm, vm.call(caps, "getTransportInfo", "()Landroid/net/TransportInfo;"));
    Object results = scan(vm, wifi);
    expect(1, vm.call(results, "size", "()I"));
    Object found = vm.call(results, "get", "(I)Ljava/lang/Object;", 0);
    String result = "Landroid/net/wifi/ScanResult;";
    expect(vm.call(connected, "getSSID", "()Ljava/lang/String;"), "\"" + vm.get(DexFile.fieldRef(result, "Ljava/lang/String;", "SSID"), found) + "\"");
    expect(vm.call(connected, "getBSSID", "()Ljava/lang/String;"), vm.get(DexFile.fieldRef(result, "Ljava/lang/String;", "BSSID"), found));
    expect(vm.call(connected, "getFrequency", "()I"), vm.get(DexFile.fieldRef(result, "I", "frequency"), found));
    expect(vm.call(connected, "getWifiStandard", "()I"), vm.call(found, "getWifiStandard", "()I"));
    expect(1, vm.call(vm.call(found, "getInformationElements", "()Ljava/util/List;"), "size", "()I"));
    expect(0, ((int[]) vm.call(found, "getSecurityTypes", "()[I"))[0]);
    for (int threshold : new int[]{-88, -77, -66, -55}) {
      int upper = (int) vm.call(wifi, "calculateSignalLevel", "(I)I", threshold);
      expect(upper - 1, vm.call(wifi, "calculateSignalLevel", "(I)I", threshold - 1));
    }
    Connectivity.command(vm, "wifi signal -70");
    expect(-70, vm.call(info(vm, wifi), "getRssi", "()I"));
    expect(-50, vm.call(connected, "getRssi", "()I"));
    var level = DexFile.fieldRef(result, "I", "level");
    expect(-50, vm.get(level, found));
    expect(-70, vm.get(level, vm.call(scan(vm, wifi), "get", "(I)Ljava/lang/Object;", 0)));
    expect("ok", app.command("permission revoke ACCESS_FINE_LOCATION"));
    redacted(vm, info(vm, wifi));
    expect(0, vm.call(scan(vm, wifi), "size", "()I"));
    app.context.permissions.installGrants();
    expect("ok", app.command("location none"));
    redacted(vm, info(vm, wifi));
    expect(0, vm.call(scan(vm, wifi), "size", "()I"));
    expect("ok", app.command("location 0,0"));
    expect(1, vm.call(scan(vm, wifi), "size", "()I"));
    Connectivity.command(vm, "wifi off");
    expect(0, vm.call(scan(vm, wifi), "size", "()I"));
    redacted(vm, info(vm, wifi));
    expect(-1, vm.call(info(vm, wifi), "getCurrentSecurityType", "()I"));
    System.out.println("Guest Wi-Fi checks passed");
  }
}
