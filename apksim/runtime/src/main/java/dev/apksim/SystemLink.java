package dev.apksim;

import static org.robolectric.Shadows.shadowOf;

import android.app.Application;
import android.content.ComponentName;
import android.content.Intent;
import android.content.IntentFilter;
import android.content.pm.ActivityInfo;
import android.content.pm.ApplicationInfo;
import android.content.pm.PackageInfo;
import android.os.Parcel;
import android.os.PatternMatcher;
import java.io.ByteArrayInputStream;
import java.io.IOException;
import java.io.InputStream;
import java.nio.charset.StandardCharsets;
import java.nio.file.Path;
import java.util.ArrayList;
import java.util.Base64;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.zip.ZipFile;
import javax.xml.parsers.DocumentBuilderFactory;
import org.w3c.dom.Element;
import org.w3c.dom.Node;
import org.w3c.dom.NodeList;

/**
 * The link to a system process running several apps (`apksim os`, docs/multi-app.md phase 3). The system tells this
 * instance about the other apps (`system peer APK`); this instance's PackageManager then holds the ones its manifest's
 * {@code <queries>} make visible, as Android 11's package visibility does, and an intent for one of their activities
 * goes to the system instead of being dropped: a line on stderr, which the system reads from the instance's output
 * (`[apksim] system: start ID INTENT APK`). The system opens that app and hands it the intent (`system deliver TOKEN
 * INTENT`); when an activity started for a result finishes there, its result goes back the same way (`[apksim]
 * system: result TOKEN CODE DATA`, then `system result ID CODE DATA` to the requester). Intents travel as base64 of
 * their Parcel. Without peers nothing here runs and an intent leaving the app is handled as before.
 */
final class SystemLink {
  static final String MARK = "[apksim] system: ";
  /** The token an intent delivered by the system carries until the activity it starts is on the stack. */
  static final String TOKEN_EXTRA = "dev.apksim.system.token";

  /** An exported activity of another app and the filters it declares. */
  record PeerActivity(ComponentName name, List<IntentFilter> filters) {}

  /**
   * Another app the system runs: its package, APK, label, its exported activities and services, and the class names of
   * its services that are not exported (binding one is refused with a SecurityException, as on a device).
   */
  record Peer(String pkg, String apk, String label, List<PeerActivity> activities, List<PeerActivity> services,
      List<String> privateServices, List<PeerProvider> providers, List<String> permissions) {}

  /**
   * A content provider of another app, as its manifest declares it: its authorities, whether other apps may reach it
   * (exported), or only through a URI grant (grantUriPermissions), and the permissions a caller must hold.
   */
  record PeerProvider(String className, List<String> authorities, boolean exported, boolean grants,
      String readPermission, String writePermission) {}

  // Read from binder threads too (RemoteProviders, RemoteBroadcasts); written from Host's.
  private static final Map<String, Peer> PEERS = java.util.Collections.synchronizedMap(new LinkedHashMap<>());
  /** The peers this app's PackageManager shows (package visibility): only their services can be bound. */
  private static final java.util.Set<String> VISIBLE = java.util.concurrent.ConcurrentHashMap.newKeySet();

  /** The uid of each app that has called or been called here: its process picks it. */
  private static final Map<String, Integer> UIDS = new java.util.HashMap<>();

  private SystemLink() {}

  /** The peers now, for a loop on any thread: an app starts activities from its own while one is added. */
  private static List<Peer> peers() {
    synchronized (PEERS) {
      return List.copyOf(PEERS.values());
    }
  }

  /** `system peer APK`: another app the system runs. Answers "ok PACKAGE visible|hidden". */
  static String addPeer(Application app, String apk) throws Exception {
    Peer p = parse(Path.of(apk));
    if (p.pkg().equals(app.getPackageName())) return "ok " + p.pkg() + " self";
    PEERS.put(p.pkg(), p);
    boolean visible = visible(app, p);
    if (visible) VISIBLE.add(p.pkg());
    else VISIBLE.remove(p.pkg());
    if (visible) install(app, p);
    RemoteProviders.peer(app, p, visible);
    return "ok " + p.pkg() + (visible ? " visible" : " hidden");
  }

  /**
   * The exported activity of another app an implicit intent goes to, or null. Starting an activity is not limited
   * by package visibility, so every peer is searched, not only the ones this app's PackageManager shows.
   */
  static ComponentName resolve(Intent intent) {
    if (PEERS.isEmpty()) return null;
    Intent probe = new Intent(intent);
    probe.addCategory(Intent.CATEGORY_DEFAULT);  // startActivity resolves with MATCH_DEFAULT_ONLY
    for (Peer p : peers()) {
      if (intent.getPackage() != null && !intent.getPackage().equals(p.pkg())) continue;
      for (PeerActivity a : p.activities()) {
        for (IntentFilter f : a.filters()) {
          if (f.match(null, probe, false, "apksim") >= 0) return a.name();
        }
      }
    }
    return null;
  }

