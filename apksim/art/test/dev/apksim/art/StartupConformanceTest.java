package dev.apksim.art;

import dev.apksim.dex.DexFile;
import java.io.*;
import java.nio.ByteBuffer;
import java.nio.file.*;
import java.nio.file.attribute.PosixFilePermission;
import java.util.*;
import java.util.zip.*;

/** Unit tests for cold-startup indexing/IO optimizations and AndroidX conformance/framework fixes. */
public final class StartupConformanceTest {
  public static void main(String[] args) throws Exception {
    apkIndexMapEntry();
    dexFilePivotSearch();
    lazyTableIdentifier();
    compatChanges();
    pointerPropertiesAndEditorDump();
    runnerAssignabilityAndPopupDecor();
    posixPermissions();
    System.out.println("Startup and conformance unit checks passed");
  }

  private static void check(boolean condition, String detail) {
    if (!condition) throw new AssertionError(detail);
  }

  private static void apkIndexMapEntry() throws IOException {
    Path apk = Files.createTempFile("art-index-", ".apk");
    try {
      byte[] small = new byte[1200];
      byte[] large = new byte[300 * 1024];
      for (int i = 0; i < small.length; i++) small[i] = (byte) (i * 31 + 7);
      for (int i = 0; i < large.length; i++) large[i] = (byte) ((i * 17 + (i >>> 8)) & 0xff);
      try (ZipOutputStream z = new ZipOutputStream(Files.newOutputStream(apk))) {
        ZipEntry stored = new ZipEntry("stored.bin");
        stored.setMethod(ZipEntry.STORED);
        stored.setSize(large.length);
        stored.setCompressedSize(large.length);
        CRC32 crc = new CRC32();
        crc.update(large);
        stored.setCrc(crc.getValue());
        z.putNextEntry(stored);
        z.write(large);
        z.closeEntry();

        ZipEntry smallDeflated = new ZipEntry("small.bin");
        z.putNextEntry(smallDeflated);
        z.write(small);
        z.closeEntry();

        ZipEntry largeDeflated = new ZipEntry("large.bin");
        z.putNextEntry(largeDeflated);
        z.write(large);
        z.closeEntry();
      }
      ApkIndex index = new ApkIndex(apk);
      for (String name : List.of("stored.bin", "small.bin", "large.bin")) {
        ApkIndex.Entry entry = index.entry(name);
        check(entry != null, "missing entry " + name);
        byte[] expected = name.equals("small.bin") ? small : large;
        ByteBuffer mapped = index.mapEntry(entry, expected.length);
        check(mapped.limit() == expected.length, name + " size " + mapped.limit());
        byte[] actual = new byte[expected.length];
        mapped.get(0, actual);
        check(Arrays.equals(expected, actual), name + " bytes differ");
      }
      // Lock-free offset reads via readAt.
      long[] place = index.place("stored.bin");
      check(place != null && place[1] == large.length, "stored place");
      byte[] slice = new byte[4096];
      index.readAt(place[0] + 12345, slice, slice.length);
      check(Arrays.equals(Arrays.copyOfRange(large, 12345, 12345 + slice.length), slice), "readAt slice");
      check(index.entry("missing.bin") == null, "absent entry");
    } finally {
      Files.deleteIfExists(apk);
    }
  }

  private static void dexFilePivotSearch() {
    DexFile dex = Kit.file();
    int[] defs = dex.classDefsByType();
    List<String> names = new ArrayList<>();
    for (int i = 0; i < defs.length; i++) {
      if (defs[i] >= 0) {
        String desc = dex.type(i);
        names.add(desc.substring(1, desc.length() - 1));
      }
    }
    check(!names.isEmpty(), "kit.dex has classes");
    // Verify exact lookup with cached strings, then after clearCaches() (uncached direct-buffer path + pivot rebuild).
    for (int pass = 0; pass < 2; pass++) {
      if (pass == 1) dex.clearCaches();
      for (String name : names) {
        int found = dex.classDefIndex(name);
        check(found >= 0, "pass " + pass + " missed " + name);
        check(dex.className(found).equals("L" + name + ";"), "wrong class for " + name);
      }
      // Out-of-range and inner-class prefix misses ($ sorts before ; in DEX UTF-16 order).
      check(dex.classDefIndex("0/BeforeAll") == -1, "before first");
      check(dex.classDefIndex("zzz/AfterAll") == -1, "after last");
      check(dex.classDefIndex("android/util/ArrayMap$Missing") == -1, "missing inner");
      check(dex.classDefIndex("android/util/ArrayMa") == -1, "missing prefix");
    }
  }

