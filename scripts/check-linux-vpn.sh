#!/bin/bash
# Unit check for dev.apksim.LinuxVpn (prefix validation, host-bit masking, capability & UID parsing, conflict detection,
# socket FD extraction, iproute2 batch / IPv6 rollback / teardown generation, resolv.conf formatting), plus a live
# TUN/protect/conflict-refusal/teardown check when run inside a Linux container with CAP_NET_ADMIN and /dev/net/tun.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
source "$ROOT/scripts/jdk.sh"
CP="$ROOT/work/apksim.jar:$(ls "$ROOT"/work/runtime/lib/*.jar | tr '\n' ':')"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/apksim-vpn-check.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT
cat > "$TMP/LinuxVpnCheck.java" <<'JAVA'
package dev.apksim;

import java.net.DatagramSocket;
import java.net.InetAddress;
import java.net.ServerSocket;
import java.net.Socket;
import java.nio.channels.DatagramChannel;
import java.nio.channels.SocketChannel;
import java.util.List;
import javax.net.ssl.SSLContext;
import javax.net.ssl.SSLSocketFactory;

public final class LinuxVpnCheck {
  private static int failures;

  private static void check(boolean cond, String label) {
    System.out.println((cond ? "ok   " : "FAIL ") + label);
    if (!cond) failures++;
  }

  private static void checkThrows(Runnable fn, String label) {
    try {
      fn.run();
      check(false, label + " (did not throw)");
    } catch (IllegalArgumentException expected) {
      check(true, label);
    }
  }

  private static void checkTls(SSLSocketFactory factory, String provider) throws Exception {
    try (ServerSocket server = new ServerSocket(0, 1, InetAddress.getLoopbackAddress());
         Socket raw = new Socket(server.getInetAddress(), server.getLocalPort());
         Socket peer = server.accept();
         Socket tls = factory.createSocket(raw, "localhost", server.getLocalPort(), true)) {
      int fd = LinuxVpn.socketFd(raw);
      check(fd >= 0 && LinuxVpn.socketFd(tls) == fd, provider + " layered TLS protects the original socket");
    }
    try (Socket direct = factory.createSocket()) {
      check(LinuxVpn.socketFd(direct) >= 0, provider + " supports protect before connect");
    }
  }

