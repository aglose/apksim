package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import java.io.*;
import java.net.*;
import java.nio.channels.UnresolvedAddressException;
import java.util.*;
import java.util.jar.JarFile;

/**
 * Sockets and URLs. An app has the network a host process has, except under --no-network, where every call that
 * would leave the process fails as it does on a phone in airplane mode. file: and jar: URLs only reach the guest's
 * own files and its APK, whoever opens them.
 */
final class GuestNet {
  private static final String URL = "Ljava/net/URL;", STRING = "Ljava/lang/String;", ADDRESS = "Ljava/net/InetAddress;",
      SOCKET = "Ljava/net/Socket;", SOCKET_ADDRESS = "Ljava/net/SocketAddress;";

  // ---- URLs ----

  /** The path of an APK entry, as ClassLoader.getResource names it. */
  static URL apkUrl(Vm vm, String apk, String entry) throws IOException {
    return url(vm, null, "jar:file:" + apk + "!/" + entry);
  }

  static URL url(Vm vm, URL context, String spec) throws IOException {
    String text = spec.trim();
    int colon = text.indexOf(':');
    String protocol = colon > 0 && text.substring(0, colon).matches("[A-Za-z][A-Za-z0-9+.-]*") ? text.substring(0, colon).toLowerCase(Locale.ROOT) : null;
    if (protocol == null) {
      if (context == null) throw new MalformedURLException("no protocol: " + spec);
      return new URL(context, spec);
    }
    if (vm.system.urls != null) {
      Object made = vm.call(vm.system.urls, "createURLStreamHandler", "(Ljava/lang/String;)Ljava/net/URLStreamHandler;", protocol);
      if (made != null) return new URL(context, spec, (URLStreamHandler) vm.bridge.toHost(made, URLStreamHandler.class));
    }
    if (!Set.of("http", "https", "file", "jar", "ftp").contains(protocol)) throw new MalformedURLException("unknown protocol: " + protocol);
    return new URL(context, spec, new Handler(vm, protocol));
  }

  private static final class Handler extends URLStreamHandler {
    private final Vm vm;
    private final String protocol;
    Handler(Vm vm, String protocol) { this.vm = vm; this.protocol = protocol; }

    @Override protected int getDefaultPort() {
      return switch (protocol) { case "http" -> 80; case "https" -> 443; case "ftp" -> 21; default -> -1; };
    }
    // The library would look host names up to compare URLs.
    @Override protected boolean hostsEqual(URL a, URL b) { return Objects.requireNonNullElse(a.getHost(), "").equalsIgnoreCase(Objects.requireNonNullElse(b.getHost(), "")); }
    @Override protected int hashCode(URL u) { return u.toExternalForm().hashCode(); }

    @Override protected void parseURL(URL u, String spec, int start, int limit) {
      if (protocol.equals("jar") && !spec.regionMatches(start, "/", 0, 1) && spec.substring(start, limit).contains("!/")) {
        setURL(u, "jar", "", -1, "", null, spec.substring(start, limit), null, u.getRef());
        return;
      }
      if (protocol.equals("jar")) { // relative to an entry
        String base = u.getFile(), rest = spec.substring(start, limit);
        int bang = base.indexOf("!/");
        if (bang < 0) throw new IllegalArgumentException("no !/ in " + base);
        // URL has already set a lone fragment on the same entry. An empty relative path, by itself, names its folder.
        if (start == limit && limit < spec.length() && spec.charAt(limit) == '#') return;
        String entry = rest.startsWith("/") ? rest : base.substring(bang + 1, Math.max(bang + 1, base.lastIndexOf('/')) + 1) + rest;
        // As the platform's own handler: what leads above the archive's root stays there.
        java.util.ArrayDeque<String> parts = new java.util.ArrayDeque<>();
        String[] all = entry.substring(1).split("/", -1);
        for (int i = 0; i < all.length; i++) {
          boolean up = all[i].equals("..");
          if (up) parts.pollLast();
          if (!up && !all[i].equals(".")) parts.add(all[i]);
          else if (i == all.length - 1) parts.add("");
        }
        setURL(u, "jar", "", -1, "", null, base.substring(0, bang + 2) + String.join("/", parts), null, u.getRef());
        return;
      }
      super.parseURL(u, spec, start, limit);
    }

