package dev.apksim;

import android.app.Application;
import android.content.Context;
import android.content.Intent;
import android.content.pm.PackageManager;
import android.net.IpPrefix;
import android.net.LinkAddress;
import android.net.Network;
import android.net.RouteInfo;
import android.net.VpnService;
import android.os.ParcelFileDescriptor;
import java.io.FileDescriptor;
import java.io.IOException;
import java.lang.foreign.Arena;
import java.lang.foreign.FunctionDescriptor;
import java.lang.foreign.Linker;
import java.lang.foreign.MemoryLayout;
import java.lang.foreign.MemorySegment;
import java.lang.foreign.StructLayout;
import java.lang.foreign.ValueLayout;
import java.lang.invoke.MethodHandle;
import java.lang.invoke.VarHandle;
import java.lang.reflect.Method;
import java.net.DatagramSocket;
import java.net.Inet4Address;
import java.net.Inet6Address;
import java.net.InetAddress;
import java.net.Socket;
import java.net.UnknownHostException;
import java.nio.charset.StandardCharsets;
import java.nio.file.DirectoryStream;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.ArrayList;
import java.util.List;
import java.util.Set;
import java.util.concurrent.atomic.AtomicBoolean;
import javax.net.ssl.SSLSocket;
import org.robolectric.RuntimeEnvironment;
import org.robolectric.annotation.Implementation;
import org.robolectric.annotation.Implements;
import org.robolectric.annotation.RealObject;
import org.robolectric.shadows.ShadowVpnService;
import org.robolectric.util.ReflectionHelpers;

/**
 * Linux TUN implementation of {@link VpnService} for Docker / Podman runs (requires {@code --cap-add=NET_ADMIN}
 * and {@code --device /dev/net/tun}; do not combine with {@code --network host}).
 *
 * <p>{@code VpnService.prepare()} returns {@code null} (pre-authorized). {@code VpnService.Builder.establish()}
 * reads the real {@link VpnService.Builder} state, refuses to overwrite foreign tunnels or policy rules in the
 * network namespace, opens {@code /dev/net/tun} ({@code IFF_TUN | IFF_NO_PI}), brings up the kernel TUN interface
 * with the requested addresses, MTU, routes, and DNS, installs Linux policy-routing rules so unmarked traffic routes
 * into the TUN while {@code VpnService.protect(fd)} marks outbound proxy sockets with {@code SO_MARK = 0x20000} so
 * they bypass the TUN via the {@code main} routing table, and returns a real {@link ParcelFileDescriptor} whose
 * {@code detachFd()} hands the kernel TUN descriptor to the VPN engine.
 */
public final class LinuxVpn {
  private LinuxVpn() {}

  // Linux asm-generic (x86_64 / arm64) constants for /dev/net/tun and SO_MARK.
  static final String TUN_DEVICE = "/dev/net/tun";
  private static final int O_RDWR = 2;
  private static final int O_NONBLOCK = 2048;
  private static final int O_CLOEXEC = 524288;
  private static final int SOL_SOCKET = 1;
  private static final int SO_MARK = 36;
  private static final long TUNSETIFF = 0x400454caL;
  private static final short IFF_TUN = 0x0001;
  private static final short IFF_NO_PI = 0x1000;
  private static final int IFREQ_SIZE = 40;
  private static final int IFR_FLAGS_OFFSET = 16;
  private static final int CAP_NET_ADMIN_BIT = 12;

  static final int VPN_BYPASS_MARK = 0x20000;
  static final int VPN_ROUTE_TABLE = 200;
  static final int RULE_PREF_BYPASS_MARK = 100;
  static final int RULE_PREF_EXCLUDE_SELF_UID = 105;
  static final int RULE_PREF_LOOPBACK = 110;
  static final int RULE_PREF_MAIN_SPECIFIC = 120;
  static final int RULE_PREF_VPN_TABLE = 200;
  static final Set<Integer> OWNED_RULE_PREFS = Set.of(
      RULE_PREF_BYPASS_MARK,
      RULE_PREF_EXCLUDE_SELF_UID,
      RULE_PREF_LOOPBACK,
      RULE_PREF_MAIN_SPECIFIC,
      RULE_PREF_VPN_TABLE);

  private static final Path RESOLV_CONF = Path.of("/etc/resolv.conf");
  private static final Path SYS_CLASS_NET = Path.of("/sys/class/net");
  private static final Object LOCK = new Object();
  private static final AtomicBoolean PROTECT_ERROR_LOGGED = new AtomicBoolean();

  private static volatile boolean cleanupHooksRegistered;
  private static String activeInterface;
  private static boolean activeHasIpv4Rules;
  private static boolean activeHasIpv6;
  private static boolean activeExcludeSelf;
  private static byte[] savedResolvConf;
  private static boolean resolvConfModified;

  private static MethodHandle openFn;
  private static MethodHandle ioctlFn;
  private static MethodHandle setsockoptFn;
  private static MethodHandle closeFn;
  private static MethodHandle getuidFn;
  private static StructLayout callStateLayout;
  private static VarHandle errnoHandle;

