package dev.apksim.art;

import dev.apksim.ArtManifest;
import java.io.*;
import java.nio.file.*;
import java.util.*;
import java.util.zip.*;

public final class ResourcesTest {
  public static void main(String[] args) throws IOException {
    launchSelection();
    frameworkActivity();
    Path apk = Files.createTempFile("art-assets-", ".apk");
    try {
      try (var z = new ZipOutputStream(Files.newOutputStream(apk))) {
        for (String name : List.of("assets/sample/file", "assets/sample/sub/file", "elsewhere")) {
          z.putNextEntry(new ZipEntry(name));
          z.write(65);
          z.closeEntry();
        }
      }
      Vm vm = new Vm(List.of(), "test");
      vm.resources.configure(apk, "en-US");
      Object zip = vm.allocate("Ljava/util/zip/ZipFile;");
      String ctor = "(Ljava/lang/String;)V";
      try {
        vm.call(zip, "<init>", ctor, apk.toString());
        throw new AssertionError("accepted host path");
      } catch (Vm.Thrown e) {
        if (!(e.value instanceof FileNotFoundException)) throw e;
      }
      vm.call(zip, "<init>", ctor, "/data/app/test/base.apk");
      Object entries = vm.call(zip, "entries", "()Ljava/util/Enumeration;");
      Object first = vm.call(entries, "nextElement", "()Ljava/lang/Object;");
      if (!"assets/sample/file".equals(vm.call(first, "getName", "()Ljava/lang/String;")))
        throw new AssertionError("APK archive metadata");
      vm.call(zip, "close", "()V");
      try {
        vm.call(zip, "size", "()I");
        throw new AssertionError("read closed archive");
      } catch (Vm.Thrown e) {
        if (!(e.value instanceof IllegalStateException)) throw e;
      }
      Object activity = vm.allocate("Landroid/app/Activity;");
      Object assets = vm.call(activity, "getAssets", "()Landroid/content/res/AssetManager;");
      String[] list = (String[]) vm.call(assets, "list", "(Ljava/lang/String;)[Ljava/lang/String;", "sample");
      if (!Arrays.equals(list, new String[]{"file", "sub"})) throw new AssertionError(Arrays.toString(list));
      String open = "(Ljava/lang/String;)Ljava/io/InputStream;";
      Object stream = vm.call(assets, "open", open, "sample/file");
      if (!vm.call(stream, "read", "()I").equals(65) || !vm.call(stream, "read", "()I").equals(-1))
        throw new AssertionError("asset bytes");
      try {
        vm.call(assets, "open", open, "../elsewhere");
        throw new AssertionError("opened an entry outside assets");
      } catch (Vm.Thrown e) {
        if (!(e.value instanceof FileNotFoundException)) throw e;
      }
      configuredAssets(vm);
      kept(vm, apk);
    } finally {
      Files.deleteIfExists(apk);
    }
    index();
    variants();
    System.out.println("Asset checks passed");
  }

  private static void configuredAssets(Vm vm) {
    String res = "Landroid/content/res/Resources;", get = "()" + Resources.ASSETS;
    Vm.Obj base = vm.allocate(Contexts.TYPE), delta = vm.construct(Configs.CONFIG);
    vm.call(delta, "setGrammaticalGender", "(I)V", 2);
    vm.call(delta, "setLocale", "(Ljava/util/Locale;)V", Locale.FRANCE);
    vm.call(delta, "setLayoutDirection", "(Ljava/util/Locale;)V", Locale.forLanguageTag("ar-EG"));
    Object derived = vm.call(base, "createConfigurationContext", "(" + Configs.CONFIG + ")" + Contexts.TYPE, delta);
    Object resources = vm.call(derived, "getResources", "()" + res);
    Vm.Obj manager = (Vm.Obj) vm.call(derived, "getAssets", get);
    if (manager == vm.call(base, "getAssets", get) || manager != vm.call(resources, "getAssets", get))
      throw new AssertionError("asset manager identity");
    Vm.Obj own = vm.resources.assetConfiguration(manager);
    if (!vm.call(own, "getGrammaticalGender", "()I").equals(2) || !vm.call(own, "getLayoutDirection", "()I").equals(1))
      throw new AssertionError("configuration lost an explicit override");
    Vm.Obj clear = vm.construct(Configs.CONFIG);
    vm.call(clear, "setGrammaticalGender", "(I)V", 0);
    vm.call(resources, "updateConfiguration", "(" + Configs.CONFIG + Configs.METRICS + ")V", clear, null);
    if (Configs.grammaticalGender(vm.resources.assetConfiguration(manager)) != 0)
      throw new AssertionError("manager did not follow configuration change");
    Vm.Obj custom = vm.construct(Resources.ASSETS);
    Object made = vm.construct(res, "(" + Resources.ASSETS + Configs.METRICS + Configs.CONFIG + ")V",
        custom, vm.construct(Configs.METRICS), delta);
    if (custom != vm.call(made, "getAssets", get) || Configs.grammaticalGender(vm.resources.assetConfiguration(custom)) != 2)
      throw new AssertionError("app-created manager configuration");
  }