  public static void main(String[] args) throws Exception {
    InetAddress v4Addr = LinuxVpn.parseNumericAddress("172.19.0.1");
    InetAddress v4Dns = LinuxVpn.parseNumericAddress("172.19.0.2");
    InetAddress v6Addr = LinuxVpn.parseNumericAddress("fdfe:dcba:9876::1");
    InetAddress v6Dns = LinuxVpn.parseNumericAddress("fdfe:dcba:9876::2");

    check("172.19.0.1".equals(v4Addr.getHostAddress()), "parseNumericAddress IPv4");
    check(v6Addr.getHostAddress().startsWith("fdfe:dcba:9876"), "parseNumericAddress IPv6");
    checkThrows(() -> LinuxVpn.parseNumericAddress(""), "parseNumericAddress rejects empty");
    checkThrows(() -> LinuxVpn.parseNumericAddress("localhost"), "parseNumericAddress rejects hostname without DNS");

    LinuxVpn.checkPrefix(v4Addr, 0);
    LinuxVpn.checkPrefix(v4Addr, 32);
    LinuxVpn.checkPrefix(v6Addr, 0);
    LinuxVpn.checkPrefix(v6Addr, 128);
    check(true, "checkPrefix accepts boundary lengths");
    checkThrows(() -> LinuxVpn.checkPrefix(v4Addr, -1), "checkPrefix rejects IPv4 < 0");
    checkThrows(() -> LinuxVpn.checkPrefix(v4Addr, 33), "checkPrefix rejects IPv4 > 32");
    checkThrows(() -> LinuxVpn.checkPrefix(v6Addr, -1), "checkPrefix rejects IPv6 < 0");
    checkThrows(() -> LinuxVpn.checkPrefix(v6Addr, 129), "checkPrefix rejects IPv6 > 128");

    checkThrows(() -> LinuxVpn.addOrRemoveAddress(InetAddress.ofLiteral("127.0.0.1"), 8, true), "reject adding loopback");
    checkThrows(() -> LinuxVpn.addOrRemoveAddress(InetAddress.ofLiteral("::1"), 128, false), "reject removing loopback");
    try {
      LinuxVpn.addOrRemoveAddress(null, 0, true);
      check(false, "reject null address");
    } catch (NullPointerException expected) {
      check(true, "reject null address");
    }
    check(!LinuxVpn.addOrRemoveAddress(InetAddress.ofLiteral("0.0.0.0"), 0, true),
        "dynamic wildcard passes validation but has no active tunnel");

    check("172.19.0.1/30".equals(new LinuxVpn.Cidr(v4Addr, 30).format()), "Cidr.format keeps host bits");
    check("172.19.0.0/30".equals(new LinuxVpn.Cidr(v4Addr, 30).formatNetwork()), "Cidr.formatNetwork masks IPv4 host bits");
    check("10.128.0.0/9".equals(new LinuxVpn.Cidr(LinuxVpn.parseNumericAddress("10.255.0.1"), 9).formatNetwork()),
        "Cidr.formatNetwork masks non-octet IPv4 boundary");
    check("fdfe:dcba:9876:0:0:0:0:0/64".equals(new LinuxVpn.Cidr(v6Addr, 64).formatNetwork()),
        "Cidr.formatNetwork masks IPv6 host bits");

    check(!LinuxVpn.parseCapNetAdmin("Name:\tjava\nCapEff:\t0000000000000000\n"), "parseCapNetAdmin false on zero");
    check(LinuxVpn.parseCapNetAdmin("Name:\tjava\nCapEff:\t0000000000001000\n"), "parseCapNetAdmin true on bit 12");
    check(LinuxVpn.parseCapNetAdmin("Name:\tjava\nCapEff:\tffffffffffffffff\n"), "parseCapNetAdmin handles unsigned 64-bit");

    check(LinuxVpn.currentUid() >= 0, "currentUid returns non-negative kernel UID");

    check(LinuxVpn.findConflictingRulePref("0:\tfrom all lookup local\n32766:\tfrom all lookup main\n32767:\tfrom all lookup default\n") == -1,
        "findConflictingRulePref ignores standard Linux rules");
    check(LinuxVpn.findConflictingRulePref("0:\tfrom all lookup local\n100:\tfrom all fwmark 0x20000 lookup main\n") == 100,
        "findConflictingRulePref detects pref 100");
    check(LinuxVpn.findConflictingRulePref("105:\tfrom all uidrange 0-0 lookup main\n") == 105,
        "findConflictingRulePref detects pref 105");
    check(LinuxVpn.findConflictingRulePref("200:\tfrom all lookup 200\n") == 200,
        "findConflictingRulePref detects pref 200");
    check(!LinuxVpn.hasNonEmptyLines("  \n\t\n") && LinuxVpn.hasNonEmptyLines("default dev tun0\n"),
        "hasNonEmptyLines detects table routes");
    check(Boolean.FALSE.equals(LinuxVpn.isRouteTablePopulated(2, "Error: ipv4: FIB table does not exist.\nDump terminated\n")),
        "isRouteTablePopulated treats absent FIB table as empty");
    check(Boolean.FALSE.equals(LinuxVpn.isRouteTablePopulated(0, "")),
        "isRouteTablePopulated treats empty exit-0 output as empty");
    check(Boolean.TRUE.equals(LinuxVpn.isRouteTablePopulated(0, "default dev tun0 scope link\n")),
        "isRouteTablePopulated detects existing table routes");
    check(LinuxVpn.isRouteTablePopulated(1, "Permission denied") == null,
        "isRouteTablePopulated returns null on unexpected ip error");

    check(LinuxVpn.shouldExcludeSelf("com.example.vpn", null, List.of("com.example.vpn")),
        "shouldExcludeSelf true when own package disallowed");
    check(!LinuxVpn.shouldExcludeSelf("com.example.vpn", null, List.of("com.other.app")),
        "shouldExcludeSelf false when only other package disallowed");
    check(LinuxVpn.shouldExcludeSelf("com.example.vpn", List.of("com.other.app"), null),
        "shouldExcludeSelf true when allowlist omits own package");
    check(!LinuxVpn.shouldExcludeSelf("com.example.vpn", List.of("com.example.vpn"), null),
        "shouldExcludeSelf false when allowlist includes own package");

    var addrs = List.of(new LinuxVpn.Cidr(v4Addr, 30), new LinuxVpn.Cidr(v6Addr, 126));
    var routes = List.of(
        new LinuxVpn.Cidr(LinuxVpn.parseNumericAddress("0.0.0.0"), 0),
        new LinuxVpn.Cidr(LinuxVpn.parseNumericAddress("192.168.1.5"), 24),
        new LinuxVpn.Cidr(v4Dns, 32),
        new LinuxVpn.Cidr(LinuxVpn.parseNumericAddress("::"), 0));
    var excluded = List.of(
        new LinuxVpn.Cidr(LinuxVpn.parseNumericAddress("10.0.0.5"), 8),
        new LinuxVpn.Cidr(LinuxVpn.parseNumericAddress("fd00::1"), 8));

    String v4 = LinuxVpn.buildV4Batch("tun0", 1200, addrs, routes, excluded, -1);
    check(v4.contains("link set dev tun0 mtu 1200 up\n"), "v4 batch sets mtu and brings link up");
    check(v4.contains("addr replace 172.19.0.1/30 dev tun0\n"), "v4 batch adds IPv4 address");
    check(!v4.contains("fdfe:dcba:9876"), "v4 batch omits IPv6 addresses");
    check(!v4.contains("route flush"), "v4 setup batch does not flush foreign table 200");
    check(v4.contains("route replace 0.0.0.0/0 dev tun0 table 200\n"), "v4 batch installs default route in table 200");
    check(v4.contains("route replace 192.168.1.0/24 dev tun0 table 200\n"), "v4 batch masks route host bits");
    check(v4.contains("route replace throw 10.0.0.0/8 table 200\n"), "v4 batch installs masked throw exclusion");
    check(v4.contains("rule add pref 100 fwmark " + LinuxVpn.VPN_BYPASS_MARK + " lookup main\n"), "v4 batch adds fwmark bypass rule");
    check(!v4.contains("pref 105"), "v4 batch omits uidrange when excludeUid < 0");
    check(v4.contains("rule add pref 110 to 127.0.0.0/8 lookup main\n"), "v4 batch preserves loopback");
    check(v4.contains("rule add pref 120 lookup main suppress_prefixlength 0\n"), "v4 batch preserves local subnets");
    check(v4.contains("rule add pref 200 lookup 200\n"), "v4 batch directs traffic to table 200");

    String v4Self = LinuxVpn.buildV4Batch("tun0", 1400, addrs, routes, excluded, 0);
    check(v4Self.contains("rule add pref 105 uidrange 0-0 lookup main\n"), "v4 batch adds uidrange rule when own package excluded");

    String v4NoRoutes = LinuxVpn.buildV4Batch("tun0", 0, List.of(new LinuxVpn.Cidr(v4Addr, 30)), List.of(), List.of(), -1);
    check(v4NoRoutes.contains("mtu 1500 up\n"), "v4 batch defaults non-positive mtu to 1500");
    check(!v4NoRoutes.contains("rule add"), "v4 batch skips ip rules when no IPv4 routes");

    String v6 = LinuxVpn.buildV6Batch("tun0", addrs, routes, excluded, 1000);
    check(v6.contains("addr replace "), "v6 batch adds IPv6 address");
    check(!v6.contains("route flush"), "v6 setup batch does not flush foreign table 200");
    check(v6.contains("route replace throw fd00:0:0:0:0:0:0:0/8 table 200\n"), "v6 batch adds masked IPv6 throw exclusion");
    check(v6.contains("rule add pref 105 uidrange 1000-1000 lookup main\n"), "v6 batch adds uidrange rule when own package excluded");
    check(v6.contains("rule add pref 110 to ::1/128 lookup main\n"), "v6 batch preserves ::1");
    check("".equals(LinuxVpn.buildV6Batch("tun0", List.of(new LinuxVpn.Cidr(v4Addr, 30)), List.of(), List.of(), -1)),
        "v6 batch empty when no IPv6 addresses or routes");

    String v6Rollback = LinuxVpn.buildV6RollbackBatch("tun0", addrs, true);
    check(v6Rollback.contains("rule del pref 200\n") && v6Rollback.contains("rule del pref 105\n")
        && v6Rollback.contains("route flush table 200\n") && v6Rollback.contains("addr del "),
        "v6 rollback removes partial IPv6 rules, routes, and addresses");

    String teardown = LinuxVpn.buildTeardownRules(false);
    check(teardown.contains("rule del pref 200\n") && teardown.contains("rule del pref 100\n")
        && !teardown.contains("pref 105") && teardown.contains("route flush table 200\n"),
        "teardown without excludeSelf deletes owned rules and flushes table 200");
    check(LinuxVpn.buildTeardownRules(true).contains("rule del pref 105\n"),
        "teardown with excludeSelf deletes pref 105");

    check("nameserver 172.19.0.2\n".equals(LinuxVpn.formatResolvConf(List.of(v4Dns, v6Dns), false)),
        "resolv.conf omits IPv6 DNS when IPv6 inactive");
    check(LinuxVpn.formatResolvConf(List.of(v4Dns, v6Dns), true).contains("nameserver 172.19.0.2\n")
        && LinuxVpn.formatResolvConf(List.of(v4Dns, v6Dns), true).contains("fdfe:dcba:9876"),
        "resolv.conf includes IPv6 DNS when IPv6 active");

    try (Socket s = new Socket()) {
      check(LinuxVpn.socketFd(s) >= 0, "socketFd extracts fd from plain Socket");
    }
    checkTls((SSLSocketFactory) SSLSocketFactory.getDefault(), "JDK");
    SSLContext conscrypt = SSLContext.getInstance("TLS", org.conscrypt.Conscrypt.newProvider());
    conscrypt.init(null, null, null);
    checkTls(conscrypt.getSocketFactory(), "Conscrypt");
    try (SocketChannel sc = SocketChannel.open()) {
      check(LinuxVpn.socketFd(sc.socket()) >= 0, "socketFd extracts fd from SocketChannel.socket()");
    }
    try (DatagramSocket ds = new DatagramSocket()) {
      check(LinuxVpn.datagramSocketFd(ds) >= 0, "datagramSocketFd extracts fd from plain DatagramSocket");
    }
    try (DatagramChannel dc = DatagramChannel.open()) {
      check(LinuxVpn.datagramSocketFd(dc.socket()) >= 0, "datagramSocketFd extracts fd from DatagramChannel.socket()");
    }
    check(LinuxVpn.socketFd(null) == -1 && LinuxVpn.datagramSocketFd(null) == -1, "socketFd helpers reject null");

    if (LinuxVpn.available()) {
      try (Socket s = new Socket(); DatagramSocket ds = new DatagramSocket()) {
        check(LinuxVpn.protectSocket(s), "live protectSocket sets SO_MARK");
        check(LinuxVpn.protectDatagramSocket(ds), "live protectDatagramSocket sets SO_MARK");
      }
      var cfg = new LinuxVpn.Config(
          1280,
          true,
          List.of(new LinuxVpn.Cidr(v4Addr, 30)),
          List.of(new LinuxVpn.Cidr(LinuxVpn.parseNumericAddress("198.51.100.0"), 24)),
          List.of(),
          List.of(),
          false);
      int fd = LinuxVpn.openAndConfigureTun(cfg);
      check(fd >= 0, "live openAndConfigureTun opens TUN fd and configures interface");
      LinuxVpn.reset();
      check(!java.nio.file.Files.exists(java.nio.file.Path.of("/sys/class/net/tun0/tun_flags")),
          "reset removes the tunnel even with the test's descriptor still open");
      if (fd >= 0) LinuxVpn.closeQuietly(fd);
      int next = LinuxVpn.openAndConfigureTun(cfg);
      check(next >= 0, "next test can establish after reset");
      if (next >= 0) LinuxVpn.closeQuietly(next);
      LinuxVpn.teardown();
    } else {
      System.out.println("skip live TUN/protect check (requires Linux container with CAP_NET_ADMIN and /dev/net/tun)");
    }

    if (failures > 0) {
      System.err.println("LinuxVpnCheck: " + failures + " failure(s)");
      System.exit(1);
    }
    System.out.println("LinuxVpnCheck: all checks pass");
  }
}
JAVA
"$JDK/bin/javac" --release 22 -cp "$CP" -d "$TMP" "$TMP/LinuxVpnCheck.java"
# Conscrypt probes android.os.Build when present. This standalone JVM has no Robolectric sandbox.
CP="$(tr ':' '\n' <<<"$CP" | grep -v '/android-all-' | tr '\n' ':')"
"$JDK/bin/java" --enable-native-access=ALL-UNNAMED \
  --add-opens=java.base/java.io=ALL-UNNAMED \
  --add-opens=java.base/sun.security.ssl=ALL-UNNAMED \
  --add-opens=java.base/java.net=ALL-UNNAMED \
  --add-opens=java.base/sun.nio.ch=ALL-UNNAMED \
  -cp "$TMP:$CP" dev.apksim.LinuxVpnCheck
