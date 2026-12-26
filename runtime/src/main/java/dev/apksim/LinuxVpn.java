package dev.apksim;

import android.app.PendingIntent;
import android.content.Context;
import android.content.Intent;
import android.net.IpPrefix;
import android.net.Network;
import android.net.ProxyInfo;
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
import java.util.Collections;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Set;
import java.util.concurrent.atomic.AtomicBoolean;
import org.robolectric.annotation.Implementation;
import org.robolectric.annotation.Implements;
import org.robolectric.annotation.RealObject;
import org.robolectric.shadows.ShadowVpnService;

/**
 * Linux TUN implementation of {@link VpnService} for Docker / netns runs (requires {@code --cap-add=NET_ADMIN}
 * and {@code --device /dev/net/tun}).
 *
 * <p>{@code VpnService.prepare()} returns {@code null} (pre-authorized). {@code VpnService.Builder.establish()}
 * opens {@code /dev/net/tun} ({@code IFF_TUN | IFF_NO_PI}), brings up the kernel TUN interface with the requested
 * addresses, MTU, routes, and DNS, installs Linux policy-routing rules so unmarked traffic routes into the TUN
 * while {@code VpnService.protect(fd)} marks outbound proxy sockets with {@code SO_MARK = 0x20000} so they bypass
 * the TUN via the {@code main} routing table, and returns a real {@link ParcelFileDescriptor} whose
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
  static final int RULE_PREF_LOOPBACK = 110;
  static final int RULE_PREF_MAIN_SPECIFIC = 120;
  static final int RULE_PREF_VPN_TABLE = 200;

  private static final Path RESOLV_CONF = Path.of("/etc/resolv.conf");
  private static final Object LOCK = new Object();
  private static final AtomicBoolean PROTECT_ERROR_LOGGED = new AtomicBoolean();

  private static volatile boolean shutdownHookRegistered;
  private static String activeInterface;
  private static boolean activeHasIpv6;
  private static byte[] savedResolvConf;
  private static boolean resolvConfModified;

  private static MethodHandle openFn;
  private static MethodHandle ioctlFn;
  private static MethodHandle setsockoptFn;
  private static MethodHandle closeFn;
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

  static boolean available() {
    String prop = System.getProperty("apksim.vpn");
    if (HostOs.MAC || Boolean.getBoolean("apksim.beamSandbox") || "false".equals(prop)) return false;
    if (!"true".equals(prop) && !isContainer()) return false;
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

  static String buildV4Batch(
      String ifname,
      int mtu,
      List<Cidr> addresses,
      List<Cidr> routes,
      List<Cidr> excludedRoutes) {
    int effectiveMtu = mtu > 0 ? mtu : 1500;
    StringBuilder batch = new StringBuilder();
    batch.append("link set dev ").append(ifname).append(" mtu ").append(effectiveMtu).append(" up\n");

    for (Cidr c : addresses) {
      if (c.isIpv4()) {
        batch.append("addr replace ").append(c.format()).append(" dev ").append(ifname).append('\n');
      }
    }

    batch.append("route flush table ").append(VPN_ROUTE_TABLE).append('\n');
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
      List<Cidr> excludedRoutes) {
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
    batch.append("route flush table ").append(VPN_ROUTE_TABLE).append('\n');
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
      batch.append("rule add pref ").append(RULE_PREF_LOOPBACK)
          .append(" to ::1/128 lookup main\n");
      batch.append("rule add pref ").append(RULE_PREF_MAIN_SPECIFIC)
          .append(" lookup main suppress_prefixlength 0\n");
      batch.append("rule add pref ").append(RULE_PREF_VPN_TABLE)
          .append(" lookup ").append(VPN_ROUTE_TABLE).append('\n');
    }
    return batch.toString();
  }

  static String buildTeardownRules() {
    return "rule del pref " + RULE_PREF_VPN_TABLE + "\n"
        + "rule del pref " + RULE_PREF_MAIN_SPECIFIC + "\n"
        + "rule del pref " + RULE_PREF_LOOPBACK + "\n"
        + "rule del pref " + RULE_PREF_BYPASS_MARK + "\n"
        + "route flush table " + VPN_ROUTE_TABLE + "\n";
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

  static int socketFd(Socket socket) {
    if (socket == null || socket.isClosed()) return -1;
    try {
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

  static ParcelFileDescriptor establish(ShadowSimVpnServiceBuilder builder) {
    if (!available()) {
      System.err.println("[apksim] vpn establish skipped: requires CAP_NET_ADMIN and " + TUN_DEVICE
          + " inside a container (pass --cap-add=NET_ADMIN --device /dev/net/tun, or -Dapksim.vpn=true in a netns)");
      return null;
    }
    // Capture the container's original DNS in HostNetworks before modifying /etc/resolv.conf.
    HostNetworks.ensureInstalled();
    int fd = openAndConfigureTun(builder);
    return fd >= 0 ? ParcelFileDescriptor.adoptFd(fd) : null;
  }

  static int openAndConfigureTun(ShadowSimVpnServiceBuilder builder) {
    if (!available()) return -1;
    initNative();

    synchronized (LOCK) {
      teardownLocked();
      ensureShutdownHook();

      int fd = -1;
      String ifname = null;
      try (Arena arena = Arena.ofConfined()) {
        MemorySegment state = arena.allocate(callStateLayout);
        MemorySegment path = arena.allocateFrom(TUN_DEVICE);
        int flags = O_RDWR | O_CLOEXEC | (builder.blocking ? 0 : O_NONBLOCK);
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

      try {
        boolean hasIpv6 = configureInterface(ifname, builder);
        activeInterface = ifname;
        activeHasIpv6 = hasIpv6;
        configureResolvConf(builder.dnsServers, hasIpv6);
        System.err.println("[apksim] vpn established " + ifname
            + " fd=" + fd
            + " mtu=" + builder.mtu
            + " addrs=" + builder.addresses.size()
            + " routes=" + builder.routes.size()
            + " dns=" + builder.dnsServers.size()
            + " blocking=" + builder.blocking);
        return fd;
      } catch (Throwable e) {
        System.err.println("[apksim] vpn configure " + ifname + " failed: " + e);
        activeInterface = ifname;
        teardownLocked();
        closeQuietly(fd);
        return -1;
      }
    }
  }

  private static boolean configureInterface(String ifname, ShadowSimVpnServiceBuilder builder) {
    // Sweep any stale policy rules left by a prior SIGKILL'd run in the same netns before adding fresh ones.
    runIpBatch(false, buildTeardownRules(), false);
    String v4Batch = buildV4Batch(ifname, builder.mtu, builder.addresses, builder.routes, builder.excludedRoutes);
    runIpBatch(false, v4Batch, true);
    relaxRpFilter(ifname);

    String v6Batch = buildV6Batch(ifname, builder.addresses, builder.routes, builder.excludedRoutes);
    if (v6Batch.isEmpty()) return false;
    // Best-effort IPv6: Docker containers often have IPv6 disabled.
    runIpBatch(true, buildTeardownRules(), false);
    return runIpBatch(true, v6Batch, false);
  }

  /** Loose reverse-path filtering prevents the kernel from dropping replies on eth0 for fwmark-routed sockets. */
  private static void relaxRpFilter(String tunIfname) {
    writeProcQuietly(Path.of("/proc/sys/net/ipv4/conf/all/rp_filter"), "2\n");
    writeProcQuietly(Path.of("/proc/sys/net/ipv4/conf/default/rp_filter"), "2\n");
    writeProcQuietly(Path.of("/proc/sys/net/ipv4/conf/" + tunIfname + "/rp_filter"), "2\n");
    try (DirectoryStream<Path> dirs = Files.newDirectoryStream(Path.of("/proc/sys/net/ipv4/conf"))) {
      for (Path dir : dirs) {
        String name = dir.getFileName().toString();
        if (name.startsWith("eth") || name.startsWith("en") || name.startsWith("tun")) {
          writeProcQuietly(dir.resolve("rp_filter"), "2\n");
        }
      }
    } catch (IOException ignored) {
    }
  }

  private static void writeProcQuietly(Path path, String value) {
    try {
      if (Files.isWritable(path)) {
        Files.writeString(path, value, StandardCharsets.US_ASCII);
      }
    } catch (IOException ignored) {
    }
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
    if (original == null) return;
    try {
      Files.write(RESOLV_CONF, original);
    } catch (IOException e) {
      System.err.println("[apksim] vpn resolv.conf restore failed: " + e.getMessage());
    }
  }

  static void teardown() {
    synchronized (LOCK) {
      teardownLocked();
    }
  }

  private static void teardownLocked() {
    restoreResolvConfLocked();
    String ifname = activeInterface;
    boolean hasV6 = activeHasIpv6;
    activeInterface = null;
    activeHasIpv6 = false;
    if (ifname == null) return;

    String rulesDel = buildTeardownRules();
    runIpBatch(false, rulesDel, false);
    if (hasV6) {
      runIpBatch(true, rulesDel, false);
    }
    runIpBatch(false, "link set dev " + ifname + " down\nlink del dev " + ifname + "\n", false);
    System.err.println("[apksim] vpn torn down " + ifname);
  }

  private static void ensureShutdownHook() {
    if (shutdownHookRegistered) return;
    shutdownHookRegistered = true;
    Runtime.getRuntime().addShutdownHook(new Thread(LinuxVpn::teardown, "apksim-vpn-cleanup"));
  }

  static boolean addOrRemoveAddress(InetAddress address, int prefixLength, boolean add) {
    if (address == null) return false;
    checkPrefix(address, prefixLength);
    synchronized (LOCK) {
      if (activeInterface == null) return false;
      String verb = add ? "addr replace " : "addr del ";
      return runIpBatch(address instanceof Inet6Address,
          verb + address.getHostAddress() + "/" + prefixLength + " dev " + activeInterface + "\n", false);
    }
  }

  private static boolean runIpBatch(boolean ipv6, String commands, boolean failOnError) {
    List<String> cmd = ipv6 ? List.of("ip", "-6", "-force", "-batch", "-") : List.of("ip", "-force", "-batch", "-");
    try {
      Process proc = new ProcessBuilder(cmd).redirectErrorStream(true).start();
      try (var out = proc.getOutputStream()) {
        out.write(commands.getBytes(StandardCharsets.US_ASCII));
      }
      String output = new String(proc.getInputStream().readAllBytes(), StandardCharsets.UTF_8).trim();
      int rc = proc.waitFor();
      if (rc != 0) {
        if (failOnError) {
          throw new IllegalStateException("ip batch failed (rc=" + rc + "): " + output);
        }
        return false;
      }
      return true;
    } catch (IOException | InterruptedException e) {
      if (e instanceof InterruptedException) Thread.currentThread().interrupt();
      if (failOnError) {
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

    String session;
    PendingIntent configureIntent;
    int mtu = 1500;
    ProxyInfo httpProxy;
    boolean blocking = false;
    boolean allowBypass = false;
    boolean metered = true;
    final List<Cidr> addresses = new ArrayList<>();
    final List<Cidr> routes = new ArrayList<>();
    final List<Cidr> excludedRoutes = new ArrayList<>();
    final List<InetAddress> dnsServers = new ArrayList<>();
    final List<String> searchDomains = new ArrayList<>();
    final Set<String> allowedApplications = new LinkedHashSet<>();
    final Set<String> disallowedApplications = new LinkedHashSet<>();

    @Implementation
    protected VpnService.Builder setSession(String session) {
      this.session = session;
      return realBuilder;
    }

    @Implementation
    protected VpnService.Builder setConfigureIntent(PendingIntent intent) {
      this.configureIntent = intent;
      return realBuilder;
    }

    @Implementation
    protected VpnService.Builder setMtu(int mtu) {
      if (mtu <= 0) throw new IllegalArgumentException("Bad mtu");
      this.mtu = mtu;
      return realBuilder;
    }

    @Implementation
    protected VpnService.Builder setHttpProxy(ProxyInfo proxyInfo) {
      this.httpProxy = proxyInfo;
      return realBuilder;
    }

    @Implementation
    protected VpnService.Builder addAddress(InetAddress address, int prefixLength) {
      addresses.add(new Cidr(address, prefixLength));
      return realBuilder;
    }

    @Implementation
    protected VpnService.Builder addAddress(String address, int prefixLength) {
      return addAddress(parseNumericAddress(address), prefixLength);
    }

    @Implementation
    protected VpnService.Builder addRoute(InetAddress address, int prefixLength) {
      routes.add(new Cidr(address, prefixLength));
      return realBuilder;
    }

    @Implementation
    protected VpnService.Builder addRoute(String address, int prefixLength) {
      return addRoute(parseNumericAddress(address), prefixLength);
    }

    @Implementation
    protected VpnService.Builder addRoute(IpPrefix prefix) {
      if (prefix == null) throw new IllegalArgumentException("Null IpPrefix");
      routes.add(new Cidr(prefix.getAddress(), prefix.getPrefixLength()));
      return realBuilder;
    }

    @Implementation
    protected VpnService.Builder excludeRoute(IpPrefix prefix) {
      if (prefix == null) throw new IllegalArgumentException("Null IpPrefix");
      excludedRoutes.add(new Cidr(prefix.getAddress(), prefix.getPrefixLength()));
      return realBuilder;
    }

    @Implementation
    protected List<RouteInfo> routes() {
      List<RouteInfo> out = new ArrayList<>(routes.size() + excludedRoutes.size());
      for (Cidr r : routes) {
        out.add(new RouteInfo(new IpPrefix(r.address(), r.prefixLength()), null, null, RouteInfo.RTN_UNICAST));
      }
      for (Cidr e : excludedRoutes) {
        out.add(new RouteInfo(new IpPrefix(e.address(), e.prefixLength()), null, null, RouteInfo.RTN_THROW));
      }
      return Collections.unmodifiableList(out);
    }

    @Implementation
    protected VpnService.Builder addDnsServer(InetAddress address) {
      if (address == null) throw new IllegalArgumentException("Null DNS address");
      dnsServers.add(address);
      return realBuilder;
    }

    @Implementation
    protected VpnService.Builder addDnsServer(String address) {
      return addDnsServer(parseNumericAddress(address));
    }

    @Implementation
    protected VpnService.Builder addSearchDomain(String domain) {
      if (domain != null) searchDomains.add(domain);
      return realBuilder;
    }

    @Implementation
    protected VpnService.Builder allowFamily(int family) {
      return realBuilder;
    }

    @Implementation
    protected VpnService.Builder addAllowedApplication(String packageName) {
      if (packageName != null) allowedApplications.add(packageName);
      return realBuilder;
    }

    @Implementation
    protected VpnService.Builder addDisallowedApplication(String packageName) {
      if (packageName != null) disallowedApplications.add(packageName);
      return realBuilder;
    }

    @Implementation
    protected VpnService.Builder allowBypass() {
      this.allowBypass = true;
      return realBuilder;
    }

    @Implementation
    protected VpnService.Builder setBlocking(boolean blocking) {
      this.blocking = blocking;
      return realBuilder;
    }

    @Implementation
    protected VpnService.Builder setUnderlyingNetworks(Network[] networks) {
      return realBuilder;
    }

    @Implementation
    protected VpnService.Builder setMetered(boolean isMetered) {
      this.metered = isMetered;
      return realBuilder;
    }

    @Implementation
    protected ParcelFileDescriptor establish() {
      return LinuxVpn.establish(this);
    }
  }
}
