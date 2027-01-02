package dev.apksim.art;

import dev.apksim.ArtManifest;
import java.util.Locale;
import java.util.Map;

/** The same 28 words as NativeAssets.configuration, for both ART implementations of AConfiguration. */
final class ArtConfiguration {
  static int[] snapshot(Vm vm, Vm.Obj manager) {
    if (manager == null) return null;
    Vm.Obj config = vm.resources.assetConfiguration(manager);
    if (config == null) return null;
    Map<String, Object> fields = config.fields;
    Resources.Assets assets = manager.data instanceof Resources.Scope scope ? scope.set() :
        manager.data instanceof Resources.Assets set ? set : null;
    ResConfig c = Configs.of(vm).settings(config, assets);
    Locale locale = Configs.of(vm).resourceLocale(fields, assets);
    String variant = locale.getVariant(), numbering = locale.getUnicodeLocaleType("nu");
    int layout = (int) fields.getOrDefault("screenLayout", 0);
    return new int[] {
        c.mcc(), c.mnc(), code(c.language(), 'a'), code(c.region(), '0'), c.orientation(), c.touchscreen(),
        c.density(), c.keyboard(), c.navigation(), c.input(), c.screenWidth(), c.screenHeight(), ArtManifest.DEVICE_SDK,
        0, c.layout(), c.uiMode(), c.smallest(), c.widthDp(), c.heightDp(), (layout >>> 8) & 3, c.color(),
        Configs.grammaticalGender(config), pack(c.script(), 0), pack(variant, 0), pack(variant, 4),
        pack(numbering, 0), pack(numbering, 4), 0
    };
  }

  // Inverse of ResConfig.code. Android compresses three letters or three region digits into two bytes.
  private static int code(String s, char base) {
    if (s.length() != 3) return pack(s, 0) & 0xffff;
    int a = s.charAt(0) - base, b = s.charAt(1) - base, c = s.charAt(2) - base;
    return 0x80 | c << 2 | b >> 3 | (a | (b & 7) << 5) << 8;
  }

  private static int pack(String s, int offset) {
    int word = 0;
    if (s != null) for (int i = 0; i < 4 && offset + i < s.length(); i++)
      word |= (s.charAt(offset + i) & 255) << (8 * i);
    return word;
  }
}