  record Cidr(InetAddress address, int prefixLength) {
    Cidr {
      checkPrefix(address, prefixLength);
    }
    boolean isIpv4() { return address instanceof Inet4Address; }
    boolean isIpv6() { return address instanceof Inet6Address; }
    /** Interface address form, preserving host bits (e.g. {@code 172.19.0.1/30}). */
    String format() { return address.getHostAddress() + "/" + prefixLength; }
    /** Masked network prefix form for {@code ip route}, zeroing host bits (e.g. {@code 172.19.0.0/30}). */
    String formatNetwork() {
      byte[] raw = address.getAddress();
      int fullBytes = prefixLength / 8;
      int remBits = prefixLength % 8;
      if (fullBytes < raw.length) {
        if (remBits > 0) {
          raw[fullBytes] &= (byte) (0xff << (8 - remBits));
          fullBytes++;
        }
        for (int i = fullBytes; i < raw.length; i++) {
          raw[i] = 0;
        }
      }
      try {
        return InetAddress.getByAddress(raw).getHostAddress() + "/" + prefixLength;
      } catch (UnknownHostException e) {
        throw new IllegalStateException(e);
      }
    }
  }

  record Config(
      int mtu,
      boolean blocking,
      List<Cidr> addresses,
      List<Cidr> routes,
      List<Cidr> excludedRoutes,
      List<InetAddress> dnsServers,
      boolean excludeSelf) {}

  static boolean isContainer() {
    return Files.exists(Path.of("/.dockerenv")) || Files.exists(Path.of("/run/.containerenv"));
  }

  static boolean parseCapNetAdmin(String procStatus) {
    if (procStatus == null) return false;
    for (String line : procStatus.split("\n")) {
      if (line.startsWith("CapEff:")) {
        String hex = line.substring("CapEff:".length()).trim();
        try {
          long capEff = Long.parseUnsignedLong(hex, 16);
          return (capEff & (1L << CAP_NET_ADMIN_BIT)) != 0;
        } catch (NumberFormatException ignored) {
          return false;
        }
      }
    }
    return false;
  }

  static boolean hasCapNetAdmin() {
    try {
      return parseCapNetAdmin(Files.readString(Path.of("/proc/self/status"), StandardCharsets.US_ASCII));
    } catch (IOException e) {
      return false;
    }
  }

  /**
   * Returns the real Linux kernel UID via libc {@code getuid()} (not {@code /proc/self/status}, whose {@code Uid:}
   * line is rewritten by {@code devicepaths.c} to the simulated Android app UID).
   */
  static int currentUid() {
    initNative();
    try {
      return (int) getuidFn.invokeExact();
    } catch (Throwable e) {
      return -1;
    }
  }

  static boolean available() {
    String prop = System.getProperty("apksim.vpn");
    if (HostOs.MAC || Boolean.getBoolean("apksim.beamSandbox") || "false".equals(prop)) return false;
    if (!isContainer()) return false;
    return Files.exists(Path.of(TUN_DEVICE)) && hasCapNetAdmin();
  }

  static void checkPrefix(InetAddress address, int prefixLength) {
    if (address == null) throw new IllegalArgumentException("Null address");
    int max = address instanceof Inet4Address ? 32 : 128;
    if (prefixLength < 0 || prefixLength > max) {
      throw new IllegalArgumentException("Invalid prefix length " + prefixLength + " for " + address.getHostAddress());
    }
  }

  /** Parses a numeric IPv4 or IPv6 literal without DNS resolution (matching Android VpnService.Builder). */
  static InetAddress parseNumericAddress(String address) {
    if (address == null || address.isEmpty()) throw new IllegalArgumentException("Empty address");
    return InetAddress.ofLiteral(address);
  }

  /**
   * Returns the first owned rule preference ({@code 100}, {@code 105}, {@code 110}, {@code 120}, {@code 200}) found
   * in {@code ip rule show} output, or {@code -1} if none conflict.
   */
  static int findConflictingRulePref(String ruleOutput) {
    if (ruleOutput == null || ruleOutput.isEmpty()) return -1;
    for (String line : ruleOutput.split("\n")) {
      String trimmed = line.trim();
      int colon = trimmed.indexOf(':');
      if (colon <= 0) continue;
      try {
        int pref = Integer.parseInt(trimmed.substring(0, colon));
        if (OWNED_RULE_PREFS.contains(pref)) return pref;
      } catch (NumberFormatException ignored) {
      }
    }
    return -1;
  }

  static boolean hasNonEmptyLines(String output) {
    return output != null && !output.trim().isEmpty();
  }

  /**
   * Interprets {@code ip [-4|-6] route show table N}: exit 2 with {@code FIB table does not exist} means the table has
   * never been created yet (empty), exit 0 with lines means foreign routes exist, and other errors return {@code null}
   * (unknown / failed query).
   */
  static Boolean isRouteTablePopulated(int exitCode, String output) {
    if (exitCode == 0) return hasNonEmptyLines(output);
    if (output != null && output.contains("FIB table does not exist")) return Boolean.FALSE;
    return null;
  }

