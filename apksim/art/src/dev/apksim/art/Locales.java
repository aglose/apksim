package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import java.util.Arrays;
import java.util.List;
import java.util.Locale;

/** android.os.LocaleList over the locale of the host. */
final class Locales {
  static final String TYPE = "Landroid/os/LocaleList;";

  static Obj of(Vm vm, List<Locale> locales) {
    Obj list = vm.allocate(TYPE);
    list.data = List.copyOf(locales);
    return list;
  }

  @SuppressWarnings("unchecked")
  static List<Locale> list(Obj self) { return (List<Locale>) self.data; }

  static Object call(Vm vm, String owner, String method, Obj self, Object[] a) {
    if (!owner.equals(TYPE)) return Platform.MISSING;
    switch (method) {
      case "<init>([Ljava/util/Locale;)V" -> {
        var locales = new java.util.LinkedHashSet<Locale>();
        for (Object locale : (Object[]) a[0]) locales.add((Locale) java.util.Objects.requireNonNull(locale));
        self.data = List.copyOf(locales);
        return null;
      }
      case "getDefault()" + TYPE, "getAdjustedDefault()" + TYPE -> { return of(vm, List.of(Locale.getDefault())); }
      case "matchesLanguageAndScript(Ljava/util/Locale;Ljava/util/Locale;)Z" -> { return matches(vm, (Locale) a[0], (Locale) a[1]) ? 1 : 0; }
      case "getEmptyLocaleList()" + TYPE -> { return of(vm, List.of()); }
      case "setDefault(" + TYPE + ")V" -> { if (!list((Obj) a[0]).isEmpty()) Locale.setDefault(list((Obj) a[0]).get(0)); return null; }
      case "forLanguageTags(Ljava/lang/String;)" + TYPE -> {
        String tags = (String) a[0];
        return of(vm, tags == null || tags.isEmpty() ? List.of() : Arrays.stream(tags.split(",")).map(Locale::forLanguageTag).toList());
      }
      default -> {}
    }
    if (self == null) return Platform.MISSING;
    List<Locale> all = list(self);
    return switch (method) {
      case "size()I" -> all.size();
      case "isEmpty()Z" -> all.isEmpty() ? 1 : 0;
      case "get(I)Ljava/util/Locale;" -> (int) a[0] >= 0 && (int) a[0] < all.size() ? all.get((int) a[0]) : null;
      case "indexOf(Ljava/util/Locale;)I" -> all.indexOf(a[0]);
      case "toLanguageTags()Ljava/lang/String;" -> String.join(",", all.stream().map(Locale::toLanguageTag).toList());
      case "getFirstMatch([Ljava/lang/String;)Ljava/util/Locale;" -> {
        for (Locale locale : all) for (Object tag : (Object[]) a[0])
          if (matches(vm, Locale.forLanguageTag((String) tag), locale)) yield locale;
        yield all.isEmpty() ? null : all.get(0);
      }
      case "toString()Ljava/lang/String;" -> all.toString().replace(" ", "");
      case "hashCode()I" -> all.hashCode();
      case "equals(Ljava/lang/Object;)Z" -> a[0] instanceof Obj o && o.type.equals(TYPE) && list(o).equals(all) ? 1 : 0;
      default -> Platform.MISSING;
    };
  }

  /** Would a reader of one follow the other? The same language, in the script it is usually written in there. */
  static boolean matches(Vm vm, Locale supported, Locale desired) {
    if (supported.equals(desired)) return true;
    if (!supported.getLanguage().equals(desired.getLanguage())) return false;
    String script = script(vm, supported);
    if (script.isEmpty()) return supported.getCountry().isEmpty() || supported.getCountry().equals(desired.getCountry());
    return script.equals(script(vm, desired));
  }
  private static String script(Vm vm, Locale of) {
    if (!of.getScript().isEmpty()) return of.getScript();
    String ulocale = "Landroid/icu/util/ULocale;";
    Object full = vm.callStatic(ulocale, "addLikelySubtags", "(" + ulocale + ")" + ulocale, vm.callStatic(ulocale, "forLocale", "(Ljava/util/Locale;)" + ulocale, of));
    return (String) vm.call(full, "getScript", "()Ljava/lang/String;");
  }
}