  private static void dimensions(Vm vm) {
    String value = "Landroid/util/TypedValue;", convert = "(IF" + Configs.METRICS + ")F";
    for (float scale : new float[] {0.85f, 1, 1.25f, 1.5f, 1.8f, 2}) {
      Resources.Units units = Resources.Units.of(240, scale);
      var metrics = Configs.of(vm).metrics(units);
      for (float sp : new float[] {-16, 0, 10, 14, 19, 24, 45, 101}) {
        int px = (int) vm.callStatic(value, "applyDimension", convert, 2, Float.floatToIntBits(sp), metrics);
        if (Float.intBitsToFloat(px) != units.pixels(2, sp)) throw new AssertionError("resource and TypedValue disagree");
        int back = (int) vm.callStatic(value, "deriveDimension", convert, 2, px, metrics);
        if (Math.abs(Float.intBitsToFloat(back) - sp) > .001f) throw new AssertionError("round trip " + scale + " " + sp);
      }
    }
    var large = Resources.Units.of(240, 1.5f);
    if (large.pixels(2, 24) != 42 || large.pixels(1, 24) != 36 || large.pixels(2, 10) != 22.5f)
      throw new AssertionError("nonlinear text size at density 1.5");
  }

  private static void frameworkActivity() throws IOException {
    Path path = Path.of("testapks/framework-activity/framework-activity.apk");
    Apk apk = Apk.read(path);
    if (!apk.files().isEmpty()) throw new AssertionError("framework fixture must have no DEX");
    if (!apk.launchTarget("android.app.Activity").equals(Framework.ACTIVITY)) throw new AssertionError("direct launch");
    try {
      apk.launchTarget(".Missing");
      throw new AssertionError("substituted a framework activity for a missing class");
    } catch (IllegalArgumentException expected) {
      if (!expected.getMessage().contains("dev.apksim.frameworkactivity.Missing")) throw expected;
    }
    Vm vm = new Vm(apk.files(), apk.manifest().packageName());
    vm.network = false;
    try (var database = vm.framework.database; var threads = vm.threads) {
      vm.resources.configure(path, "en-US");
      Framework app = vm.framework;
      app.manifest = apk.manifest();
      app.device("phone");
      dimensions(vm);
      app.application(app.manifest.application());
      app.launch(apk.launchTarget(null));
      Screen screen = app.stack.peek();
      if (!screen.activity.type.equals(Framework.ACTIVITY) || !screen.info.name().endsWith(".Home"))
        throw new AssertionError("lost framework activity or launcher alias");
      var image = app.render();
      try {
        int pixel = image.getRGB(image.getWidth() / 2, image.getHeight() / 2);
        if (pixel != 0xff156783) throw new AssertionError("window background " + Integer.toHexString(pixel));
      } finally { Scratch.done(image); }
    }
  }

