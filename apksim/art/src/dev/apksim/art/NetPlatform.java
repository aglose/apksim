package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import java.lang.reflect.InvocationTargetException;
import java.lang.reflect.Method;
import java.lang.reflect.Modifier;
import java.net.InetAddress;
import java.security.cert.CertPathBuilder;
import java.security.cert.CertStore;
import java.security.cert.CertificateException;
import java.security.cert.CollectionCertStoreParameters;
import java.security.cert.PKIXBuilderParameters;
import java.security.cert.PKIXCertPathBuilderResult;
import java.security.cert.TrustAnchor;
import java.security.cert.X509CertSelector;
import java.security.cert.X509Certificate;
import java.util.*;
import javax.net.ssl.SSLSocket;
import javax.net.ssl.X509TrustManager;

/** The android.* classes an HTTP client asks on a device: network security policy, trust and TLS sockets. */
final class NetPlatform {
  private static final String VPN_BUILDER = "Landroid/net/VpnService$Builder;";
  private static final String POLICY = "Landroid/security/NetworkSecurityPolicy;", TRUST = "Landroid/net/http/X509TrustManagerExtensions;",
      SOCKETS = "Landroid/net/ssl/SSLSockets;", ADDRESSES = "Landroid/net/InetAddresses;", TRAFFIC = "Landroid/net/TrafficStats;";
  private static final String CHECK_HOST_DESC = "([Ljava/security/cert/X509Certificate;Ljava/lang/String;Ljava/lang/String;)Ljava/util/List;";
  private static final String CHECK_OCSP_DESC = "([Ljava/security/cert/X509Certificate;[B[BLjava/lang/String;Ljava/lang/String;)Ljava/util/List;";
  private static final String SAME_CONFIG_DESC = "(Ljava/lang/String;Ljava/lang/String;)Z";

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
          Object raw = Objects.requireNonNull(Vm.ref(a[0]));
          X509TrustManager manager = (X509TrustManager) vm.bridge.toHost(raw, X509TrustManager.class);
          self.data = Trust.of(vm, raw, manager);
          yield null;
        }
        case "checkServerTrusted" + CHECK_HOST_DESC ->
            ((Trust) self.data).checkServerTrusted(vm, a[0], (String) a[1], (String) a[2]);
        case "checkServerTrusted" + CHECK_OCSP_DESC ->
            ((Trust) self.data).checkServerTrusted(vm, a[0], a[1], a[2], (String) a[3], (String) a[4]);
        case "isSameTrustConfiguration" + SAME_CONFIG_DESC ->
            ((Trust) self.data).isSameTrustConfiguration(vm, (String) a[0], (String) a[1]) ? 1 : 0;
        case "isUserAddedCertificate(Ljava/security/cert/X509Certificate;)Z" -> 0;
        default -> Platform.MISSING;
      };
      case SOCKETS -> switch (method) {
        case "isSupportedSocket(Ljavax/net/ssl/SSLSocket;)Z" -> vm.bridge.toHost(a[0], SSLSocket.class) instanceof HostPeer ? 0 : 1;
        // Session tickets are the JDK's default for its client sockets.
        case "setUseSessionTickets(Ljavax/net/ssl/SSLSocket;Z)V" -> null;
        default -> Platform.MISSING;
      };
      case VPN_BUILDER -> switch (method) {
        case "<init>(Landroid/net/VpnService;)V" -> null;
        case "addAddress(Ljava/lang/String;I)" + VPN_BUILDER, "addAddress(Ljava/net/InetAddress;I)" + VPN_BUILDER,
            "addRoute(Ljava/lang/String;I)" + VPN_BUILDER, "addRoute(Ljava/net/InetAddress;I)" + VPN_BUILDER,
            "addDnsServer(Ljava/lang/String;)" + VPN_BUILDER, "addDnsServer(Ljava/net/InetAddress;)" + VPN_BUILDER -> {
          // Only validate the builder arguments. No tunnel or host routing changes.
          InetAddress address = a[0] instanceof String text ? numeric(text) : (InetAddress) a[0];
          if (address == null || address.isLoopbackAddress()
              || !method.startsWith("addRoute") && address.isAnyLocalAddress())
            throw new Vm.Thrown(new IllegalArgumentException("Invalid address: " + a[0]));
          if (a.length == 2) {
            byte[] bytes = address.getAddress();
            int prefix = (int) a[1];
            if (prefix < 0 || prefix > bytes.length * 8)
              throw new Vm.Thrown(new IllegalArgumentException("Bad prefix length: " + prefix));
            if (method.startsWith("addRoute")) for (int i = prefix; i < bytes.length * 8; i++)
              if ((bytes[i / 8] & (128 >> (i % 8))) != 0)
                throw new Vm.Thrown(new IllegalArgumentException("Non-prefix bits in route"));
          }
          yield self;
        }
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

  private static final class Trust {
    final Object raw;
    final X509TrustManager manager;
    final boolean guestHost, guestOcsp, guestSame;
    final Method hostCheck, hostOcsp, hostSame;

    private Trust(Object raw, X509TrustManager manager, boolean guestHost, boolean guestOcsp, boolean guestSame,
                  Method hostCheck, Method hostOcsp, Method hostSame) {
      this.raw = raw;
      this.manager = manager;
      this.guestHost = guestHost;
      this.guestOcsp = guestOcsp;
      this.guestSame = guestSame;
      this.hostCheck = hostCheck;
      this.hostOcsp = hostOcsp;
      this.hostSame = hostSame;
    }

    static Trust of(Vm vm, Object raw, X509TrustManager manager) {
      if (raw instanceof Obj) {
        return new Trust(raw, manager,
            hasPublicGuestMethod(vm, raw, "checkServerTrusted", CHECK_HOST_DESC),
            hasPublicGuestMethod(vm, raw, "checkServerTrusted", CHECK_OCSP_DESC),
            hasPublicGuestMethod(vm, raw, "isSameTrustConfiguration", SAME_CONFIG_DESC),
            null, null, null);
      }
      Class<?> type = manager.getClass();
      return new Trust(raw, manager, false, false, false,
          hostMethod(type, "checkServerTrusted", X509Certificate[].class, String.class, String.class),
          hostMethod(type, "checkServerTrusted", X509Certificate[].class, byte[].class, byte[].class, String.class, String.class),
          hostMethod(type, "isSameTrustConfiguration", String.class, String.class));
    }

    private static boolean hasPublicGuestMethod(Vm vm, Object receiver, String name, String desc) {
      DexClass d = receiver instanceof Inst o ? o.cls : vm.definition(vm.type(receiver));
      if (d == null) return false;
      DexMethod m = d.select(null, vm.key(name, desc));
      return m != null && Modifier.isPublic(m.access);
    }

    private static Method hostMethod(Class<?> type, String name, Class<?>... params) {
      try {
        Method m = type.getMethod(name, params);
        try { m.setAccessible(true); } catch (RuntimeException ignored) {}
        return m;
      } catch (NoSuchMethodException e) {
        return null;
      }
    }

    Object checkServerTrusted(Vm vm, Object rawChain, String authType, String host) {
      if (guestHost) return invokeGuestCheck(vm, CHECK_HOST_DESC, rawChain, authType, host);
      X509Certificate[] chain = (X509Certificate[]) vm.bridge.toHost(rawChain, X509Certificate[].class);
      if (hostCheck != null) return invokeHostCheck(hostCheck, chain, authType, host);
      try {
        manager.checkServerTrusted(chain, authType);
      } catch (CertificateException e) {
        if (!manager.getClass().getName().equals("sun.security.ssl.X509TrustManagerImpl")
            || !(isUnknownAuthType(e) || isKeyUsageMismatch(e)) || chain == null || chain.length == 0 || chain[0] == null)
          throw new Vm.Thrown(e);
        String mapped = leafAuthType(chain[0]);
        if (mapped.equals(authType)) throw new Vm.Thrown(e);
        try { manager.checkServerTrusted(chain, mapped); }
        catch (CertificateException e2) { throw new Vm.Thrown(e2); }
      }
      return anchoredChain(manager, chain);
    }

    Object checkServerTrusted(Vm vm, Object rawChain, Object ocspData, Object tlsSctData, String authType, String host) {
      if (guestOcsp) return invokeGuestCheck(vm, CHECK_OCSP_DESC, rawChain, ocspData, tlsSctData, authType, host);
      if (hostOcsp != null) {
        X509Certificate[] chain = (X509Certificate[]) vm.bridge.toHost(rawChain, X509Certificate[].class);
        return invokeHostCheck(hostOcsp, chain, (byte[]) vm.bridge.toHost(ocspData, byte[].class),
            (byte[]) vm.bridge.toHost(tlsSctData, byte[].class), authType, host);
      }
      return checkServerTrusted(vm, rawChain, authType, host);
    }

    boolean isSameTrustConfiguration(Vm vm, String h1, String h2) {
      if (guestSame) return (int) vm.call(raw, "isSameTrustConfiguration", SAME_CONFIG_DESC, h1, h2) != 0;
      if (hostSame != null) {
        try { return (Boolean) hostSame.invoke(manager, h1, h2); }
        catch (IllegalAccessException e) { throw new Vm.Thrown(new RuntimeException("Failed to call isSameTrustConfiguration", e)); }
        catch (InvocationTargetException e) {
          if (e.getCause() instanceof RuntimeException r) throw new Vm.Thrown(r);
          throw new Vm.Thrown(new RuntimeException("isSameTrustConfiguration failed", e.getCause()));
        }
      }
      return true;
    }

    private Object invokeGuestCheck(Vm vm, String desc, Object... args) {
      try {
        return vm.call(raw, "checkServerTrusted", desc, args);
      } catch (Vm.Thrown t) {
        if (vm.isInstance(t.value, "Ljava/security/cert/CertificateException;")
            || vm.isInstance(t.value, "Ljava/lang/RuntimeException;")
            || vm.isInstance(t.value, "Ljava/lang/Error;")) throw t;
        Throwable cause = t.value instanceof Throwable th ? th
            : t.value instanceof Obj o && o.data instanceof Throwable th ? th : null;
        if (cause != null) throw new Vm.Thrown(new CertificateException("checkServerTrusted failed", cause));
        CertificateException wrapped = new CertificateException("checkServerTrusted failed");
        Object guestWrap = vm.construct("Ljava/security/cert/CertificateException;", "(Ljava/lang/String;Ljava/lang/Throwable;)V",
            "checkServerTrusted failed", t.value);
        throw new Vm.Thrown(guestWrap != null ? guestWrap : wrapped);
      }
    }

    private Object invokeHostCheck(Method method, Object... args) {
      try {
        return method.invoke(manager, args);
      } catch (IllegalAccessException e) {
        throw new Vm.Thrown(new CertificateException("Failed to call checkServerTrusted", e));
      } catch (InvocationTargetException e) {
        if (e.getCause() instanceof CertificateException c) throw new Vm.Thrown(c);
        if (e.getCause() instanceof RuntimeException r) throw new Vm.Thrown(r);
        throw new Vm.Thrown(new CertificateException("checkServerTrusted failed", e.getCause()));
      }
    }

    private static boolean isUnknownAuthType(CertificateException e) {
      String message = e.getMessage();
      return message != null && message.startsWith("Unknown authType:");
    }

    private static boolean isKeyUsageMismatch(CertificateException e) {
      String message = e.getMessage();
      return message != null && message.startsWith("KeyUsage does not allow");
    }

    private static String leafAuthType(X509Certificate leaf) {
      String algorithm = leaf.getPublicKey().getAlgorithm();
      if ("EC".equalsIgnoreCase(algorithm) || "ECDSA".equalsIgnoreCase(algorithm)) return "ECDHE_ECDSA";
      if ("RSA".equalsIgnoreCase(algorithm)) {
        boolean[] usage = leaf.getKeyUsage();
        return usage != null && usage.length > 2 && !usage[0] && usage[2] ? "RSA" : "ECDHE_RSA";
      }
      if ("DSA".equalsIgnoreCase(algorithm)) return "DHE_DSS";
      return "UNKNOWN";
    }

    private static List<X509Certificate> anchoredChain(X509TrustManager manager, X509Certificate[] chain) {
      if (chain == null || chain.length == 0) return Collections.emptyList();
      try {
        X509Certificate[] issuers = manager.getAcceptedIssuers();
        if (issuers == null || issuers.length == 0) return Collections.unmodifiableList(Arrays.asList(chain));
        Set<TrustAnchor> anchors = new HashSet<>();
        for (X509Certificate issuer : issuers) {
          if (issuer.equals(chain[0])) return List.of(chain[0]);
          anchors.add(new TrustAnchor(issuer, null));
        }
        X509CertSelector target = new X509CertSelector();
        target.setCertificate(chain[0]);
        PKIXBuilderParameters params = new PKIXBuilderParameters(anchors, target);
        params.setRevocationEnabled(false);
        params.addCertStore(CertStore.getInstance("Collection", new CollectionCertStoreParameters(Arrays.asList(chain))));
        PKIXCertPathBuilderResult result = (PKIXCertPathBuilderResult) CertPathBuilder.getInstance("PKIX").build(params);
        List<X509Certificate> path = new ArrayList<>();
        for (var cert : result.getCertPath().getCertificates()) path.add((X509Certificate) cert);
        path.add(result.getTrustAnchor().getTrustedCert());
        return Collections.unmodifiableList(path);
      } catch (Exception e) {
        return Collections.unmodifiableList(Arrays.asList(chain));
      }
    }
  }

  private static InetAddress numeric(String text) {
    boolean four = text.matches("[0-9]{1,3}(\\.[0-9]{1,3}){3}");
    if (!four && !text.matches("[0-9A-Fa-f:.]*:[0-9A-Fa-f:.]*(%[0-9A-Za-z]+)?")) return null;
    try { return InetAddress.getByName(text); }
    catch (java.net.UnknownHostException e) { return null; }
  }

}
