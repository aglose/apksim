package fixture;

import static fixture.Check.*;

import android.content.Context;
import android.net.*;
import android.net.http.*;
import android.net.nsd.*;
import java.util.*;

/** Plain values of android.net, and services on a network of one. */
public final class Net {
  public static void run(Context context) throws Throwable {
    MacAddress m = MacAddress.fromString("02:0a:1B:ff:0:1");
    same("02:0a:1b:ff:00:01", m.toString());
    same(m, MacAddress.fromBytes(m.toByteArray()));
    yes(m.isLocallyAssigned() && m.getAddressType() == MacAddress.TYPE_UNICAST, "kind");
    same("02:0a:1b", m.toOuiString());
    yes(m.matches(MacAddress.fromString("02:0a:1b:00:00:00"), MacAddress.fromString("ff:ff:ff:00:00:00")), "matches");
    same("fe80:0:0:0:a:1bff:feff:1", m.getLinkLocalIpv6FromEui48Mac().getHostAddress());
    fails(IllegalArgumentException.class, () -> MacAddress.fromString("1:2:3"));

    ProxyInfo p = ProxyInfo.buildDirectProxy("Proxy", 8080, List.of("A.example", "b"));
    same("[Proxy] 8080 xl=a.example,b", p.toString());
    same(new String[]{"a.example", "b"}, p.getExclusionList());
    same(p, new ProxyInfo(p));
    same(null, android.net.Proxy.getDefaultHost());

    MailTo mail = MailTo.parse("mailto:a@example.com?subject=Hi%20there&cc=b@example.com&to=c@example.com");
    same("a@example.com, c@example.com", mail.getTo());
    same("Hi there", mail.getSubject());
    same("b@example.com", mail.getCc());
    fails(ParseException.class, () -> MailTo.parse("http://x"));

    UrlQuerySanitizer q = new UrlQuerySanitizer();
    q.setAllowUnregisteredParamaters(true);
    q.setUnregisteredParameterValueSanitizer(UrlQuerySanitizer.getSpaceLegal());
    q.registerParameter("raw", UrlQuerySanitizer.getAllButNulLegal());
    q.parseUrl("http://e.com/?name=Joe+%3Cb%3E&raw=%3Cb%3E%C3%A9&name=Sue&js=javascript:1");
    same("Sue", q.getValue("name"));
    same("Joe  b ", q.getParameterList().get(0).mValue);
    same("<b>\u00e9", q.getValue("raw"));
    same("", q.getValue("js"));

    SslCertificate c = new SslCertificate("CN=example.org,OU=Unit,O=\"Example, Inc\"", "CN=Root", new Date(0), new Date(1000L << 30));
    same("example.org", c.getIssuedTo().getCName());
    same("Example, Inc", c.getIssuedTo().getOName());
    same("Unit", c.getIssuedTo().getUName());
    same("Root", SslCertificate.restoreState(SslCertificate.saveState(c)).getIssuedBy().getCName());
    same(new Date(0), SslCertificate.restoreState(SslCertificate.saveState(c)).getValidNotBeforeDate());
    SslError e = new SslError(SslError.SSL_EXPIRED, c, "https://example.org");
    e.addError(SslError.SSL_UNTRUSTED);
    same(SslError.SSL_UNTRUSTED, e.getPrimaryError());
    yes(e.hasError(SslError.SSL_EXPIRED) && !e.hasError(SslError.SSL_IDMISMATCH), "errors");
    // Earlier parts can exchange loopback traffic in this guest. Only the guest's UID is tracked.
    long packets = TrafficStats.getTotalRxPackets();
    yes(packets >= 0, "guest packet counter");
    same(packets, TrafficStats.getUidRxPackets(android.os.Process.myUid()));
    same(0L, TrafficStats.getUidRxPackets(android.os.Process.myUid() + 1));

    services((NsdManager) context.getSystemService(Context.NSD_SERVICE));
  }

  private static void services(NsdManager nsd) {
    List<String> log = new ArrayList<>();
    NsdManager.DiscoveryListener find = new NsdManager.DiscoveryListener() {
      @Override public void onStartDiscoveryFailed(String type, int error) { log.add("start failed " + error); }
      @Override public void onStopDiscoveryFailed(String type, int error) { log.add("stop failed " + error); }
      @Override public void onDiscoveryStarted(String type) { log.add("started " + type); }
      @Override public void onDiscoveryStopped(String type) { log.add("stopped"); }
      @Override public void onServiceFound(NsdServiceInfo s) { log.add("found " + s.getServiceName() + " " + s.getServiceType()); }
      @Override public void onServiceLost(NsdServiceInfo s) { log.add("lost " + s.getServiceName()); }
    };
    nsd.discoverServices("_http._tcp.", NsdManager.PROTOCOL_DNS_SD, (Network) null, Runnable::run, find);
    NsdServiceInfo s = new NsdServiceInfo();
    s.setServiceName("Mine");
    s.setServiceType("_http._tcp");
    s.setPort(8080);
    s.setAttribute("path", "/x");
    NsdManager.RegistrationListener mine = new NsdManager.RegistrationListener() {
      @Override public void onRegistrationFailed(NsdServiceInfo s, int error) { log.add("failed"); }
      @Override public void onUnregistrationFailed(NsdServiceInfo s, int error) { log.add("failed"); }
      @Override public void onServiceRegistered(NsdServiceInfo s) { log.add("registered " + s.getServiceName()); }
      @Override public void onServiceUnregistered(NsdServiceInfo s) { log.add("unregistered"); }
    };
    nsd.registerService(s, NsdManager.PROTOCOL_DNS_SD, Runnable::run, mine);
    nsd.resolveService(s, Runnable::run, new NsdManager.ResolveListener() {
      @Override public void onResolveFailed(NsdServiceInfo s, int error) { log.add("unresolved"); }
      @Override public void onServiceResolved(NsdServiceInfo s) { log.add("resolved " + s.getPort() + new String(s.getAttributes().get("path")) + s.getHost().isLoopbackAddress()); }
    });
    nsd.unregisterService(mine);
    nsd.stopServiceDiscovery(find);
    same(List.of("started _http._tcp.", "registered Mine", "found Mine _http._tcp.", "resolved 8080/xtrue", "unregistered", "lost Mine", "stopped"), log);
  }
}