  private static void launchSelection() throws IOException {
    ArtManifest manifest;
    try (var zip = new ZipFile("testapks/launch-priority/launch-priority.apk")) {
      manifest = Apk.manifest(zip);
    }
    // Main selects a component after closing the APK and before installing the device's resource resolver.
    String pkg = "dev.apksim.launchpriority";
    String launcher = manifest.activityName(null);
    try {
      Apk.read(Path.of("testapks/launch-priority/launch-priority.apk"));
      throw new AssertionError("accepted an APK missing its declared code");
    } catch (IOException expected) {
      if (!expected.getMessage().contains("no classes.dex") || !expected.getMessage().contains(pkg + ".High")) throw expected;
    }
    if (!(pkg + ".High").equals(launcher)) throw new AssertionError("launcher " + launcher);
    for (String name : List.of(".Explicit", ".Alias")) {
      if (!(pkg + name).equals(manifest.activityName(name))) throw new AssertionError("enabled " + name);
    }
    for (String name : List.of(".Off", ".OffAlias")) {
      try {
        manifest.activityName(name);
        throw new AssertionError("accepted disabled " + name);
      } catch (IllegalArgumentException expected) {
        if (!expected.getMessage().equals("no enabled activity " + name)) throw expected;
      }
    }
    manifest.resources = id -> 1;
    if (!manifest.activities().containsAll(List.of(pkg + ".Off", pkg + ".OffAlias")))
      throw new AssertionError("missing resource-disabled components");
    manifest.resources = id -> 0;
    if (manifest.activities().contains(pkg + ".Explicit") || manifest.activities().contains(pkg + ".Alias"))
      throw new AssertionError("device configuration did not replace launch defaults");
  }

  /** The APK stays open, for any thread, without keeping a build from replacing or deleting it. */
  private static void kept(Vm vm, Path apk) throws IOException {
    Thread.currentThread().interrupt();
    if (!"A".equals(text(vm, "elsewhere"))) throw new AssertionError("read on an interrupted thread");
    if (!Thread.interrupted()) throw new AssertionError("lost an interrupt");
    if (!"A".equals(text(vm, "elsewhere"))) throw new AssertionError("read after an interrupt");
    try (var z = new ZipOutputStream(Files.newOutputStream(apk))) {
      z.putNextEntry(new ZipEntry("before"));
      z.closeEntry();
      z.putNextEntry(new ZipEntry("elsewhere"));
      z.write("another".getBytes());
    }
    if (!"another".equals(text(vm, "elsewhere"))) throw new AssertionError("read of a rebuilt APK");
    Files.delete(apk);
    if (!"another".equals(text(vm, "elsewhere"))) throw new AssertionError("the APK was opened again");
  }

  private static String text(Vm vm, String name) throws IOException {
    try (var in = vm.resources.classResource(name)) { return in == null ? null : new String(in.readAllBytes()); }
  }

  /** Which variant a device gets, as AOSP's ResTable_config of Android 17 answers. The app's own are in ResourcesUpgradeTest. */
  private static void variants() {
    ResConfig plain = variant("", 0, 0, 0), land = variant("", 2, 0, 0);
    picks(plain, "ja-JP", 320, plain, land);
    picks(variant("en-001", 0, 0, 0), "en-ZA", 320, plain, variant("en", 0, 0, 0), variant("en-001", 0, 0, 0));
    picks(plain, "en-US", 320, plain, variant("en-GB", 0, 0, 0));
    picks(variant("pt-PT", 0, 0, 0), "pt-AO", 320, plain, variant("pt", 0, 0, 0), variant("pt-PT", 0, 0, 0));
    picks(variant("ar-015", 0, 0, 0), "ar-MA", 320, variant("ar", 0, 0, 0), variant("ar-015", 0, 0, 0), variant("ar-EG", 0, 0, 0));
    picks(plain, "kk-CN", 320, plain, variant("kk", 0, 0, 0)); // Arabic letters, not Cyrillic
    picks(plain, "en-GB", 320, plain, variant("en-XA", 0, 0, 0)); // the pseudolocales are for who asks for them
    picks(plain, "ar-EG", 320, plain, variant("ar-XB", 0, 0, 0));
    picks(variant("ar-XB", 0, 0, 0), "ar-XB", 320, plain, variant("ar", 0, 0, 0), variant("ar-XB", 0, 0, 0));
    picks(variant("", 0, 160, 0), "en-US", 320, plain, variant("", 0, 120, 0), variant("", 0, 160, 0));
    picks(plain, "en-US", 120, plain, variant("", 0, 160, 0), variant("", 0, 240, 0));
    picks(variant("", 0, 0xfffe, 0), "en-US", 320, plain, variant("", 0, 320, 0), variant("", 0, 0xfffe, 0), variant("", 0, 0xffff, 0));
    picks(variant("", 0, 120, 31), "en-US", 120, plain, variant("", 0, 120, 0), variant("", 0, 120, 31), variant("", 0, 160, 37));
  }