    @Override protected URLConnection openConnection(URL u) throws IOException { return openConnection(u, null); }
    @Override protected URLConnection openConnection(URL u, Proxy proxy) throws IOException {
      switch (protocol) {
        case "file": return new Local(vm, u, null, java.net.URLDecoder.decode(u.getPath().replace("+", "%2B"), "UTF-8"));
        case "jar": {
          int bang = u.getFile().indexOf("!/");
          String archive = u.getFile().substring(0, bang);
          if (!archive.startsWith("file:")) throw new IOException("jar URL over " + archive);
          return new Local(vm, u, java.net.URLDecoder.decode(archive.substring(5).replace("+", "%2B"), "UTF-8"), java.net.URLDecoder.decode(u.getFile().substring(bang + 2).replace("+", "%2B"), "UTF-8"));
        }
        case "ftp": throw new UnsupportedOperationException("ftp: URLs");
      }
      if (vm.replay != null) return vm.replay.open(vm, u);
      if (!vm.network) return new Offline(u);
      if (proxy == null && (vm.net.interceptHttp(u.getHost()) || GuestHttpCallbacks.hasCache(vm))) return GuestHttp.open(vm, u);
      URLConnection c = JdkHttp.open(vm, u, proxy);
      return Connectivity.track(vm, c) ? c : new Offline(u);
    }
  }

  /** A guest file, or an entry of a guest archive. */
  private static final class Local extends URLConnection {
    private final Vm vm;
    private final String archive, path;
    private InputStream in;
    private long size = -1;
    Local(Vm vm, URL u, String archive, String path) { super(u); this.vm = vm; this.archive = archive; this.path = path; }

    @Override public void connect() throws IOException {
      if (connected) return;
      if (archive == null) {
        in = vm.storage.open(path);
        size = in.available();
      } else {
        byte[] bytes = GuestZip.entry(vm, archive, path);
        if (bytes == null) throw new FileNotFoundException("JAR entry " + path + " not found in " + archive);
        in = new ByteArrayInputStream(bytes);
        size = bytes.length;
      }
      connected = true;
    }
    @Override public InputStream getInputStream() throws IOException { connect(); return in; }
    @Override public long getContentLengthLong() {
      try { connect(); } catch (IOException e) { return -1; }
      return size;
    }
    @Override public int getContentLength() { return (int) Math.min(Integer.MAX_VALUE, getContentLengthLong()); }
    @Override public String getContentType() { return guessContentTypeFromName(path); }
  }

  private static IOException unknown(String host) {
    return new UnknownHostException("Unable to resolve host \"" + host + "\": No address associated with hostname");
  }

  /** An HTTP request that never leaves: every attempt fails as name lookup does without a network. */
  private static final class Offline extends HttpURLConnection {
    Offline(URL u) { super(u); }
    @Override public void connect() throws IOException { throw unknown(url.getHost()); }
    @Override public InputStream getInputStream() throws IOException { throw unknown(url.getHost()); }
    @Override public OutputStream getOutputStream() throws IOException { throw unknown(url.getHost()); }
    @Override public int getResponseCode() throws IOException { throw unknown(url.getHost()); }
    @Override public void disconnect() {}
    @Override public boolean usingProxy() { return false; }
  }

  // ---- sockets ----

  private static boolean literal(String host) {
    return host.isEmpty() || host.equalsIgnoreCase("localhost") || host.contains(":") || host.matches("[0-9]{1,3}(\\.[0-9]{1,3}){3}");
  }

  static IOException unreachable(Object to) {
    return new ConnectException("failed to connect to " + to + ": connect failed: ENETUNREACH (Network is unreachable)");
  }

  /** Calls that would send something. They run only when the app has a network. */
  private static final Map<String, Set<String>> SENDS = Map.of(
      SOCKET, Set.of("connect"),
      "Ljavax/net/SocketFactory;", Set.of("createSocket"),
      "Ljavax/net/ssl/SSLSocketFactory;", Set.of("createSocket"),
      "Ljavax/net/ssl/SSLSocket;", Set.of("connect"),
      "Ljava/net/DatagramSocket;", Set.of("send", "connect"),
      "Ljava/net/MulticastSocket;", Set.of("send", "connect", "joinGroup"),
      "Ljava/nio/channels/SocketChannel;", Set.of("connect"),
      "Ljava/nio/channels/DatagramChannel;", Set.of("send", "connect", "join"),
      "Ljava/nio/channels/AsynchronousSocketChannel;", Set.of("connect"),
      ADDRESS, Set.of("isReachable"));
  /** Calls that open a port of the host. */
  private static final Map<String, Set<String>> LISTENS = Map.of(
      "Ljava/net/ServerSocket;", Set.of("bind", "<init>"),
      "Ljava/net/DatagramSocket;", Set.of("bind"),
      "Ljava/nio/channels/ServerSocketChannel;", Set.of("bind"),
      "Ljava/nio/channels/DatagramChannel;", Set.of("bind"),
      "Ljava/nio/channels/AsynchronousServerSocketChannel;", Set.of("bind"),
      "Ljavax/net/ServerSocketFactory;", Set.of("createServerSocket"),
      "Ljavax/net/ssl/SSLServerSocketFactory;", Set.of("createServerSocket"));

