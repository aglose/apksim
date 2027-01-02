package dev.apksim;

import java.io.IOException;
import java.io.InputStream;
import java.nio.file.Path;
import java.util.Collection;
import java.util.Comparator;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Set;
import java.util.stream.Stream;
import java.util.zip.ZipFile;

/**
 * The shared libraries of a phone with Android 17, for PackageManager's getSharedLibraries, getDeclaredSharedLibraries and
 * getSystemSharedLibraryNames on both engines: the {@code <library>} elements of the system's permission files that the API 37
 * emulator images have in common, AOSP's and Google's (the table is in storage-and-device.md, issue 1782). All are built into the
 * system. A name here says nothing about the classes: an app's own code does not get them (issue 1691).
 */
public final class SystemLibraries {
  /** One library, and the names of the others it needs. */
  public record Library(String name, String path, List<String> needs) {}

  /** What PackageManager.getDeclaredSharedLibraries wants: signature|installer|role, so no app is granted it. */
  public static final String PERMISSION = "android.permission.ACCESS_SHARED_LIBRARIES";

  private static final String TEST_BASE = "android.test.base", TEST_MOCK = "android.test.mock", TEST_RUNNER = "android.test.runner",
      HTTP = "org.apache.http.legacy";

  /** In the order the system answers them: its ArrayMap sorts by the hash of the name. */
  public static final List<Library> ALL = Stream.of(
      system("android.hidl.base-V1.0-java"), system("android.hidl.manager-V1.0-java"),
      system(TEST_BASE), system(TEST_MOCK), system(TEST_RUNNER, TEST_BASE, TEST_MOCK),
      system("com.android.future.usb.accessory"), system("com.android.location.provider"), system("com.android.media.remotedisplay"),
      system("com.android.mediadrm.signer"), system("com.android.nfc_extras"), system("javax.obex"), system(HTTP),
      new Library("android.net.ipsec.ike", "/apex/com.android.ipsec/javalib/android.net.ipsec.ike.jar", List.of()),
      new Library("android.telephony.satellite", "/system_ext/framework/SatelliteClient.jar", List.of()),
      new Library("androidx.window.extensions", "/system_ext/framework/androidx.window.extensions.jar", List.of()),
      new Library("androidx.window.sidecar", "/system_ext/framework/androidx.window.sidecar.jar", List.of()))
      .sorted(Comparator.comparingInt(library -> library.name.hashCode())).toList();

  private SystemLibraries() {}

  private static Library system(String name, String... needs) {
    return new Library(name, "/system/framework/" + name + ".jar", List.of(needs));
  }

  public static String[] names() { return ALL.stream().map(Library::name).toArray(String[]::new); }

  /** What the system says to an app without the permission (ContextImpl.enforce). */
  public static String refusal(int uid) {
    return "getDeclaredSharedLibraries: Neither user " + uid + " nor current process has " + PERMISSION + ".";
  }

  /**
   * The libraries an app depends on: those its {@code <uses-library>} elements name, required or not, as the system changes
   * them at install for an app that is not its own (PackageBackwardCompatibility): an old target gets what was once part of
   * the boot class path, the test runner brings the two it was split from, the HIDL ones are for system apps only, and
   * nobody needs the IKE one any more.
   */
  public static Set<String> used(Collection<String> declared, int targetSdk) {
    Set<String> used = new LinkedHashSet<>(declared);
    if (targetSdk < 28) used.add(HTTP);
    if (targetSdk < 30) used.add(TEST_BASE);
    if (used.contains(TEST_RUNNER)) used.addAll(List.of(TEST_BASE, TEST_MOCK));
    used.removeIf(name -> name.startsWith("android.hidl.") || name.equals("android.net.ipsec.ike"));
    return used;
  }

  /** The names in the {@code <uses-library>} elements of an APK. */
  public static Set<String> declared(Path apk) {
    Set<String> names = new LinkedHashSet<>();
    try (ZipFile zip = new ZipFile(apk.toFile()); InputStream in = zip.getInputStream(zip.getEntry("AndroidManifest.xml"))) {
      Axml.parse(in.readAllBytes(), Integer.MAX_VALUE, false, (tag, attrs) -> {
        if (tag.equals("uses-library") && attrs.get("android:name") != null) names.add(attrs.get("android:name"));
      });
    } catch (IOException e) {
      System.err.println("[apksim] the manifest's <uses-library> elements: " + e);
    }
    return names;
  }
}
