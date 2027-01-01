package dev.apksim.art;

import dev.apksim.ArtManifest;
import dev.apksim.art.Vm.Obj;
import java.io.Closeable;
import java.io.IOException;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.ArrayList;
import java.util.Comparator;
import java.util.List;
import java.util.Objects;

/**
 * An APK that the app names by its path or has open. PackageManager reads one that is not installed: getPackageArchiveInfo and
 * parseAndroidManifest, as android-17.0.0_r1 does. {@code apk} is the host's file: a copy, which nothing changes meanwhile,
 * except for an installed one.
 */
record ApkFile(Path apk, boolean copy) implements Closeable {
  private static final String P = "Landroid/content/pm/", PARSER = "Landroid/content/res/XmlResourceParser;";
  private static final int SIGNATURES = 0x40, SIGNING_CERTIFICATES = 0x08000000;

  static ApkFile open(Vm vm, String path) throws IOException {
    Path installed = vm.resources.archive(path);
    if (installed == null && vm.instrumentation != null) installed = vm.instrumentation.test.archive(path);
    if (installed != null) return new ApkFile(installed, false);
    Path copy = vm.storage.archive(path);
    if (copy == null) {
      vm.storage.contents(path).close(); // says why there is none
      throw new java.io.FileNotFoundException(path);
    }
    return new ApkFile(copy, true);
  }

  private static ApkFile open(Vm vm, Obj descriptor) throws IOException {
    ApkFile file = new ApkFile(Files.createTempFile("apksim-art-", ".apk"), true);
    try {
      Descriptors.copy(vm, descriptor, file.apk);
      return file;
    } catch (IOException | RuntimeException e) {
      file.close();
      throw e;
    }
  }

  @Override public void close() throws IOException { if (copy) Files.deleteIfExists(apk); }

  /** PackageInfo, or null for what is no APK that could be installed here. */
  static Object info(Vm vm, String path, int flags) {
    Objects.requireNonNull(path);
    boolean signed = (flags & (SIGNATURES | SIGNING_CERTIFICATES)) != 0;
    if (signed && !VerifiedApk.available()) return Platform.MISSING;
    List<Part> parts = new ArrayList<>();
    try {
      read(vm, path, parts);
      Part base = parts.get(0);
      List<Part> splits = parts.subList(1, parts.size());
      for (Part split : splits) base.add(split);
      Obj info = Packages.describe(new Packages.Origin(vm, base.manifest, base.resources, base.path, false), flags);
      if (!splits.isEmpty()) {
        String[] names = splits.stream().map(each -> each.manifest.split()).toArray(String[]::new), paths = splits.stream().map(Part::path).toArray(String[]::new);
        Beans.set(info, "splitNames", names);
        Beans.set(info, "splitRevisionCodes", splits.stream().mapToInt(each -> each.manifest.revisionCode()).toArray());
        Obj app = (Obj) Beans.value(info, "applicationInfo", P);
        Object[] values = {"splitNames", names.clone(), "splitSourceDirs", paths, "splitPublicSourceDirs", paths.clone()};
        for (int i = 0; i < values.length; i += 2) Beans.set(app, (String) values[i], values[i + 1]);
      }
      if (!signed) return info;
      // The base's alone: ParsingPackageUtils.parseBaseApk looks at it before the package has its splits.
      Signing.Details signers = VerifiedApk.verify(base.file.apk, base.path, base.manifest.targetSdk() >= 30 ? 2 : 1, ArtManifest.DEVICE_SDK);
      if ((flags & SIGNATURES) != 0) Beans.set(info, "signatures", Packages.signatures(vm, signers.past() == null ? signers.signers() : signers.past().subList(0, 1)));
      if ((flags & SIGNING_CERTIFICATES) != 0) {
        Obj signing = vm.allocate(P + "SigningInfo;");
        signing.data = signers;
        Beans.set(info, "signingInfo", signing);
      }
      return info;
    } catch (IOException | RuntimeException | VerifiedApk.Refused e) {
      return null; // the system writes why to the log
    } finally {
      for (Part each : parts) each.close();
    }
  }