  static Core.Op op(String owner, String name, String desc, String[] params) {
    // Count only guest calls. A JDK HTTPS connection can itself use a socket or a replay stream.
    if ((owner.equals(SOCKET) || owner.equals("Ljavax/net/ssl/SSLSocket;"))
        && (name.equals("getInputStream") || name.equals("getOutputStream"))) {
      Core.Op delegate = Core.find(HostApi.type(owner), owner, name, desc, params);
      if (delegate == null) return null;
      return (vm, self, a) -> {
        Object endpoint = self instanceof Obj o ? Bridge.value(o) : self;
        Object stream = delegate.call(vm, self, a);
        if (endpoint instanceof Socket sock) {
          if (stream instanceof InputStream in) stream = vm.net.tapInput(sock, in);
          else if (stream instanceof OutputStream out) stream = vm.net.tapOutput(sock, out);
        }
        return NetworkUsage.stream(vm, endpoint, stream);
      };
    }
    // URL.openConnection is lazy. It can be opened on Wi-Fi and used only once the app is offline.
    if ((owner.equals("Ljava/net/URLConnection;") || owner.equals("Ljava/net/HttpURLConnection;") || owner.equals("Ljavax/net/ssl/HttpsURLConnection;"))
        && (name.equals("connect") || name.equals("getInputStream") || name.equals("getOutputStream") || name.equals("getResponseCode")
            || name.equals("getResponseMessage") || name.equals("getContent") || name.startsWith("getHeaderField")
            || name.equals("getErrorStream") || name.startsWith("getContentLength") || name.equals("getContentType"))) {
      Core.Op delegate = Core.find(HostApi.type(owner), owner, name, desc, params);
      if (delegate == null) return null;
      return (vm, self, a) -> {
        if (!((self instanceof Obj o ? Bridge.value(o) : self) instanceof HttpURLConnection http))
          return delegate.call(vm, self, a);
        if (!Connectivity.track(vm, http)) throw unknown(http.getURL().getHost());
        // Replay owns its connection and also handles direct calls made by the host library.
        Traffic traffic = vm.replay == null ? Connectivity.traffic(vm, http) : null;
        if (traffic == null) return NetworkUsage.stream(vm, http, delegate.call(vm, self, a));
        traffic.connect(http.getConnectTimeout());
        if (!name.equals("connect") && !name.equals("getOutputStream")) traffic.reply(http.getReadTimeout());
        if (!Connectivity.online(vm)) throw unknown(http.getURL().getHost());
        Object value = delegate.call(vm, self, a);
        if (ArtRecorder.netOn && vm.recorder != null && !(http instanceof GuestHttp.Observed)
            && (name.equals("getResponseCode") || name.equals("getInputStream") || name.equals("getErrorStream"))) {
          vm.recorder.recordHttp(http);
        }
        if (value instanceof InputStream in) value = traffic.input(in, http.getReadTimeout());
        else if (value instanceof OutputStream out) value = traffic.output(out);
        return NetworkUsage.stream(vm, http, value);
      };
    }
    if (owner.equals("Ljavax/net/ssl/SSLSocketFactory;") && name.equals("createSocket")
        && desc.equals("(Ljava/net/Socket;Ljava/lang/String;IZ)Ljava/net/Socket;")) {
      Core.Op delegate = Core.find(HostApi.type(owner), owner, name, desc, params);
      return (vm, self, a) -> {
        Socket under = (Socket) vm.bridge.toHost(a[0], Socket.class);
        javax.net.ssl.SSLSocketFactory factory = (javax.net.ssl.SSLSocketFactory) vm.bridge.toHost(self, javax.net.ssl.SSLSocketFactory.class);
        if (under instanceof GuestSocket raw && raw.wire != null)
          return new ReplayTls(vm, raw, (String) a[1], (int) a[2], (int) a[3] != 0, factory);
        Object made = delegate.call(vm, self, a);
        if (made instanceof Socket ssl && vm.net.observing())
          vm.net.registerTap(ssl, (String) a[1], (int) a[2], true);
        return made;
      };
    }
    boolean sends = SENDS.getOrDefault(owner, Set.of()).contains(name) || owner.equals(SOCKET) && name.equals("<init>") && params.length > 1;
    // A socket layered over another one, and an unconnected or unbound one, sends nothing itself.
    if (name.equals("createSocket") && (params.length == 0 || params[0].equals(SOCKET))) sends = false;
    boolean listens = LISTENS.getOrDefault(owner, Set.of()).contains(name) && !(params.length == 0 && !name.equals("bind"));
    // A DatagramSocket made with a port has it at once.
    boolean holds = listens || name.equals("<init>") && params.length != 0
        && (owner.equals("Ljava/net/DatagramSocket;") || owner.equals("Ljava/net/MulticastSocket;"));
    if (!sends && !holds) return null;
    Class<?> c = HostApi.type(owner);
    Core.Op library = Core.find(c, owner, name, desc, params);
    if (library == null) return null;
    boolean listening = listens;
    return (vm, self, a) -> {
      if (holds && (vm.network || !listening)) {
        Object made = library.call(vm, self, a), port = name.startsWith("create") ? made : self;
        if ((port instanceof Obj o ? o.data : port) instanceof Closeable open) vm.threads.track(open);
        return made;
      }
      if (vm.network || owner.equals(SOCKET) && name.equals("connect") && (self instanceof Obj o ? o.data : self) instanceof GuestSocket) return library.call(vm, self, a);
      if (listening) throw new BindException("bind failed: EACCES (Permission denied)");
      if (a.length != 0 && a[0] instanceof String host && !literal(host)) throw unknown(host);
      Object to = a.length == 0 ? null : a[0] instanceof Obj o ? Bridge.value(o) : a[0];
      if (to instanceof InetSocketAddress address && address.isUnresolved()) {
        if (owner.startsWith("Ljava/nio/")) throw new UnresolvedAddressException();
        throw unknown(address.getHostString());
      }
      if (name.equals("isReachable")) return 0;
      if (name.equals("send")) throw new IOException("sendto failed: ENETUNREACH (Network is unreachable)");
      throw unreachable(to);
    };
  }