  static boolean shouldExcludeSelf(String ownPackage, List<String> allowedApps, List<String> disallowedApps) {
    if (ownPackage == null || ownPackage.isEmpty()) return false;
    if (disallowedApps != null && disallowedApps.contains(ownPackage)) return true;
    return allowedApps != null && !allowedApps.isEmpty() && !allowedApps.contains(ownPackage);
  }

  static String buildV4Batch(
      String ifname,
      int mtu,
      List<Cidr> addresses,
      List<Cidr> routes,
      List<Cidr> excludedRoutes,
      int excludeUid) {
    int effectiveMtu = mtu > 0 ? mtu : 1500;
    StringBuilder batch = new StringBuilder();
    batch.append("link set dev ").append(ifname).append(" mtu ").append(effectiveMtu).append(" up\n");

    for (Cidr c : addresses) {
      if (c.isIpv4()) {
        batch.append("addr replace ").append(c.format()).append(" dev ").append(ifname).append('\n');
      }
    }

    boolean hasV4Route = false;
    for (Cidr r : routes) {
      if (r.isIpv4()) {
        hasV4Route = true;
        batch.append("route replace ").append(r.formatNetwork()).append(" dev ").append(ifname)
            .append(" table ").append(VPN_ROUTE_TABLE).append('\n');
      }
    }
    for (Cidr e : excludedRoutes) {
      if (e.isIpv4()) {
        batch.append("route replace throw ").append(e.formatNetwork())
            .append(" table ").append(VPN_ROUTE_TABLE).append('\n');
      }
    }

    if (hasV4Route) {
      batch.append("rule add pref ").append(RULE_PREF_BYPASS_MARK)
          .append(" fwmark ").append(VPN_BYPASS_MARK).append(" lookup main\n");
      if (excludeUid >= 0) {
        batch.append("rule add pref ").append(RULE_PREF_EXCLUDE_SELF_UID)
            .append(" uidrange ").append(excludeUid).append('-').append(excludeUid).append(" lookup main\n");
      }
      batch.append("rule add pref ").append(RULE_PREF_LOOPBACK)
          .append(" to 127.0.0.0/8 lookup main\n");
      batch.append("rule add pref ").append(RULE_PREF_MAIN_SPECIFIC)
          .append(" lookup main suppress_prefixlength 0\n");
      batch.append("rule add pref ").append(RULE_PREF_VPN_TABLE)
          .append(" lookup ").append(VPN_ROUTE_TABLE).append('\n');
    }
    return batch.toString();
  }

  static String buildV6Batch(
      String ifname,
      List<Cidr> addresses,
      List<Cidr> routes,
      List<Cidr> excludedRoutes,
      int excludeUid) {
    boolean hasV6Addr = false;
    boolean hasV6Route = false;
    for (Cidr c : addresses) {
      if (c.isIpv6()) { hasV6Addr = true; break; }
    }
    for (Cidr r : routes) {
      if (r.isIpv6()) { hasV6Route = true; break; }
    }
    if (!hasV6Addr && !hasV6Route) return "";

    StringBuilder batch = new StringBuilder();
    for (Cidr c : addresses) {
      if (c.isIpv6()) {
        batch.append("addr replace ").append(c.format()).append(" dev ").append(ifname).append('\n');
      }
    }
    for (Cidr r : routes) {
      if (r.isIpv6()) {
        batch.append("route replace ").append(r.formatNetwork()).append(" dev ").append(ifname)
            .append(" table ").append(VPN_ROUTE_TABLE).append('\n');
      }
    }
    for (Cidr e : excludedRoutes) {
      if (e.isIpv6()) {
        batch.append("route replace throw ").append(e.formatNetwork())
            .append(" table ").append(VPN_ROUTE_TABLE).append('\n');
      }
    }
    if (hasV6Route) {
      batch.append("rule add pref ").append(RULE_PREF_BYPASS_MARK)
          .append(" fwmark ").append(VPN_BYPASS_MARK).append(" lookup main\n");
      if (excludeUid >= 0) {
        batch.append("rule add pref ").append(RULE_PREF_EXCLUDE_SELF_UID)
            .append(" uidrange ").append(excludeUid).append('-').append(excludeUid).append(" lookup main\n");
      }
      batch.append("rule add pref ").append(RULE_PREF_LOOPBACK)
          .append(" to ::1/128 lookup main\n");
      batch.append("rule add pref ").append(RULE_PREF_MAIN_SPECIFIC)
          .append(" lookup main suppress_prefixlength 0\n");
      batch.append("rule add pref ").append(RULE_PREF_VPN_TABLE)
          .append(" lookup ").append(VPN_ROUTE_TABLE).append('\n');
    }
    return batch.toString();
  }

  static String buildV6RollbackBatch(String ifname, List<Cidr> addresses, boolean excludeSelf) {
    StringBuilder batch = new StringBuilder(buildTeardownRules(excludeSelf));
    for (Cidr c : addresses) {
      if (c.isIpv6()) {
        batch.append("addr del ").append(c.format()).append(" dev ").append(ifname).append('\n');
      }
    }
    return batch.toString();
  }