  private static void lazyTableIdentifier() throws IOException {
    Path fixture = Path.of("testapks/platform-fixture/platform-fixture.apk");
    Apk apk = Apk.read(fixture);
    Vm vm = new Vm(apk.files(), apk.manifest().packageName());
    vm.resources.configure(fixture, apk.index(), "en-US");
    int ok = vm.resources.identifier("ok", "string", "android");
    check(ok == 0x0104000a, "android:string/ok was 0x" + Integer.toHexString(ok));
    int cancel = vm.resources.identifier("cancel", "string", "android");
    check(cancel == 0x01040000, "android:string/cancel was 0x" + Integer.toHexString(cancel));
    check(vm.resources.identifier("no_such_entry_xyz", "string", "android") == 0, "missing name");
    check(vm.resources.identifier("ok", "no_such_type_xyz", "android") == 0, "missing type");
  }

  private static void compatChanges() throws IOException {
    Vm vm = new Vm(List.of(), "dev.apksim.test");
    long since36 = 377864165L; // DISABLE_OPT_OUT_EDGE_TO_EDGE
    long since37 = 297019750L; // RENDERSCRIPT_SCRIPTC_DEPRECATION_CHANGE_ID
    long disabled = 189969744L; // DOWNSCALE_65
    // Without a manifest, Framework.targetSdk() defaults to 37.
    check((int) vm.callStatic(Compat.CHANGES, "isChangeEnabled", "(J)Z", since36) == 1, "target37 since36 on");
    check((int) vm.callStatic(Compat.CHANGES, "isChangeEnabled", "(J)Z", since37) == 1, "target37 since37 on");
    check((int) vm.callStatic(Compat.CHANGES, "isChangeEnabled", "(J)Z", disabled) == 0, "target37 disabled off");
    // With platform-fixture's manifest (targetSdkVersion=36), since36 is on and since37 is off.
    Apk fixture = Apk.read(Path.of("testapks/platform-fixture/platform-fixture.apk"));
    check(fixture.manifest().targetSdk() == 36, "fixture targetSdk 36");
    vm.framework.manifest = fixture.manifest();
    check((int) vm.callStatic(Compat.CHANGES, "isChangeEnabled", "(J)Z", since36) == 1, "target36 since36 on");
    check((int) vm.callStatic(Compat.CHANGES, "isChangeEnabled", "(J)Z", since37) == 0, "target36 since37 off");
    check((int) vm.callStatic(Compat.CHANGES, "isChangeEnabled", "(J)Z", disabled) == 0, "target36 disabled off");
    // Uninstalled package takes the change's default (on unless disabled).
    check((int) vm.callStatic(Compat.CHANGES, "isChangeEnabled", "(JLjava/lang/String;Landroid/os/UserHandle;)Z",
        since37, "no.such.pkg", null) == 1, "uninstalled since37 default on");
    check((int) vm.callStatic(Compat.CHANGES, "isChangeEnabled", "(JLjava/lang/String;Landroid/os/UserHandle;)Z",
        disabled, "no.such.pkg", null) == 0, "uninstalled disabled off");
    // Reflection lookup must succeed for CompatChanges.
    Object cls = vm.findClass("android.app.compat.CompatChanges", true);
    Object method = vm.call(cls, "getMethod", "(Ljava/lang/String;[Ljava/lang/Class;)Ljava/lang/reflect/Method;",
        "isChangeEnabled", new Object[]{vm.classObject("J")});
    check(method != null, "CompatChanges.isChangeEnabled(long) reflectable");
  }

