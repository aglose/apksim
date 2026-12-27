package dev.apksim;

import android.content.res.AssetFileDescriptor;
import android.content.res.AssetManager;
import java.io.FileDescriptor;
import java.io.IOException;
import java.io.InputStream;
import java.lang.reflect.Field;
import java.util.ArrayList;
import org.robolectric.res.android.CppAssetManager2;
import org.robolectric.res.android.Registries;
import org.robolectric.res.android.ResTable_config;

/**
 * The Java side of libandroid's asset calls for loaded ELF code (native/assets.c: AAssetManager_open, openDir,
 * AAsset_openFileDescriptor): what an app's AssetManager answers, read through its Java API, so native code sees the
 * same assets as the app's Java code (the APK, split APKs, the framework's). Only called from native code; a missing
 * asset or folder is null, as AAssetManager_open's NULL.
 */
final class NativeAssets {
  private static final Field ASSET_MANAGER_OBJECT = assetManagerObjectField();

  private NativeAssets() {}

  private static Field assetManagerObjectField() {
    try {
      Field f = AssetManager.class.getDeclaredField("mObject");
      f.setAccessible(true);
      return f;
    } catch (ReflectiveOperationException e) {
      return null;
    }
  }

  /**
   * The AssetManager's active ResTable_config (plus per-AssetManager grammatical gender and BCP-47 locale script,
   * variant, and numbering system), packed into 28 ints for native/aconfig.c (AConfiguration_fromAssetManager), or
   * null when the AssetManager is null, finalized or unmapped.
   */
  static int[] configuration(AssetManager am) {
    if (am == null || ASSET_MANAGER_OBJECT == null) return null;
    synchronized (am) {
      long ptr;
      try {
        ptr = ASSET_MANAGER_OBJECT.getLong(am);
      } catch (IllegalAccessException | RuntimeException e) {
        return null;
      }
      if (ptr == 0) return null;
      CppAssetManager2 cpp;
      try {
        cpp = Registries.NATIVE_ASSET_MANAGER_REGISTRY.getNativeObject(ptr);
      } catch (RuntimeException e) {
        return null;
      }
      if (cpp == null) return null;
      ResTable_config cfg = cpp.GetConfiguration();
      if (cfg == null) return null;
      int[] out = new int[28];
      out[0] = cfg.mcc & 0xffff;
      out[1] = cfg.mnc & 0xffff;
      out[2] = (cfg.language != null && cfg.language.length >= 2)
          ? ((cfg.language[0] & 0xff) | ((cfg.language[1] & 0xff) << 8)) : 0;
      out[3] = (cfg.country != null && cfg.country.length >= 2)
          ? ((cfg.country[0] & 0xff) | ((cfg.country[1] & 0xff) << 8)) : 0;
      out[4] = cfg.orientation & 0xff;
      out[5] = cfg.touchscreen & 0xff;
      out[6] = cfg.density & 0xffff;
      out[7] = cfg.keyboard & 0xff;
      out[8] = cfg.navigation & 0xff;
      out[9] = cfg.inputFlags & 0xff;
      out[10] = cfg.screenWidth & 0xffff;
      out[11] = cfg.screenHeight & 0xffff;
      out[12] = cfg.sdkVersion & 0xffff;
      out[13] = cfg.minorVersion & 0xffff;
      out[14] = cfg.screenLayout & 0xff;
      out[15] = cfg.uiMode & 0xff;
      out[16] = cfg.smallestScreenWidthDp & 0xffff;
      out[17] = cfg.screenWidthDp & 0xffff;
      out[18] = cfg.screenHeightDp & 0xffff;
      out[19] = cfg.screenLayout2 & 0xff;
      out[20] = cfg.colorMode & 0xff;
      out[21] = cpp.GetGrammaticalGender() & 0x03;
      out[22] = pack4(cfg.localeScript, 0);
      out[23] = pack4(cfg.localeVariant, 0);
      out[24] = pack4(cfg.localeVariant, 4);
      byte[] numberingSystem = cpp.GetLocaleNumberingSystem();
      out[25] = pack4(numberingSystem, 0);
      out[26] = pack4(numberingSystem, 4);
      out[27] = cpp.IsLocaleScriptComputed() ? 1 : 0;
      return out;
    }
  }

  private static int pack4(byte[] bytes, int off) {
    if (bytes == null) return 0;
    int v = 0;
    for (int i = 0; i < 4 && off + i < bytes.length; i++) {
      v |= (bytes[off + i] & 0xff) << (i * 8);
    }
    return v;
  }

  /** The whole asset, or null when there is none (or it is a folder). */
  static byte[] read(AssetManager am, String name) {
    try (InputStream in = am.open(name, AssetManager.ACCESS_BUFFER)) {
      return in.readAllBytes();
    } catch (IOException | RuntimeException e) {
      return null;
    }
  }

  /**
   * The files (not subfolders) in an asset folder, by name, as AAssetDir_getNextFileName lists them; empty for a folder
   * with none, as a device's openDir gives an empty AAssetDir.
   */
  static String[] files(AssetManager am, String dir) {
    String[] names;
    try {
      names = am.list(dir);
    } catch (IOException | RuntimeException e) {
      return new String[0];
    }
    if (names == null) return new String[0];
    String prefix = dir.isEmpty() || dir.endsWith("/") ? dir : dir + "/";
    ArrayList<String> files = new ArrayList<>(names.length);
    for (String n : names) {
      String[] sub;
      try {
        sub = am.list(prefix + n);
      } catch (IOException | RuntimeException e) {
        sub = null;
      }
      if (sub == null || sub.length == 0) files.add(n);  // an asset folder is never empty in an APK
    }
    return files.toArray(new String[0]);
  }

  /**
   * A stored (uncompressed) asset's AssetFileDescriptor, still open: native code dups its descriptor, reads its start
   * and length, then closes it. Null for a compressed asset, as on a device, or a missing one.
   */
  static AssetFileDescriptor fd(AssetManager am, String name) {
    AssetFileDescriptor afd = null;
    try {
      afd = am.openFd(name);
      FileDescriptor fd = afd.getFileDescriptor();
      if (fd != null && fd.valid()) return afd;
    } catch (IOException | RuntimeException e) {
      // compressed or missing
    }
    if (afd != null) {
      try {
        afd.close();
      } catch (IOException e) {
        // nothing to keep
      }
    }
    return null;
  }
}