  /** Whether an explicit component of another app is one the system can start: a peer's exported activity. */
  static boolean startable(ComponentName c) {
    Peer p = PEERS.get(c.getPackageName());
    if (p == null) return false;
    for (PeerActivity a : p.activities()) if (a.name().getClassName().equals(c.getClassName())) return true;
    return false;
  }

  /**
   * The exported service of another app a bindService intent goes to, or null: explicit, or by its filters with the
   * package set (an implicit intent with neither throws, as ContextImpl's validateServiceIntent does from target 21).
   * Unlike starting an activity, binding is limited by package visibility: a peer this app cannot see has no services
   * for it, as the device's AppsFilter makes them unresolvable.
   */
  static ComponentName resolveService(Intent intent) {
    if (PEERS.isEmpty()) return null;
    ComponentName c = intent.getComponent();
    if (c == null && intent.getPackage() == null) {
      for (Peer p : peers()) {
        for (PeerActivity s : p.services()) {
          for (IntentFilter f : s.filters()) {
            if (f.match(null, intent, false, "apksim") >= 0) throw new IllegalArgumentException("Service Intent must be explicit: " + intent);
          }
        }
      }
      return null;
    }
    for (Peer p : peers()) {
      if (!VISIBLE.contains(p.pkg())) continue;
      if (c != null && !c.getPackageName().equals(p.pkg())) continue;
      if (c == null && intent.getPackage() != null && !intent.getPackage().equals(p.pkg())) continue;
      for (PeerActivity s : p.services()) {
        if (c != null) {
          if (s.name().getClassName().equals(c.getClassName())) return s.name();
          continue;
        }
        for (IntentFilter f : s.filters()) if (f.match(null, intent, false, "apksim") >= 0) return s.name();
      }
    }
    return null;
  }

  /** Whether an explicit intent names a service of another app that is not exported. */
  static boolean privateService(Intent intent) {
    ComponentName c = intent.getComponent();
    if (c == null) return false;
    Peer p = PEERS.get(c.getPackageName());
    return p != null && VISIBLE.contains(p.pkg()) && p.privateServices().contains(c.getClassName());
  }

  /** The APK of another app, by its package. */
  static String apkOf(String pkg) {
    return PEERS.get(pkg).apk();
  }

  /** Another app the system runs, by its package, or null. */
  static Peer peer(String pkg) {
    return PEERS.get(pkg);
  }

  /** Whether any other app runs beside this one (`apksim os`). */
  static boolean linked() {
    return !PEERS.isEmpty();
  }

  /** A line for the system process, which reads this instance's output. */
  static void send(String line) {
    System.err.println(MARK + line);
  }

  /** Hands an intent for another app to the system. {@code id} is this app's request (0: not for a result). */
  static void start(int id, Intent intent, ComponentName target) {
    Intent out = new Intent(intent).setComponent(target);
    RemoteProviders.grantFor(out, target.getPackageName(), true);
    System.err.println(MARK + "start " + id + " " + encode(out) + " " + PEERS.get(target.getPackageName()).apk());
  }

  /** The result of an activity the system started here for another app. */
  static void result(int token, int code, Intent data) {
    System.err.println(MARK + "result " + token + " " + code + " " + (data == null ? "-" : encode(data)));
  }

  static String encode(Intent intent) {
    Parcel p = Parcel.obtain();
    try {
      intent.writeToParcel(p, 0);
      return Base64.getEncoder().encodeToString(p.marshall());
    } finally {
      p.recycle();
    }
  }

  static Intent decode(String b64) {
    if (b64.equals("-")) return null;
    byte[] bytes = Base64.getDecoder().decode(b64);
    Parcel p = Parcel.obtain();
    try {
      p.unmarshall(bytes, 0, bytes.length);
      p.setDataPosition(0);
      return Intent.CREATOR.createFromParcel(p);
    } finally {
      p.recycle();
    }
  }

  private static boolean installed(Application app, String pkg) {
    try {
      app.getPackageManager().getPackageInfo(pkg, 0);
      return true;
    } catch (Exception e) {
      return false;
    }
  }

  /**
   * An app that binds a service here, asks a provider or sends a broadcast is seen from then on, whatever this one's
   * {@code <queries>} say (AppsFilterBase.mImplicitlyQueryable, android-17.0.0_r1). Without its components: this runs on
   * binder threads, and Robolectric keeps intent filters in maps that have no lock. Its uid is known from then on too.
   */
  static synchronized void met(Application app, String pkg, int uid) {
    UIDS.put(pkg, uid);
    Peer p = PEERS.get(pkg);
    if (p == null) return;
    var pm = shadowOf(app.getPackageManager());
    if (!installed(app, pkg)) pm.installPackage(info(p));
    else pm.getInternalMutablePackageInfo(pkg).applicationInfo.uid = uid;
  }

