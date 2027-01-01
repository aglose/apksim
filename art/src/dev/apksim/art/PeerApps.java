package dev.apksim.art;

import dev.apksim.ArtManifest;
import dev.apksim.ArtManifest.Info;
import dev.apksim.ArtManifest.Kind;
import dev.apksim.art.Vm.Obj;
import java.io.IOException;
import java.nio.file.Path;
import java.util.Base64;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;

/**
 * The ART end of the os broker. Only manifests are installed here. Never take a path from
 * a control command, load another APK's code or use a guest's request code as a system token.
 */
final class PeerApps {
  private record Peer(Path apk, ArtManifest manifest) {}
  private record Request(Screen caller, int code) {}
  private final Map<String, Peer> installed = new LinkedHashMap<>();
  private final Map<Integer, Request> waiting = new LinkedHashMap<>();
  private final Vm vm;
  private int next;

  PeerApps(Vm vm, List<Path> paths) throws IOException {
    this.vm = vm;
    for (Path path : paths) {
      ArtManifest manifest = Apk.manifest(new ApkIndex(path));
      String pkg = manifest.packageName();
      if (manifest.appInfo() == null) throw new IllegalArgumentException("missing application in peer APK");
      if (pkg.equals(vm.framework.manifest.packageName()) || installed.putIfAbsent(pkg, new Peer(path, manifest)) != null)
        throw new IllegalArgumentException("ART peers need distinct package names: " + pkg);
    }
  }

  // Starting an activity is not subject to package visibility. Asking PackageManager about it is.
  private Peer visible(Object pkg) {
    Peer peer = installed.get(pkg);
    return peer == null || !vm.framework.manifest.queriesPackage((String) pkg) ? null : peer;
  }

  /** The certificates of an app that this one sees, or null. */
  List<byte[]> signers(Object pkg) {
    Peer peer = visible(pkg);
    return peer == null ? null : Signing.PEERS.of(peer.apk).signers();
  }

  Obj describe(String pkg, boolean application, int flags) {
    Peer peer = visible(pkg);
    if (peer == null) return null;
    ArtManifest m = peer.manifest;
    Obj app = Beans.make(vm, "Landroid/content/pm/ApplicationInfo;", "packageName", pkg,
        "enabled", m.appInfo().enabled() ? 1 : 0, "flags", m.appFlags() & ~Packages.PERSISTENT, "targetSdkVersion", m.targetSdk(), "minSdkVersion", m.minSdk());
    if (application) return app;
    Obj out = Beans.make(vm, "Landroid/content/pm/PackageInfo;", "packageName", pkg,
        "applicationInfo", app, "versionName", m.versionName(), "versionCode", m.versionCode(), "longVersionCode", m.longVersionCode());
    Packages.sign(vm, out, flags, () -> Signing.PEERS.of(peer.apk));
    return out;
  }

  void installed(List<Object> out, boolean application, int flags) {
    for (String pkg : installed.keySet()) {
      Obj info = describe(pkg, application, flags);
      if (info != null) out.add(info);
    }
  }

  // Check this on both sides: the broker routes opaque bytes, and a process can print its own lines.
  private static boolean exported(ArtManifest manifest, Info info) {
    Info app = manifest.appInfo();
    if (app == null || !app.enabled() || app.attribute("permission") != null
        || !info.enabled() || !info.exported() || info.attribute("permission") != null) return false;
    if (info.target() == null) return true;
    Info target = manifest.component(Kind.ACTIVITY, info.target());
    return target != null && target.enabled() && target.attribute("permission") == null;
  }

  private static void tell(String message) {
    System.err.println("[apksim] system: " + message);
  }

  // A line carries a self-contained Parcel. No live handles, file descriptors or process-local objects.
  private String encode(Obj intent) {
    try (Parcels p = new Parcels()) {
      Parcels.write(vm, Intents.TYPE, intent, p, 0);
      if (!p.sideObjects().isEmpty() || p.rawSize() > 1 << 20)
        throw new Vm.Thrown(new IllegalArgumentException("cannot send this Intent across apps"));
      return Base64.getEncoder().encodeToString(p.rawBytes());
    }
  }

  private Obj decode(String data) {
    if (data.length() > 1400000) throw new IllegalArgumentException();
    try (Parcels p = new Parcels()) {
      p.restoreRaw(Base64.getDecoder().decode(data), Map.of());
      Obj intent = (Obj) p.readPlatform(vm, Intents.TYPE);
      if (p.position() != p.rawSize()) throw new IllegalArgumentException();
      return intent;
    }
  }