  private static void pointerPropertiesAndEditorDump() {
    Vm vm = new Vm(List.of(), "dev.apksim.test");
    Vm.Obj a = vm.construct(Motion.PROPERTIES);
    check((int) Beans.value(a, "id", "I") == -1, "default id -1");
    Beans.set(a, "id", 7);
    Beans.set(a, "toolType", 1);
    Vm.Obj b = vm.construct(Motion.PROPERTIES);
    vm.call(b, "copyFrom", "(" + Motion.PROPERTIES + ")V", a);
    check((int) Beans.value(b, "id", "I") == 7 && (int) Beans.value(b, "toolType", "I") == 1, "copyFrom");
    vm.call(b, "clear", "()V");
    check((int) Beans.value(b, "id", "I") == -1 && (int) Beans.value(b, "toolType", "I") == 0, "clear");

    Vm.Obj info = vm.construct("Landroid/view/inputmethod/EditorInfo;");
    vm.call(info, "setInitialSurroundingText", "(Ljava/lang/CharSequence;)V", "top-secret-password");
    List<String> lines = new ArrayList<>();
    Vm.Obj printer = Guest.callback("Landroid/util/Printer;", (n, args) -> { lines.add((String) args[0]); return null; });
    vm.call(info, "dump", "(Landroid/util/Printer;Ljava/lang/String;)V", printer, "> ");
    check(!lines.isEmpty(), "dump printed lines");
    for (String line : lines) check(!line.contains("top-secret-password"), "dump leaked surrounding text: " + line);
  }

  private static void runnerAssignabilityAndPopupDecor() throws IOException {
    Path fixture = Path.of("testapks/platform-fixture/platform-fixture.apk");
    Apk apk = Apk.read(fixture);
    Vm vm = new Vm(apk.files(), apk.manifest().packageName());
    vm.instrumentation = new InstrumentationApi(vm, fixture, "en-US", apk.manifest(), Map.of());
    check(vm.assignable("Landroidx/test/runner/AndroidJUnitRunner;", "Landroid/app/Instrumentation;"),
        "AndroidJUnitRunner assignable to Instrumentation");
    check("Landroid/app/Instrumentation;".equals(vm.superType("Landroidx/test/runner/AndroidJUnitRunner;")),
        "AndroidJUnitRunner superType");
    check(vm.assignable(Popups.DECOR, "Landroid/widget/FrameLayout;"), "PopupDecorView extends FrameLayout");
    check(vm.assignable(Popups.DECOR, "Landroid/view/View;"), "PopupDecorView extends View");
  }

  private static void posixPermissions() throws IOException {
    Vm vm = new Vm(List.of(), "dev.apksim.test");
    String dir = "/data/user/0/dev.apksim.test/files";
    String path = dir + "/perm-test.txt";
    vm.storage.create(dir, true, true);
    check(vm.storage.create(path, false), "create file");
    check(vm.storage.mode(path, 0440), "set mode 0440");
    Path guestPath = vm.nio.path(path);
    Set<PosixFilePermission> perms = vm.nio.provider().readAttributes(guestPath, java.nio.file.attribute.PosixFileAttributes.class).permissions();
    check(perms.contains(PosixFilePermission.OWNER_READ) && !perms.contains(PosixFilePermission.OWNER_WRITE),
        "0440 owner perms: " + perms);
    check(vm.storage.mode(path, 0700), "set mode 0700");
    perms = vm.nio.provider().readAttributes(guestPath, java.nio.file.attribute.PosixFileAttributes.class).permissions();
    check(perms.contains(PosixFilePermission.OWNER_READ) && perms.contains(PosixFilePermission.OWNER_WRITE)
        && perms.contains(PosixFilePermission.OWNER_EXECUTE), "0700 owner perms: " + perms);
  }
}