  private static PackageInfo info(Peer p) {
    ApplicationInfo ai = new ApplicationInfo();
    ai.packageName = p.pkg();
    ai.uid = UIDS.getOrDefault(p.pkg(), 0);
    ai.nonLocalizedLabel = p.label();
    ai.sourceDir = ai.publicSourceDir = p.apk();
    ai.flags |= ApplicationInfo.FLAG_INSTALLED;
    ai.enabled = true;
    PackageInfo pi = new PackageInfo();
    pi.packageName = p.pkg();
    pi.applicationInfo = ai;
    return pi;
  }

  private static synchronized void install(Application app, Peer p) {
    if (installed(app, p.pkg())) return;
    var pm = shadowOf(app.getPackageManager());
    PackageInfo pi = info(p);
    ApplicationInfo ai = pi.applicationInfo;
    pm.installPackage(pi);
    for (PeerActivity a : p.services()) {
      android.content.pm.ServiceInfo info = new android.content.pm.ServiceInfo();
      info.name = a.name().getClassName();
      info.packageName = p.pkg();
      info.exported = true;
      info.enabled = true;
      info.applicationInfo = ai;
      pm.addOrUpdateService(info);
      for (IntentFilter f : a.filters()) pm.addIntentFilterForService(a.name(), f);
    }
    for (PeerActivity a : p.activities()) {
      ActivityInfo info = new ActivityInfo();
      info.name = a.name().getClassName();
      info.packageName = p.pkg();
      info.exported = true;
      info.enabled = true;
      info.applicationInfo = ai;
      pm.addOrUpdateActivity(info);
      for (IntentFilter f : a.filters()) pm.addIntentFilterForActivity(a.name(), f);
    }
  }

  /**
   * Package visibility (Android 11): an app targeting 30 or later sees another package only when it asks for all,
   * names the package in {@code <queries>}, or queries an intent one of its activities handles. Below 30 it sees all.
   */
  private static boolean visible(Application app, Peer p) throws Exception {
    if (app.getApplicationInfo().targetSdkVersion < 30) return true;
    String own = System.getProperty("apksim.apk");
    if (own == null) return true;
    Element root = manifest(Path.of(own));
    NodeList perms = root.getElementsByTagName("uses-permission");
    for (int i = 0; i < perms.getLength(); i++) {
      if ("android.permission.QUERY_ALL_PACKAGES".equals(((Element) perms.item(i)).getAttribute("android:name"))) return true;
    }
    NodeList queries = root.getElementsByTagName("queries");
    for (int q = 0; q < queries.getLength(); q++) {
      for (Element e : children((Element) queries.item(q))) {
        if (e.getTagName().equals("package") && p.pkg().equals(e.getAttribute("android:name"))) return true;
        if (!e.getTagName().equals("intent")) continue;
        IntentFilter asked = filter(e);
        Intent probe = new Intent(asked.countActions() > 0 ? asked.getAction(0) : null);
        android.net.Uri data = asked.countDataSchemes() > 0 ? android.net.Uri.parse(asked.getDataScheme(0) + "://x") : null;
        String type = asked.countDataTypes() > 0 ? asked.getDataType(0) : null;
        probe.setDataAndType(data, type);  // (setType alone would clear the data)
        List<PeerActivity> components = new ArrayList<>(p.activities());
        components.addAll(p.services());
        for (PeerActivity a : components) {
          for (IntentFilter f : a.filters()) if (f.match(null, probe, false, "apksim") >= 0) return true;
        }
      }
    }
    return false;
  }

