package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import java.nio.file.Files;
import java.nio.file.Path;
import java.security.MessageDigest;
import java.util.*;

/** Package identity from the manifest through the file APIs and native loader. */
public final class SplitPackageTest {
  private static final String S = "Ljava/lang/String;", PM = "Landroid/content/pm/";
  private static void expect(Object expected, Object actual) {
    if (!Objects.deepEquals(expected, actual)) throw new AssertionError("expected " + expected + ", got " + actual);
  }

  public static void main(String[] args) throws Exception {
    Path bundle = Path.of("testapks/split-fixture/split-fixture.apks");
    Apk apk = Apk.read(bundle);
    var set = apk.installed();
    var vm = new Vm(apk.files(), apk.manifest().packageName());
    vm.framework.manifest = apk.manifest();
    vm.resources.install(set, "de-DE");
    NativeWay.enable(vm, set.libraries());
    var main = apk.manifest().component(false, apk.manifest().launcherName());
    Obj activity = Packages.info(vm, main, 0);
    expect(0x407b, (int) Beans.value(activity, "configChanges", "I") & 0x407b);
    String source = vm.framework.context.sourceDir();
    String directory = source.substring(0, source.lastIndexOf('/'));
    Obj info = (Obj) ApkFile.info(vm, directory, 0);
    String[] names = (String[]) Beans.value(info, "splitNames", "[" + S);
    expect(Set.of(vm.resources.splitNames()), Set.of(names));
    Obj app = (Obj) Beans.value(info, "applicationInfo", PM + "ApplicationInfo;");
    expect(source, Beans.value(app, "sourceDir", S));
    String[] paths = (String[]) Beans.value(app, "splitSourceDirs", "[" + S);
    for (int i = 0; i < names.length; i++) expect(directory + "/split_" + names[i] + ".apk", paths[i]);
    for (boolean splits : List.of(false, true)) {
      var checksums = PackageCalls.of(vm).digests(apk.manifest().packageName(), vm.resources.installed(),
          vm.resources.splitNames(), splits, 8);
      expect(splits ? set.parts.size() : 1, checksums.size());
      for (int i = 0; i < checksums.size(); i++) {
        var part = set.parts.get(i);
        var sum = (Obj) checksums.get(i);
        expect(i == 0 ? null : part.name(), Beans.value(sum, "splitName", S));
        expect(MessageDigest.getInstance("SHA-256").digest(Files.readAllBytes(part.path())), Beans.value(sum, "value", "[B"));
      }
    }
    String path = directory + "/split_config.arm64_v8a.apk!/lib/arm64-v8a/libsplitfixture.so";
    expect(path, vm.call(vm.loaders.app(), "findLibrary", "(" + S + ")" + S, "splitfixture"));
    vm.natives.loadApkEntry(path);
    ArmRuntime rt = vm.natives.armRuntime();
    long fn = rt.elf.symbol(rt.elf.load("splitfixture"), "Java_dev_apksim_splitfixture_Main_answer");
    long details = rt.mem.allocate(32);
    expect(1L, rt.function(NativeWay.NATIVE ? rt.elf.symbol(-1, "dladdr") : rt.resolve("dladdr"), fn, details));
    expect(path, rt.mem.string(rt.mem.read(details, 8)));
    expect(true, rt.elf.maps(vm.storage).contains(" " + path + "\n"));
    try (var library = vm.storage.contents(path)) {
      expect(new byte[]{127, 'E', 'L', 'F'}, library.readNBytes(4));
    }
    expect(false, vm.storage.present(path.replace("config.arm64_v8a", "feature")));

    var m = apk.manifest();
    m.startTag("activity", Map.of("android:name", "fixture.Target", "android:configChanges", "128",
        "android:recreateOnConfigChanges", "1"));
    m.endTag("activity");
    m.startTag("activity-alias", Map.of("android:name", "fixture.Alias", "android:targetActivity", "fixture.Target"));
    m.endTag("activity-alias");
    var alias = m.component(false, "fixture.Alias");
    expect(0x40fa, alias.configChanges()); // handles orientation but recreates for MCC
    expect(alias.configChanges(), Beans.value(Packages.info(vm, alias, 0), "configChanges", "I"));
    // aapt2 rejects nested meta-data for groups. Feed the same events directly to the manifest reader.
    m.startTag("permission-group", Map.of("android:name", "fixture.group"));
    m.startTag("meta-data", Map.of("android:name", "sample", "android:value", "group value"));
    m.endTag("meta-data");
    m.endTag("permission-group");
    for (int flags : List.of(128, 0)) {
      Obj group = (Obj) vm.call(vm.allocate(Packages.PM), "getPermissionGroupInfo",
          "(" + S + "I)" + PM + "PermissionGroupInfo;", "fixture.group", flags);
      Obj meta = (Obj) Beans.value(group, "metaData", Extras.BUNDLE);
      expect(flags == 0 ? null : "group value", Extras.values(meta).get("sample"));
    }
    int camera = (int) Beans.value((Obj) vm.call(vm.allocate(Packages.PM), "getPermissionGroupInfo",
        "(" + S + "I)" + PM + "PermissionGroupInfo;", "android.permission-group.CAMERA", 0), "labelRes", "I");
    expect("Kamera", vm.resources.text(camera));
    Path folder = Files.createTempDirectory("split-identity");
    try {
      for (var part : set.parts) Files.copy(part.path(), folder.resolve(part.path().getFileName()));
      String hash = ArtRecorder.sha256Hex(folder), key = TestCoverage.computeKey(folder, bundle, List.of());
      expect(false, hash.equals("0".repeat(64)));
      expect(hash, ArtRecorder.sha256Hex(folder));
      expect(key, TestCoverage.computeKey(folder, bundle, List.of()));
      Files.write(folder.resolve("split_feature.apk"), new byte[]{1}, java.nio.file.StandardOpenOption.APPEND);
      expect(false, hash.equals(ArtRecorder.sha256Hex(folder)));
      expect(false, key.equals(TestCoverage.computeKey(folder, bundle, List.of())));
      expect(HexFormat.of().formatHex(MessageDigest.getInstance("SHA-256").digest(Files.readAllBytes(bundle))), ArtRecorder.sha256Hex(bundle));
    } finally {
      try (var files = Files.list(folder)) { for (Path file : files.toList()) Files.delete(file); }
      Files.delete(folder);
    }
    System.out.println("SplitPackageTest passed");
  }
}
