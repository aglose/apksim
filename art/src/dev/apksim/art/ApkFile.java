package dev.apksim.art;

import dev.apksim.ArtManifest;
import dev.apksim.art.Vm.Obj;
import java.io.Closeable;
import java.io.IOException;
import java.nio.file.Files;
import java.nio.file.Path;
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
    try (ApkFile file = open(vm, path)) {
      ApkIndex index = new ApkIndex(file.apk);
      ArtManifest manifest = Apk.anyManifest(index);
      if (manifest.minSdk() > ArtManifest.DEVICE_SDK) return null;
      Resources resources = new Resources(vm);
      resources.configure(file.apk, index, vm.resources.locale().toLanguageTag());
      Obj info = Packages.describe(new Packages.Origin(vm, manifest, resources, path, false), flags);
      if (!signed) return info;
      Signing.Details signers = VerifiedApk.verify(file.apk, path, manifest.targetSdk() >= 30 ? 2 : 1, ArtManifest.DEVICE_SDK);
      if ((flags & SIGNATURES) != 0) Beans.set(info, "signatures", Packages.signatures(vm, signers.past() == null ? signers.signers() : signers.past().subList(0, 1)));
      if ((flags & SIGNING_CERTIFICATES) != 0) {
        Obj signing = vm.allocate(P + "SigningInfo;");
        signing.data = signers;
        Beans.set(info, "signingInfo", signing);
      }
      return info;
    } catch (IOException | RuntimeException | VerifiedApk.Refused e) {
      return null; // the system writes why to the log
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
