package android.net;

/** The proxy of the device, which has none unless the app's own system properties name one. */
public final class Proxy {
  public static final String PROXY_CHANGE_ACTION = "android.intent.action.PROXY_CHANGE";
  @Deprecated public static final String EXTRA_PROXY_INFO = "android.intent.extra.PROXY_INFO";
  @Deprecated public static String getHost(android.content.Context context) { return getDefaultHost(); }
  @Deprecated public static int getPort(android.content.Context context) { return getDefaultPort(); }
  @Deprecated public static String getDefaultHost() {
    String host = System.getProperty("http.proxyHost");
    return host == null || host.isEmpty() ? null : host;
  }
  @Deprecated public static int getDefaultPort() {
    if (getDefaultHost() == null) return -1;
    try { return Integer.parseInt(System.getProperty("http.proxyPort")); } catch (NumberFormatException e) { return -1; }
  }
}