  private static Peer parse(Path apk) throws Exception {
    Element root = manifest(apk);
    String pkg = root.getAttribute("package");
    int target = 0;
    NodeList sdk = root.getElementsByTagName("uses-sdk");
    if (sdk.getLength() > 0) target = intOr(((Element) sdk.item(0)).getAttribute("android:targetSdkVersion"), 0);
    String label = pkg;
    List<PeerActivity> activities = new ArrayList<>(), services = new ArrayList<>();
    List<String> privateServices = new ArrayList<>();
    List<PeerProvider> providers = new ArrayList<>();
    List<String> permissions = new ArrayList<>();
    NodeList perms = root.getElementsByTagName("uses-permission");
    for (int i = 0; i < perms.getLength(); i++) permissions.add(((Element) perms.item(i)).getAttribute("android:name"));
    NodeList apps = root.getElementsByTagName("application");
    if (apps.getLength() > 0) {
      Element application = (Element) apps.item(0);
      String l = application.getAttribute("android:label");
      if (!l.isEmpty() && !l.startsWith("@")) label = l;
      for (Element e : children(application)) {
        if (e.getTagName().equals("provider")) {
          if ("false".equals(e.getAttribute("android:enabled"))) continue;
          // Exported as declared; undeclared, exported below target 17 (Android 4.2 made false the default).
          String exported = e.getAttribute("android:exported");
          String any = e.getAttribute("android:permission");
          String read = e.getAttribute("android:readPermission"), write = e.getAttribute("android:writePermission");
          List<String> authorities = new ArrayList<>();
          for (String a : e.getAttribute("android:authorities").split(";")) if (!a.isBlank()) authorities.add(a.trim());
          providers.add(new PeerProvider(qualify(pkg, e.getAttribute("android:name")), authorities,
              exported.isEmpty() ? target < 17 : exported.equals("true"), "true".equals(e.getAttribute("android:grantUriPermissions")),
              read.isEmpty() ? (any.isEmpty() ? null : any) : read, write.isEmpty() ? (any.isEmpty() ? null : any) : write));
          continue;
        }
        boolean alias = e.getTagName().equals("activity-alias");
        boolean service = e.getTagName().equals("service");
        if (!e.getTagName().equals("activity") && !alias && !service) continue;
        if ("false".equals(e.getAttribute("android:enabled"))) continue;
        List<IntentFilter> filters = new ArrayList<>();
        for (Element f : children(e)) if (f.getTagName().equals("intent-filter")) filters.add(filter(f));
        // Exported: as declared; undeclared, an activity with a filter is exported (apps targeting 31 or later must
        // declare it, so this is the older rule).
        String exported = e.getAttribute("android:exported");
        boolean isExported = exported.isEmpty() ? !filters.isEmpty() && target < 31 : exported.equals("true");
        String name = qualify(pkg, e.getAttribute(alias ? "android:targetActivity" : "android:name"));
        if (!isExported) {
          if (service) privateServices.add(name);
          continue;
        }
        (service ? services : activities).add(new PeerActivity(new ComponentName(pkg, name), filters));
      }
    }
    return new Peer(pkg, apk.toString(), label, activities, services, privateServices, providers, permissions);
  }

  private static IntentFilter filter(Element f) {
    IntentFilter filter = new IntentFilter();
    for (Element e : children(f)) {
      switch (e.getTagName()) {
        case "action" -> filter.addAction(e.getAttribute("android:name"));
        case "category" -> filter.addCategory(e.getAttribute("android:name"));
        case "data" -> {
          String scheme = e.getAttribute("android:scheme");
          String host = e.getAttribute("android:host");
          String port = e.getAttribute("android:port");
          String mime = e.getAttribute("android:mimeType");
          if (!scheme.isEmpty()) filter.addDataScheme(scheme);
          if (!host.isEmpty()) filter.addDataAuthority(host, port.isEmpty() ? null : port);
          if (!e.getAttribute("android:path").isEmpty()) filter.addDataPath(e.getAttribute("android:path"), PatternMatcher.PATTERN_LITERAL);
          if (!e.getAttribute("android:pathPrefix").isEmpty()) filter.addDataPath(e.getAttribute("android:pathPrefix"), PatternMatcher.PATTERN_PREFIX);
          if (!e.getAttribute("android:pathPattern").isEmpty()) filter.addDataPath(e.getAttribute("android:pathPattern"), PatternMatcher.PATTERN_SIMPLE_GLOB);
          if (!mime.isEmpty()) {
            try {
              filter.addDataType(mime);
            } catch (IntentFilter.MalformedMimeTypeException ex) {
              // A type the framework refuses would never match on a device either.
            }
          }
        }
        default -> {}
      }
    }
    return filter;
  }

  private static List<Element> children(Element e) {
    List<Element> out = new ArrayList<>();
    for (Node n = e.getFirstChild(); n != null; n = n.getNextSibling()) if (n instanceof Element c) out.add(c);
    return out;
  }

  private static String qualify(String pkg, String name) {
    if (name.startsWith(".")) return pkg + name;
    return name.contains(".") ? name : pkg + "." + name;
  }

  private static int intOr(String s, int or) {
    try {
      return Integer.parseInt(s.trim());
    } catch (NumberFormatException e) {
      return or;
    }
  }

  private static Element manifest(Path apk) throws Exception {
    String xml;
    try (ZipFile zip = new ZipFile(apk.toFile())) {
      var entry = zip.getEntry("AndroidManifest.xml");
      if (entry == null) throw new IOException("no AndroidManifest.xml in " + apk);
      try (InputStream in = zip.getInputStream(entry)) {
        xml = Axml.decode(in.readAllBytes());
      }
    }
    return DocumentBuilderFactory.newInstance().newDocumentBuilder()
        .parse(new ByteArrayInputStream(xml.getBytes(StandardCharsets.UTF_8))).getDocumentElement();
  }
}