  synchronized boolean start(Obj intent, Screen from, int request, boolean context) {
    Intents i = Intents.of(intent);
    for (Peer peer : installed.values()) {
      for (var found : Packages.resolve(vm, peer.manifest, i, Kind.ACTIVITY, 0x10000, null)) {
        if (!exported(peer.manifest, found.info())) continue;
        boolean newTask = (i.flags & 0x10000000) != 0;
        if (context && from == null && !newTask && vm.framework.targetSdk() >= 28)
          throw Platform.error(vm, "Landroid/util/AndroidRuntimeException;", "Starting an activity from outside an Activity requires FLAG_ACTIVITY_NEW_TASK");
        i.component = new Component(peer.manifest.packageName(), found.info().name());
        String data = encode(intent);
        int id = 0;
        if (from != null && request >= 0) {
          if (newTask) vm.framework.loopers.postMain(() -> vm.framework.answer(from, new Framework.Result(request, 0, null)));
          else waiting.put(id = ++next, new Request(from, request));
        }
        tell("start " + id + " " + data + " " + peer.apk);
        return true;
      }
    }
    return false;
  }

  void broadcast(Obj intent) {
    Intents i = Intents.of(intent);
    Peer peer = installed.get(i.component != null ? i.component.pkg() : i.packageName);
    if (peer == null) return;
    for (var found : Packages.resolve(vm, peer.manifest, i, Kind.RECEIVER, 0, null)) {
      if (!exported(peer.manifest, found.info())) continue;
      i.component = new Component(peer.manifest.packageName(), found.info().name());
      tell("broadcast " + encode(intent) + " " + peer.apk);
    }
  }

  synchronized void replace(Screen old, Screen replacement) {
    waiting.replaceAll((id, r) -> r.caller == old ? new Request(replacement, r.code) : r);
  }

  synchronized void finished(Screen screen) {
    waiting.values().removeIf(r -> r.caller == screen);
    if (screen.peerToken != 0) {
      String result;
      try { result = screen.result + " " + (screen.resultData == null ? "-" : encode(screen.resultData)); }
      catch (RuntimeException bad) { result = "0 -"; }
      tell("result " + screen.peerToken + " " + result);
    }
    if (vm.framework.noActivity && vm.framework.stack.isEmpty()) tell("empty");
  }

  String command(String arg) {
    Framework fw = vm.framework;
    if (arg.equals("activate")) {
      fw.behind.back();
      if (fw.stack.isEmpty()) {
        String name = fw.manifest.launcherName();
        if (name == null) return "error: no launcher";
        fw.launch("L" + name.replace('.', '/') + ";");
      }
      return "ok";
    }
    String[] fields = arg.split(" ", 4);
    if (fields.length == 4 && fields[0].equals("result")) {
      Request r;
      int code;
      try {
        code = Integer.parseInt(fields[2]);
        synchronized (this) { r = waiting.remove(Integer.parseInt(fields[1])); }
      } catch (NumberFormatException bad) { return "error: invalid result"; }
      if (r == null) return "error: unknown request";
      Obj data = null;
      try { if (!fields[3].equals("-")) data = decode(fields[3]); }
      catch (RuntimeException bad) { code = 0; }
      fw.answer(r.caller, new Framework.Result(r.code, code, data));
      return "ok";
    }
    boolean activity = fields.length == 3 && fields[0].equals("deliver");
    if (!activity && !(fields.length == 2 && fields[0].equals("broadcast"))) return "error: unsupported system command";
    int token = 0;
    try {
      if (activity) token = Integer.parseInt(fields[1]);
      Obj intent = decode(fields[fields.length - 1]);
      if (Intents.of(intent).component == null) throw new IllegalArgumentException();
      for (var found : Packages.resolve(vm, intent, activity ? Kind.ACTIVITY : Kind.RECEIVER, 0)) {
        if (!exported(fw.manifest, found.info())) continue;
        if (activity) fw.pending.add(new Framework.Start(intent, found.info(), -1, null, token));
        else Broadcasts.of(vm).receivePeer(intent, found.info());
        return "ok";
      }
    } catch (RuntimeException bad) {
      // Malformed or refused. The Mac shell reads system lines, not control replies.
    }
    if (token > 0) tell("result " + token + " 0 -");
    return "error: undeliverable intent";
  }
}