  static void install(HostHooks.Table t) {
    GuestHttpCallbacks.install(t);
    GuestSocket.install(t);
    t.on(URL, "openStream()Ljava/io/InputStream;", (vm, self, a) -> {
      URLConnection c = ((URL) vm.bridge.toHost(self, URL.class)).openConnection();
      if (vm.replay == null && c instanceof HttpURLConnection http && Connectivity.online(vm)) {
        Traffic traffic = Connectivity.traffic(vm, http);
        if (traffic != null) {
          traffic.connect(c.getConnectTimeout());
          traffic.reply(c.getReadTimeout());
          return NetworkUsage.stream(vm, c, traffic.input(c.getInputStream(), c.getReadTimeout()));
        }
      }
      return NetworkUsage.stream(vm, c, c.getInputStream());
    });
    t.on(URL, "<init>(" + STRING + ")V", (vm, self, a) -> { ((Obj) self).data = url(vm, null, text(a[0])); return null; });
    t.on(URL, "<init>(" + URL + STRING + ")V", (vm, self, a) -> { ((Obj) self).data = url(vm, (URL) vm.bridge.toHost(a[0], URL.class), text(a[1])); return null; });
    t.on(URL, "<init>(" + STRING + STRING + STRING + ")V", (vm, self, a) -> { ((Obj) self).data = url(vm, null, join(a[0], a[1], -1, a[2])); return null; });
    t.on(URL, "<init>(" + STRING + STRING + "I" + STRING + ")V", (vm, self, a) -> { ((Obj) self).data = url(vm, null, join(a[0], a[1], (int) a[2], a[3])); return null; });
    t.on("Ljava/net/URI;", "toURL()" + URL, (vm, self, a) -> {
      URI uri = (URI) vm.bridge.toHost(self, URI.class);
      if (!uri.isAbsolute()) throw new IllegalArgumentException("URI is not absolute");
      return url(vm, null, uri.toString());
    });
    t.on(URL, "setURLStreamHandlerFactory(Ljava/net/URLStreamHandlerFactory;)V", (vm, self, a) -> {
      if (vm.system.urls != null) throw new Error("factory already defined");
      vm.system.urls = a[0];
      return null;
    });
    // The JDK's connections see none: with one, they hide the HttpOnly cookies from the app. GuestRequest asks the app's.
    String cookies = "Ljava/net/CookieHandler;";
    t.on(cookies, "getDefault()" + cookies, (vm, self, a) -> vm.system.cookies);
    t.on(cookies, "setDefault(" + cookies + ")V", (vm, self, a) -> { vm.system.cookies = a[0]; return null; });
    t.on("Ljava/net/HttpURLConnection;", "setFollowRedirects(Z)V", (vm, self, a) -> { HttpURLConnection.setFollowRedirects((int) a[0] != 0); return null; });

    t.on(ADDRESS, "getByName(" + STRING + ")" + ADDRESS, (vm, self, a) -> addresses(vm, (String) a[0])[0]);
    t.on(ADDRESS, "getAllByName(" + STRING + ")[" + ADDRESS, (vm, self, a) -> addresses(vm, (String) a[0]));
    // Never the host's name or address.
    t.on(ADDRESS, "getLocalHost()" + ADDRESS, (vm, self, a) -> InetAddress.getByAddress("localhost", new byte[]{127, 0, 0, 1}));
    for (String name : new String[]{"getHostName", "getCanonicalHostName"})
      t.on(ADDRESS, name + "()" + STRING, (vm, self, a) -> {
        InetAddress address = (InetAddress) vm.bridge.toHost(self, InetAddress.class);
        if (vm.network) return name.equals("getHostName") ? address.getHostName() : address.getCanonicalHostName();
        String known = address.toString().split("/")[0];
        return known.isEmpty() ? address.getHostAddress() : known;
      });
    String socketAddress = "Ljava/net/InetSocketAddress;";
    t.on(socketAddress, "<init>(" + STRING + "I)V", (vm, self, a) -> {
      String host = (String) a[0];
      if (host == null) throw new IllegalArgumentException("hostname can't be null");
      if (Connectivity.online(vm) && !literal(host)) {
        if (vm.net.routeForHost(host) != null || vm.replay != null || vm.net.inspector.answers(host)) {
          ((Obj) self).data = new InetSocketAddress(addresses(vm, host)[0], (int) a[1]);
          return null;
        }
      }
      ((Obj) self).data = vm.network || literal(host) ? new InetSocketAddress(host, (int) a[1]) : InetSocketAddress.createUnresolved(host, (int) a[1]);
      return null;
    });
    // Android's list for an app without a network. The host's interfaces, names and addresses stay private.
    String nic = "Ljava/net/NetworkInterface;";
    t.on(nic, "getNetworkInterfaces()Ljava/util/Enumeration;", (vm, self, a) -> Collections.emptyEnumeration());
    t.on(nic, "getByName(" + STRING + ")" + nic, (vm, self, a) -> { Objects.requireNonNull(a[0]); return null; });
    t.on(nic, "getByInetAddress(" + ADDRESS + ")" + nic, (vm, self, a) -> { Objects.requireNonNull(a[0]); return null; });
  }