  static String buildTeardownRules(boolean excludeSelf) {
    StringBuilder sb = new StringBuilder();
    sb.append("rule del pref ").append(RULE_PREF_VPN_TABLE).append('\n');
    sb.append("rule del pref ").append(RULE_PREF_MAIN_SPECIFIC).append('\n');
    sb.append("rule del pref ").append(RULE_PREF_LOOPBACK).append('\n');
    if (excludeSelf) {
      sb.append("rule del pref ").append(RULE_PREF_EXCLUDE_SELF_UID).append('\n');
    }
    sb.append("rule del pref ").append(RULE_PREF_BYPASS_MARK).append('\n');
    sb.append("route flush table ").append(VPN_ROUTE_TABLE).append('\n');
    return sb.toString();
  }

  static String formatResolvConf(List<InetAddress> dnsServers, boolean allowIpv6) {
    StringBuilder content = new StringBuilder();
    for (InetAddress dns : dnsServers) {
      if (dns instanceof Inet4Address || (allowIpv6 && dns instanceof Inet6Address)) {
        content.append("nameserver ").append(dns.getHostAddress()).append('\n');
      }
    }
    return content.toString();
  }

  private static synchronized void initNative() {
    if (openFn != null) return;
    Linker linker = Linker.nativeLinker();
    callStateLayout = Linker.Option.captureStateLayout();
    errnoHandle = callStateLayout.varHandle(MemoryLayout.PathElement.groupElement("errno"));
    Linker.Option captureErrno = Linker.Option.captureCallState("errno");

    openFn = linker.downcallHandle(
        linker.defaultLookup().find("open").orElseThrow(),
        FunctionDescriptor.of(ValueLayout.JAVA_INT, ValueLayout.ADDRESS, ValueLayout.JAVA_INT, ValueLayout.JAVA_INT),
        Linker.Option.firstVariadicArg(2), captureErrno);
    ioctlFn = linker.downcallHandle(
        linker.defaultLookup().find("ioctl").orElseThrow(),
        FunctionDescriptor.of(ValueLayout.JAVA_INT, ValueLayout.JAVA_INT, ValueLayout.JAVA_LONG, ValueLayout.ADDRESS),
        Linker.Option.firstVariadicArg(2), captureErrno);
    setsockoptFn = linker.downcallHandle(
        linker.defaultLookup().find("setsockopt").orElseThrow(),
        FunctionDescriptor.of(ValueLayout.JAVA_INT, ValueLayout.JAVA_INT, ValueLayout.JAVA_INT, ValueLayout.JAVA_INT,
            ValueLayout.ADDRESS, ValueLayout.JAVA_INT),
        captureErrno);
    closeFn = linker.downcallHandle(
        linker.defaultLookup().find("close").orElseThrow(),
        FunctionDescriptor.of(ValueLayout.JAVA_INT, ValueLayout.JAVA_INT));
    getuidFn = linker.downcallHandle(
        linker.defaultLookup().find("getuid").orElseThrow(),
        FunctionDescriptor.of(ValueLayout.JAVA_INT));
  }

  private static int errno(MemorySegment state) {
    return (int) errnoHandle.get(state, 0L);
  }

  static boolean protectFd(int fd) {
    if (fd < 0) return false;
    if (!available()) return true;
    initNative();
    try (Arena arena = Arena.ofConfined()) {
      MemorySegment state = arena.allocate(callStateLayout);
      MemorySegment optval = arena.allocate(ValueLayout.JAVA_INT);
      optval.set(ValueLayout.JAVA_INT, 0, VPN_BYPASS_MARK);
      int rc = (int) setsockoptFn.invokeExact(state, fd, SOL_SOCKET, SO_MARK, optval, 4);
      if (rc != 0) {
        int err = errno(state);
        if (PROTECT_ERROR_LOGGED.compareAndSet(false, true)) {
          System.err.println("[apksim] vpn protect(fd=" + fd + ") setsockopt(SO_MARK) failed: errno=" + err
              + " (requires --cap-add=NET_ADMIN)");
        }
        return false;
      }
      return true;
    } catch (Throwable e) {
      if (PROTECT_ERROR_LOGGED.compareAndSet(false, true)) {
        System.err.println("[apksim] vpn protect(fd=" + fd + ") error: " + e);
      }
      return false;
    }
  }

  // Socket.getImpl() can allocate a new kernel socket on a TLS wrapper. Follow the provider's
  // delegate first. Direct TLS sockets point to themselves. Fail closed for unknown wrappers.
  private static Socket tlsDelegate(SSLSocket socket) throws ReflectiveOperationException {
    for (Class<?> type = socket.getClass(); type != SSLSocket.class; type = type.getSuperclass()) {
      String field = switch (type.getName()) {
        case "sun.security.ssl.BaseSSLSocketImpl" -> "self";
        case "org.conscrypt.AbstractConscryptSocket" -> "socket";
        default -> null;
      };
      if (field != null) {
        var delegate = type.getDeclaredField(field);
        delegate.setAccessible(true);
        return (Socket) delegate.get(socket);
      }
    }
    return null;
  }

