package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import java.net.InetAddress;
import java.security.cert.X509Certificate;
import java.util.*;
import javax.net.ssl.SSLSocket;
import javax.net.ssl.X509TrustManager;

/** The android.* classes an HTTP client asks on a device: network security policy, trust and TLS sockets. */
final class NetPlatform {
  private static final String POLICY = "Landroid/security/NetworkSecurityPolicy;", TRUST = "Landroid/net/http/X509TrustManagerExtensions;",
      SOCKETS = "Landroid/net/ssl/SSLSockets;", ADDRESSES = "Landroid/net/InetAddresses;", TRAFFIC = "Landroid/net/TrafficStats;";

  private final Obj policy;
  private final boolean cleartext, cleartextSomewhere;
  private final ThreadLocal<Integer> tag = ThreadLocal.withInitial(() -> -1);
  private NetPlatform(Vm vm) {
    policy = vm.allocate(POLICY);
    var manifest = vm.framework.manifest;
    boolean all = manifest == null || manifest.cleartext(), some = false;
    if (manifest != null && manifest.networkConfig() != 0) {
      // A configuration file replaces the manifest's attribute.
      all = manifest.targetSdk() < 28;
      Object xml = Layouts.Pull.open(vm, manifest.networkConfig());
      for (int event; (event = (int) vm.call(xml, "next", "()I")) != 1;) {
        if (event != 2) continue;
        String tag = (String) vm.call(xml, "getName", "()Ljava/lang/String;");
        Object permitted = vm.call(xml, "getAttributeValue", "(Ljava/lang/String;Ljava/lang/String;)Ljava/lang/String;", null, "cleartextTrafficPermitted");
        if (permitted == null) continue;
        if (tag.equals("base-config")) all = permitted.equals("true");
        else if (tag.equals("domain-config")) some |= permitted.equals("true");
      }
    }
    cleartext = all;
    cleartextSomewhere = all || some;
  }
  private static NetPlatform of(Vm vm) { return vm.state(NetPlatform.class, NetPlatform::new); }

  static Object call(Vm vm, String owner, String method, Obj self, Object[] a) {
    return switch (owner) {
      case AdbListeners.SERVER, AdbListeners.SOCKET, AdbListeners.ADDRESS, AdbListeners.CREDENTIALS ->
          AdbListeners.local(vm, owner, method, self, a);
      case Connectivity.AWARE, Connectivity.RTT -> Connectivity.optionalWifi(vm, owner, method, a);
      case POLICY -> switch (method) {
        case "getInstance()" + POLICY -> of(vm).policy;
        case "isCleartextTrafficPermitted()Z" -> of(vm).cleartext ? 1 : 0;
        // The names inside a domain-config are not read. An app that allows some hosts asks only about those.
        case "isCleartextTrafficPermitted(Ljava/lang/String;)Z" -> of(vm).cleartextSomewhere ? 1 : 0;
        case "isCertificateTransparencyVerificationRequired(Ljava/lang/String;)Z" -> 0;
        default -> Platform.MISSING;
      };
      case TRUST -> switch (method) {
        case "<init>(Ljavax/net/ssl/X509TrustManager;)V" -> {
          self.data = new Trust((X509TrustManager) vm.bridge.toHost(Objects.requireNonNull(a[0]), X509TrustManager.class));
          yield null;
        }
        case "checkServerTrusted([Ljava/security/cert/X509Certificate;Ljava/lang/String;Ljava/lang/String;)Ljava/util/List;" -> {
          X509Certificate[] chain = (X509Certificate[]) vm.bridge.toHost(a[0], X509Certificate[].class);
          try { ((Trust) self.data).manager.checkServerTrusted(chain, (String) a[1]); }
          catch (java.security.cert.CertificateException e) { throw new Vm.Thrown(e); }
          yield new ArrayList<>(Arrays.asList(chain));
        }
        case "isSameTrustConfiguration(Ljava/lang/String;Ljava/lang/String;)Z" -> 1;
        case "isUserAddedCertificate(Ljava/security/cert/X509Certificate;)Z" -> 0;
        default -> Platform.MISSING;
      };
      case SOCKETS -> switch (method) {
        case "isSupportedSocket(Ljavax/net/ssl/SSLSocket;)Z" -> vm.bridge.toHost(a[0], SSLSocket.class) instanceof HostPeer ? 0 : 1;
        // Session tickets are the JDK's default for its client sockets.
        case "setUseSessionTickets(Ljavax/net/ssl/SSLSocket;Z)V" -> null;
        default -> Platform.MISSING;
      };
      case ADDRESSES -> switch (method) {
        case "isNumericAddress(Ljava/lang/String;)Z" -> numeric((String) a[0]) == null ? 0 : 1;
        case "parseNumericAddress(Ljava/lang/String;)Ljava/net/InetAddress;" -> {
          InetAddress found = numeric((String) a[0]);
          if (found == null) throw new Vm.Thrown(new IllegalArgumentException("Not a numeric address: " + a[0]));
          yield found;
        }
        default -> Platform.MISSING;
      };
      case TRAFFIC -> traffic(vm, method.substring(0, method.indexOf('(')), a);
      default -> Platform.UNLISTED;
    };
  }

  private static Object traffic(Vm vm, String name, Object[] a) {
    return switch (name) {
      // Tags only label the device's own accounting.
      case "setThreadStatsTag" -> { of(vm).tag.set((int) a[0]); yield null; }
      case "getAndSetThreadStatsTag" -> { int old = of(vm).tag.get(); of(vm).tag.set((int) a[0]); yield old; }
      case "getThreadStatsTag" -> of(vm).tag.get();
      case "clearThreadStatsTag" -> { of(vm).tag.remove(); yield null; }
      case "tagSocket", "untagSocket", "tagDatagramSocket", "untagDatagramSocket", "tagFileDescriptor", "untagFileDescriptor", "incrementOperationCount" -> null;
      case "getUidUdpRxBytes", "getUidUdpTxBytes", "getUidUdpRxPackets", "getUidUdpTxPackets" -> -1L;
      default -> NetworkUsage.query(vm, name, a);
    };
  }

  private record Trust(X509TrustManager manager) {}

  private static InetAddress numeric(String text) {
    boolean four = text.matches("[0-9]{1,3}(\\.[0-9]{1,3}){3}");
    if (!four && !text.matches("[0-9A-Fa-f:.]*:[0-9A-Fa-f:.]*(%[0-9A-Za-z]+)?")) return null;
    try { return InetAddress.getByName(text); }
    catch (java.net.UnknownHostException e) { return null; }
  }

}