  /** One APK of a package, with what is read of it. */
  private record Part(ApkFile file, String path, ArtManifest manifest, Resources resources) {
    static Part of(Vm vm, String path) throws IOException {
      ApkFile file = open(vm, path);
      try {
        ApkIndex index = new ApkIndex(file.apk);
        ArtManifest manifest = Apk.anyManifest(index);
        if (manifest.minSdk() > ArtManifest.DEVICE_SDK) throw new IllegalArgumentException(path + " is for a later version");
        Resources resources = new Resources(vm);
        resources.configure(file.apk, index, vm.resources.locale().toLanguageTag());
        manifest.resources = id -> {
          var value = resources.resolve(id, 0);
          return value == null ? 0 : value.data();
        };
        return new Part(file, path, manifest, resources);
      } catch (IOException | RuntimeException e) {
        file.close();
        throw e;
      }
    }

    /** Each has its own resources here, so what a split names in its own is read now. */
    void add(Part split) {
      for (ArtManifest.Kind kind : ArtManifest.Kind.values()) for (ArtManifest.Info info : split.manifest.components(kind))
        info.metadata().replaceAll((name, raw) -> raw instanceof ArtManifest.Reference r && split.resources.resolve(r.id(), 0) != null
            ? Packages.value(split.resources, raw) : raw);
      manifest.add(split.manifest);
      var before = manifest.resources;
      manifest.resources = id -> (resources.resolve(id, 0) == null && split.resources.resolve(id, 0) != null ? split.manifest.resources : before).applyAsInt(id);
    }

    void close() {
      try { file.close(); } catch (IOException left) { } // a file of the host's temporary folder
    }
  }

  /** The APK, or those of a folder: the base first, then its splits by name. As ApkLiteParseUtils of android-17.0.0_r1. */
  private static void read(Vm vm, String path, List<Part> parts) throws IOException {
    while (path.length() > 1 && path.endsWith("/")) path = path.substring(0, path.length() - 1); // as a File has it
    String[] names = vm.storage.list(path);
    if (names != null && names.length == 1 && vm.storage.list(path + "/" + names[0]) != null) {
      read(vm, path + "/" + names[0], parts);
      return;
    }
    if (names == null) parts.add(Part.of(vm, path));
    else for (String name : names) if (name.endsWith(".apk")) parts.add(Part.of(vm, path + "/" + name));
    parts.sort(Comparator.comparing(each -> each.manifest.split(), Comparator.nullsFirst(Comparator.naturalOrder())));
    for (int i = 0; i < parts.size(); i++) {
      ArtManifest one = parts.get(i).manifest, first = parts.get(0).manifest;
      if (i == 0 ? one.split() != null : one.split() == null || one.split().equals(parts.get(i - 1).manifest.split()))
        throw new IllegalArgumentException("no base APK, or more than one with a name");
      if (!one.packageName().equals(first.packageName()) || one.versionCode() != first.versionCode()) throw new IllegalArgumentException("more than one package");
    }
  }

  /** {@code from} is a guest File, or a ParcelFileDescriptor when {@code open}. */
  static Object parse(Vm vm, Obj from, boolean open, Object function) {
    Objects.requireNonNull(from, open ? "apkFileDescriptor cannot be null" : "apkFile cannot be null");
    Objects.requireNonNull(function, "parserFunction cannot be null");
    String path = (String) vm.call(from, open ? "toString" : "getAbsolutePath", "()Ljava/lang/String;");
    Obj parser;
    byte[] manifest;
    try (ApkFile file = open ? open(vm, from) : open(vm, path)) {
      manifest = new ApkIndex(file.apk).read("AndroidManifest.xml");
    } catch (IOException | IllegalArgumentException e) {
      throw new Vm.Thrown(new IOException("Failed to load asset path " + path + (open ? " from fd " + vm.call(from, "getFd", "()I") : "")));
    }
    if (manifest == null) throw new Vm.Thrown(new java.io.FileNotFoundException("AndroidManifest.xml"));
    try {
      parser = Layouts.Pull.over(vm, Layouts.read(manifest));
    } catch (RuntimeException e) {
      throw new Vm.Thrown(new java.io.FileNotFoundException("Corrupt XML binary file"));
    }
    try {
      return vm.call(function, "apply", "(Ljava/lang/Object;)Ljava/lang/Object;", parser);
    } finally {
      vm.call(parser, "close", "()V");
    }
  }
}