  static int socketFd(Socket socket) {
    if (socket == null || socket.isClosed()) return -1;
    try {
      for (int depth = 0; socket instanceof SSLSocket ssl; depth++) {
        if (depth == 8) return -1;
        Socket delegate = tlsDelegate(ssl);
        if (delegate == socket) break;
        if (delegate == null || delegate.isClosed()) return -1;
        socket = delegate;
      }
      var ch = socket.getChannel();
      if (ch != null) {
        Method getFd = ch.getClass().getMethod("getFD");
        getFd.setAccessible(true);
        FileDescriptor fdObj = (FileDescriptor) getFd.invoke(ch);
        return fdObj != null ? Descriptors.number(fdObj) : -1;
      }
      FileDescriptor fdObj = Descriptors.of(socket);
      return fdObj != null ? Descriptors.number(fdObj) : -1;
    } catch (Throwable e) {
      return -1;
    }
  }

  static int datagramSocketFd(DatagramSocket socket) {
    if (socket == null || socket.isClosed()) return -1;
    try {
      var ch = socket.getChannel();
      if (ch != null) {
        Method getFd = ch.getClass().getMethod("getFD");
        getFd.setAccessible(true);
        FileDescriptor fdObj = (FileDescriptor) getFd.invoke(ch);
        return fdObj != null ? Descriptors.number(fdObj) : -1;
      }
      Method delegateMethod = DatagramSocket.class.getDeclaredMethod("delegate");
      delegateMethod.setAccessible(true);
      Object delegate = delegateMethod.invoke(socket);
      if (delegate == null) return -1;
      try {
        var dcField = delegate.getClass().getDeclaredField("dc");
        dcField.setAccessible(true);
        Object dc = dcField.get(delegate);
        if (dc != null) {
          Method getFd = dc.getClass().getMethod("getFD");
          getFd.setAccessible(true);
          FileDescriptor fdObj = (FileDescriptor) getFd.invoke(dc);
          return fdObj != null ? Descriptors.number(fdObj) : -1;
        }
      } catch (NoSuchFieldException ignored) {
        // Fall through to NetMulticastSocket / legacy DatagramSocketImpl.
      }
      Method getImpl = delegate.getClass().getDeclaredMethod("getImpl");
      getImpl.setAccessible(true);
      Object impl = getImpl.invoke(delegate);
      if (impl == null) return -1;
      Method getFd = Class.forName("java.net.DatagramSocketImpl").getDeclaredMethod("getFileDescriptor");
      getFd.setAccessible(true);
      FileDescriptor fdObj = (FileDescriptor) getFd.invoke(impl);
      return fdObj != null ? Descriptors.number(fdObj) : -1;
    } catch (Throwable e) {
      return -1;
    }
  }

  static boolean protectSocket(Socket socket) {
    int fd = socketFd(socket);
    return fd >= 0 && protectFd(fd);
  }

  static boolean protectDatagramSocket(DatagramSocket socket) {
    int fd = datagramSocketFd(socket);
    return fd >= 0 && protectFd(fd);
  }

  private static String findExistingTunInterface() {
    if (!Files.isDirectory(SYS_CLASS_NET)) return null;
    try (DirectoryStream<Path> dirs = Files.newDirectoryStream(SYS_CLASS_NET)) {
      for (Path dir : dirs) {
        if (Files.exists(dir.resolve("tun_flags"))) {
          return dir.getFileName().toString();
        }
      }
    } catch (IOException ignored) {
    }
    return null;
  }

  private record IpQuery(int exitCode, String output) {}

  /**
   * Checks whether another TUN interface, policy rule at our preferences, or route in table 200 already exists in this
   * network namespace. Returns a human-readable conflict description, or {@code null} if the namespace is clean.
   */
  private static String detectForeignVpnConflict() {
    String existingTun = findExistingTunInterface();
    if (existingTun != null) {
      return "TUN interface " + existingTun + " already exists";
    }
    IpQuery v4Rules = runIpQuery(List.of("ip", "-4", "rule", "show"));
    if (v4Rules == null || v4Rules.exitCode() != 0) {
      return "unable to query IPv4 policy rules (is iproute2 installed?)";
    }
    int v4Pref = findConflictingRulePref(v4Rules.output());
    if (v4Pref >= 0) {
      return "IPv4 policy rule at pref " + v4Pref + " already exists";
    }
    IpQuery v4Table = runIpQuery(List.of("ip", "-4", "route", "show", "table", String.valueOf(VPN_ROUTE_TABLE)));
    Boolean v4Populated = v4Table == null ? null : isRouteTablePopulated(v4Table.exitCode(), v4Table.output());
    if (v4Populated == null) {
      return "unable to query IPv4 routing table " + VPN_ROUTE_TABLE;
    }
    if (v4Populated) {
      return "IPv4 routing table " + VPN_ROUTE_TABLE + " is not empty";
    }
    IpQuery v6Rules = runIpQuery(List.of("ip", "-6", "rule", "show"));
    if (v6Rules != null && v6Rules.exitCode() == 0) {
      int v6Pref = findConflictingRulePref(v6Rules.output());
      if (v6Pref >= 0) {
        return "IPv6 policy rule at pref " + v6Pref + " already exists";
      }
    }
    IpQuery v6Table = runIpQuery(List.of("ip", "-6", "route", "show", "table", String.valueOf(VPN_ROUTE_TABLE)));
    if (v6Table != null && Boolean.TRUE.equals(isRouteTablePopulated(v6Table.exitCode(), v6Table.output()))) {
      return "IPv6 routing table " + VPN_ROUTE_TABLE + " is not empty";
    }
    return null;
  }