  private static ResConfig variant(String tag, int orientation, int density, int sdk) {
    Locale l = Locale.forLanguageTag(tag);
    return new ResConfig(0, 0, l.getLanguage(), l.getCountry(), "", orientation, 0, density, 0, 0, 0, 0, 0, 0, sdk, 0, 0, 0, 0, 0, 0, 0);
  }

  private static void picks(ResConfig wanted, String locale, int density, ResConfig... all) {
    ResConfig device = ResConfig.of(Locale.forLanguageTag(locale), 1, 3, density, 1, 1, 1, 1080, 2400, 0x52, 0x11, 411, 411, 891, 5, 0, 0), best = null;
    for (ResConfig c : all) if (c.matches(device) && (best == null || c.better(best, device))) best = c;
    if (!wanted.equals(best)) throw new AssertionError(locale + " at " + density + ": " + best);
  }

  /** The same content, places and folders as the JDK reads, from several threads that are interrupted meanwhile. */
  private static void index() throws IOException {
    Path apk = Files.createTempFile("art-index-", ".apk");
    try {
      var random = new Random(1);
      try (var out = Files.newOutputStream(apk)) {
        out.write(new byte[100]); // as in a self-extracting archive, places count from behind this
        var z = new ZipOutputStream(out);
        z.setComment("a comment with PK\5\6 in it, which is not the end of the directory");
        for (int i = 0; i < 700; i++) {
          byte[] data = new byte[i % 9 == 0 ? 0 : random.nextInt(9000)];
          if (i % 2 == 0) random.nextBytes(data);
          var e = new ZipEntry((i % 3 == 0 ? "res/" : "assets/d" + i % 5 + "/") + "\u00e9" + i);
          if (i % 4 == 0) {
            var crc = new CRC32();
            crc.update(data);
            e.setMethod(ZipEntry.STORED);
            e.setSize(data.length);
            e.setCrc(crc.getValue());
            e.setExtra(new byte[]{(byte) 0xfe, (byte) 0xca, 2, 0, 0, 0});
          }
          z.putNextEntry(e);
          z.write(data);
          z.closeEntry();
        }
        z.putNextEntry(new ZipEntry("folder/"));
        z.finish();
      }
      var files = new ApkIndex(apk);
      if (files.read("folder/") != null || files.read("folder") != null || files.read("none") != null) throw new AssertionError("not a file");
      if (!Arrays.equals(files.list("assets/"), new String[]{"d0", "d1", "d2", "d3", "d4"})) throw new AssertionError("folders");
      if (files.list("folder/").length != 0) throw new AssertionError("empty folder");
      byte[] all = Files.readAllBytes(apk);
      try (var zip = new ZipFile(apk.toFile())) {
        var failures = Collections.synchronizedList(new ArrayList<Throwable>());
        var threads = new ArrayList<Thread>();
        for (int t = 0; t < 4; t++) threads.add(new Thread(() -> {
          try {
            for (var e : Collections.list(zip.entries())) {
              if (e.isDirectory()) continue;
              if (e.getSize() % 3 == 0) Thread.currentThread().interrupt();
              byte[] read = files.read(e.getName());
              long[] place = files.place(e.getName());
              Thread.interrupted();
              byte[] wanted;
              try (var in = zip.getInputStream(e)) { wanted = in.readAllBytes(); }
              if (!Arrays.equals(read, wanted)) throw new AssertionError(e.getName());
              if ((place == null) != (e.getMethod() == ZipEntry.DEFLATED)) throw new AssertionError("place of " + e.getName());
              if (place != null && !Arrays.equals(Arrays.copyOfRange(all, (int) place[0], (int) (place[0] + place[1])), wanted))
                throw new AssertionError("place of " + e.getName());
            }
          } catch (Throwable e) { failures.add(e); }
        }));
        threads.forEach(Thread::start);
        for (Thread t : threads) t.join();
        if (!failures.isEmpty()) throw new AssertionError(failures.get(0));
      } catch (InterruptedException e) { throw new AssertionError(e); }
      Files.write(apk, Arrays.copyOf(all, all.length / 2));
      try {
        files.read("folder/x");
        throw new AssertionError("read half an archive");
      } catch (ZipException expected) {}
    } finally {
      Files.deleteIfExists(apk);
    }
  }
}