  private static String text(Object spec) throws MalformedURLException {
    if (spec == null) throw new MalformedURLException("null URL");
    return (String) spec;
  }
  private static String join(Object protocol, Object host, int port, Object file) {
    String name = (String) host, path = (String) file;
    if (name != null && name.contains(":") && !name.startsWith("[")) name = "[" + name + "]";
    return protocol + ":" + (name == null || name.isEmpty() ? "" : "//" + name + (port == -1 ? "" : ":" + port)) + path;
  }

  static InetAddress[] addresses(Vm vm, String host) throws IOException {
    if (host == null || literal(host)) return InetAddress.getAllByName(host);
    if (!Connectivity.online(vm)) {
      IOException err = unknown(host);
      vm.net.recordLookupFailure(host, err);
      throw err;
    }
    InetAddress[] mapped = vm.net.resolveMapped(host);
    if (mapped != null) return mapped;
    if (vm.replay != null || vm.net.inspector.answers(host))
      return new InetAddress[]{vm.net.placeholderAddress(host)};
    if (vm.network) {
      try { return InetAddress.getAllByName(host); }
      catch (UnknownHostException e) {
        vm.net.recordLookupFailure(host, e);
        throw e;
      }
    }
    IOException err = unknown(host);
    vm.net.recordLookupFailure(host, err);
    throw err;
  }

  private GuestNet() {}
}