  static Config readBuilderConfig(VpnService.Builder builder) {
    Object vpnConfig = ReflectionHelpers.getField(builder, "mConfig");
    List<LinkAddress> linkAddrs = ReflectionHelpers.getField(builder, "mAddresses");
    List<RouteInfo> routeInfos = ReflectionHelpers.getField(builder, "mRoutes");

    int mtu = vpnConfig != null ? ReflectionHelpers.getField(vpnConfig, "mtu") : 1500;
    boolean blocking = vpnConfig != null && Boolean.TRUE.equals(ReflectionHelpers.getField(vpnConfig, "blocking"));
    List<String> dnsStrings = vpnConfig != null ? ReflectionHelpers.getField(vpnConfig, "dnsServers") : null;
    List<String> allowedApps = vpnConfig != null ? ReflectionHelpers.getField(vpnConfig, "allowedApplications") : null;
    List<String> disallowedApps = vpnConfig != null
        ? ReflectionHelpers.getField(vpnConfig, "disallowedApplications") : null;

    List<Cidr> addresses = new ArrayList<>();
    if (linkAddrs != null) {
      for (LinkAddress la : linkAddrs) {
        addresses.add(new Cidr(la.getAddress(), la.getPrefixLength()));
      }
    }

    List<Cidr> routes = new ArrayList<>();
    List<Cidr> excludedRoutes = new ArrayList<>();
    if (routeInfos != null) {
      for (RouteInfo ri : routeInfos) {
        IpPrefix dst = ri.getDestination();
        if (dst == null) continue;
        Cidr c = new Cidr(dst.getAddress(), dst.getPrefixLength());
        if (ri.getType() == RouteInfo.RTN_THROW) {
          excludedRoutes.add(c);
        } else {
          routes.add(c);
        }
      }
    }

    List<InetAddress> dnsServers = new ArrayList<>();
    if (dnsStrings != null) {
      for (String s : dnsStrings) {
        dnsServers.add(parseNumericAddress(s));
      }
    }

    String ownPkg = null;
    try {
      Application app = RuntimeEnvironment.getApplication();
      if (app != null) ownPkg = app.getPackageName();
    } catch (Throwable ignored) {
    }
    boolean excludeSelf = shouldExcludeSelf(ownPkg, allowedApps, disallowedApps);
    return new Config(mtu, blocking, addresses, routes, excludedRoutes, dnsServers, excludeSelf);
  }

  static ParcelFileDescriptor establish(VpnService.Builder builder) {
    if (!available()) {
      System.err.println("[apksim] vpn establish skipped: requires CAP_NET_ADMIN and " + TUN_DEVICE
          + " inside a container (pass --cap-add=NET_ADMIN --device /dev/net/tun)");
      return null;
    }
    // Capture the container's original DNS in HostNetworks before modifying /etc/resolv.conf.
    HostNetworks.ensureInstalled();
    Config config = readBuilderConfig(builder);
    int fd = openAndConfigureTun(config);
    return fd >= 0 ? ParcelFileDescriptor.adoptFd(fd) : null;
  }

  static int openAndConfigureTun(Config config) {
    if (!available()) return -1;
    initNative();

    synchronized (LOCK) {
      teardownLocked();
      String conflict = detectForeignVpnConflict();
      if (conflict != null) {
        System.err.println("[apksim] vpn establish refused (" + conflict
            + "); refusing to modify existing VPN or policy-routing state in this network namespace");
        return -1;
      }
      ensureCleanupHooks();

      int fd = -1;
      String ifname = null;
      try (Arena arena = Arena.ofConfined()) {
        MemorySegment state = arena.allocate(callStateLayout);
        MemorySegment path = arena.allocateFrom(TUN_DEVICE);
        int flags = O_RDWR | O_CLOEXEC | (config.blocking() ? 0 : O_NONBLOCK);
        fd = (int) openFn.invokeExact(state, path, flags, 0);
        if (fd < 0) {
          System.err.println("[apksim] vpn open(" + TUN_DEVICE + ") failed: errno=" + errno(state));
          return -1;
        }

        MemorySegment ifr = arena.allocate(IFREQ_SIZE);
        ifr.fill((byte) 0);
        byte[] nameBytes = "tun%d".getBytes(StandardCharsets.US_ASCII);
        MemorySegment.copy(nameBytes, 0, ifr, ValueLayout.JAVA_BYTE, 0, nameBytes.length);
        ifr.set(ValueLayout.JAVA_SHORT, IFR_FLAGS_OFFSET, (short) (IFF_TUN | IFF_NO_PI));

        int rc = (int) ioctlFn.invokeExact(state, fd, TUNSETIFF, ifr);
        if (rc < 0) {
          int err = errno(state);
          System.err.println("[apksim] vpn ioctl(TUNSETIFF) failed: errno=" + err
              + " (ensure --cap-add=NET_ADMIN --device /dev/net/tun)");
          closeQuietly(fd);
          return -1;
        }
        ifname = ifr.getString(0);
      } catch (Throwable e) {
        System.err.println("[apksim] vpn open/ioctl error: " + e);
        if (fd >= 0) closeQuietly(fd);
        return -1;
      }

      int excludeUid = config.excludeSelf() ? currentUid() : -1;
      activeInterface = ifname;
      activeExcludeSelf = excludeUid >= 0;
      activeHasIpv4Rules = false;
      activeHasIpv6 = false;
      try {
        boolean hasV4Route = config.routes().stream().anyMatch(Cidr::isIpv4);
        activeHasIpv4Rules = hasV4Route;
        boolean hasIpv6 = configureInterface(ifname, config, excludeUid);
        activeHasIpv6 = hasIpv6;
        configureResolvConf(config.dnsServers(), hasIpv6);
        System.err.println("[apksim] vpn established " + ifname
            + " fd=" + fd
            + " mtu=" + (config.mtu() > 0 ? config.mtu() : 1500)
            + " addrs=" + config.addresses().size()
            + " routes=" + config.routes().size()
            + " dns=" + config.dnsServers().size()
            + " blocking=" + config.blocking()
            + (excludeUid >= 0 ? " excludeUid=" + excludeUid : ""));
        return fd;
      } catch (Throwable e) {
        System.err.println("[apksim] vpn configure " + ifname + " failed: " + e);
        teardownLocked();
        closeQuietly(fd);
        return -1;
      }
    }
  }

  private static boolean configureInterface(String ifname, Config config, int excludeUid) {
    String v4Batch = buildV4Batch(
        ifname, config.mtu(), config.addresses(), config.routes(), config.excludedRoutes(), excludeUid);
    runIpBatch(false, v4Batch, Batch.REQUIRED);

    String v6Batch = buildV6Batch(
        ifname, config.addresses(), config.routes(), config.excludedRoutes(), excludeUid);
    if (v6Batch.isEmpty()) return false;
    // Best-effort IPv6: Docker containers often have IPv6 disabled. Roll back any partial IPv6 state on failure.
    if (runIpBatch(true, v6Batch, Batch.OPTIONAL)) {
      return true;
    }
    runIpBatch(true, buildV6RollbackBatch(ifname, config.addresses(), excludeUid >= 0), Batch.CLEANUP);
    return false;
  }

  private static void configureResolvConf(List<InetAddress> dnsServers, boolean allowIpv6) {
    String content = formatResolvConf(dnsServers, allowIpv6);
    if (content.isEmpty()) return;
    try {
      if (!resolvConfModified && Files.isRegularFile(RESOLV_CONF)) {
        savedResolvConf = Files.readAllBytes(RESOLV_CONF);
      }
      Files.writeString(RESOLV_CONF, content, StandardCharsets.US_ASCII);
      resolvConfModified = true;
    } catch (IOException e) {
      System.err.println("[apksim] vpn resolv.conf update skipped: " + e.getMessage());
    }
  }

  private static void restoreResolvConfLocked() {
    if (!resolvConfModified) return;
    resolvConfModified = false;
    byte[] original = savedResolvConf;
    savedResolvConf = null;
    if (original == null) return;
    try {
      Files.write(RESOLV_CONF, original);
    } catch (IOException e) {
      System.err.println("[apksim] vpn resolv.conf restore failed: " + e.getMessage());
    }
  }

  /** A failed instrumentation test may leave its service running in the next test's JVM. */
  static void reset() {
    teardown();
    PROTECT_ERROR_LOGGED.set(false);
  }

  static void teardown() {
    synchronized (LOCK) {
      teardownLocked();
    }
  }

  private static void teardownLocked() {
    restoreResolvConfLocked();
    String ifname = activeInterface;
    boolean hasV4Rules = activeHasIpv4Rules;
    boolean hasV6 = activeHasIpv6;
    boolean excludeSelf = activeExcludeSelf;
    activeInterface = null;
    activeHasIpv4Rules = false;
    activeHasIpv6 = false;
    activeExcludeSelf = false;
    if (ifname == null) return;

    String rulesDel = buildTeardownRules(excludeSelf);
    if (hasV4Rules) {
      runIpBatch(false, rulesDel, Batch.CLEANUP);
    } else {
      runIpBatch(false, "route flush table " + VPN_ROUTE_TABLE + "\n", Batch.CLEANUP);
    }
    if (hasV6) {
      runIpBatch(true, rulesDel, Batch.CLEANUP);
    }
    runIpBatch(false, "link set dev " + ifname + " down\nlink del dev " + ifname + "\n", Batch.CLEANUP);
    System.err.println("[apksim] vpn torn down " + ifname);
  }

  private static void ensureCleanupHooks() {
    if (cleanupHooksRegistered) return;
    cleanupHooksRegistered = true;
    // Standby.halt() and Standby.relaunch() bypass JVM shutdown hooks via Runtime.halt(), so register on both.
    Standby.onHalt(LinuxVpn::teardown);
    Runtime.getRuntime().addShutdownHook(new Thread(LinuxVpn::teardown, "apksim-vpn-cleanup"));
  }

  static boolean addOrRemoveAddress(InetAddress address, int prefixLength, boolean add) {
    // VpnService.check, without Builder.addAddress's additional wildcard restriction.
    if (address.isLoopbackAddress()) throw new IllegalArgumentException("Bad address");
    checkPrefix(address, prefixLength);
    synchronized (LOCK) {
      if (activeInterface == null) return false;
      String verb = add ? "addr replace " : "addr del ";
      return runIpBatch(address instanceof Inet6Address,
          verb + address.getHostAddress() + "/" + prefixLength + " dev " + activeInterface + "\n", Batch.OPTIONAL);
    }
  }

  private static IpQuery runIpQuery(List<String> cmd) {
    try {
      Process proc = new ProcessBuilder(cmd).redirectErrorStream(true).start();
      String output = new String(proc.getInputStream().readAllBytes(), StandardCharsets.UTF_8);
      int rc = proc.waitFor();
      return new IpQuery(rc, output);
    } catch (IOException | InterruptedException e) {
      if (e instanceof InterruptedException) Thread.currentThread().interrupt();
      return null;
    }
  }

  private enum Batch { REQUIRED, OPTIONAL, CLEANUP }

  private static boolean runIpBatch(boolean ipv6, String commands, Batch mode) {
    List<String> cmd = new ArrayList<>();
    cmd.add("ip");
    if (ipv6) cmd.add("-6");
    // Setup stops on the first error. Cleanup must try every deletion even after a partial setup.
    if (mode == Batch.CLEANUP) cmd.add("-force");
    cmd.add("-batch");
    cmd.add("-");
    try {
      Process proc = new ProcessBuilder(cmd).redirectErrorStream(true).start();
      try (var out = proc.getOutputStream()) {
        out.write(commands.getBytes(StandardCharsets.US_ASCII));
      }
      String output = new String(proc.getInputStream().readAllBytes(), StandardCharsets.UTF_8).trim();
      int rc = proc.waitFor();
      if (rc != 0) {
        if (mode == Batch.REQUIRED) {
          throw new IllegalStateException("ip batch failed (rc=" + rc + "): " + output);
        }
        return false;
      }
      return true;
    } catch (IOException | InterruptedException e) {
      if (e instanceof InterruptedException) Thread.currentThread().interrupt();
      if (mode == Batch.REQUIRED) {
        throw new IllegalStateException("ip batch error (is iproute2 installed?): " + e.getMessage(), e);
      }
      return false;
    }
  }

  static void closeQuietly(int fd) {
    try {
      if (closeFn != null && fd >= 0) {
        int ignored = (int) closeFn.invokeExact(fd);
      }
    } catch (Throwable ignored) {
    }
  }

  @Implements(VpnService.class)
  public static class ShadowSimVpnService extends ShadowVpnService {
    @Implementation
    protected static Intent prepare(Context context) {
      if (LinuxVpn.available()) return null;
      return ShadowVpnService.prepare(context);
    }

    @Implementation
    protected static void prepareAndAuthorize(Context context) {
      // Pre-authorized in Linux TUN mode.
    }

    @Implementation
    protected boolean protect(int socket) {
      return LinuxVpn.protectFd(socket);
    }

    @Implementation
    @Override
    protected boolean protect(Socket socket) {
      return LinuxVpn.protectSocket(socket);
    }

    @Implementation
    protected boolean protect(DatagramSocket socket) {
      return LinuxVpn.protectDatagramSocket(socket);
    }

    @Implementation
    protected boolean addAddress(InetAddress address, int prefixLength) {
      return LinuxVpn.addOrRemoveAddress(address, prefixLength, true);
    }

    @Implementation
    protected boolean removeAddress(InetAddress address, int prefixLength) {
      return LinuxVpn.addOrRemoveAddress(address, prefixLength, false);
    }

    @Implementation
    protected boolean setUnderlyingNetworks(Network[] networks) {
      return true;
    }

    @Implementation
    protected boolean isAlwaysOn() {
      return false;
    }

    @Implementation
    protected boolean isLockdownEnabled() {
      return false;
    }

    @Implementation
    @Override
    protected void onDestroy() {
      try {
        super.onDestroy();
      } finally {
        LinuxVpn.teardown();
      }
    }
  }

  @Implements(VpnService.Builder.class)
  public static class ShadowSimVpnServiceBuilder {
    @RealObject private VpnService.Builder realBuilder;

    @Implementation
    protected void verifyApp(String packageName) throws PackageManager.NameNotFoundException {
      if (packageName == null || packageName.isEmpty()) {
        throw new PackageManager.NameNotFoundException(String.valueOf(packageName));
      }
      Application app = RuntimeEnvironment.getApplication();
      if (app != null) {
        app.getPackageManager().getApplicationInfo(packageName, 0);
      }
    }

    @Implementation
    protected ParcelFileDescriptor establish() {
      return LinuxVpn.establish(realBuilder);
    }
  }
}
