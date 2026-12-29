package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import java.util.ArrayList;
import java.util.List;

/** The input methods of this phone: the engine's own keyboard, on, and any the app brings, not turned on in settings. */
final class Keyboards {
  static final String INFO = "Landroid/view/inputmethod/InputMethodInfo;";
  static final String SUBTYPE = "Landroid/view/inputmethod/InputMethodSubtype;";
  private static final String PACKAGE = "com.android.inputmethod.latin", CLASS = PACKAGE + ".LatinIME", TEXT = "Ljava/lang/String;", LABEL = "Ljava/lang/CharSequence;",
      MANAGER = "Landroid/content/pm/PackageManager;", COMPONENT = "Landroid/content/ComponentName;";
  private Keyboards() {}

  private static Obj info(Vm vm, String pkg, String type, String label) { return Beans.make(vm, INFO, "packageName", pkg, "serviceName", type, "label", label); }
  static Obj current(Vm vm) {
    Obj keyboard = info(vm, PACKAGE, CLASS, "Android Keyboard");
    Beans.set(keyboard, "settingsActivity", PACKAGE + ".settings.SettingsActivity");
    return keyboard;
  }

  // InputMethodInfo's identity is its flattened component, independent of its label and settings.
  private static String id(Obj info) {
    return new Component((String) Beans.value(info, "packageName", TEXT), (String) Beans.value(info, "serviceName", TEXT)).shortString();
  }

  /** Its one layout, letters for the language the phone is set to. */
  static Obj defaultSubtype(Vm vm) {
    Obj out = vm.allocate(SUBTYPE);
    out.data = vm.resources.locale();
    return out;
  }
  static boolean isBuiltIn(Object imi) {
    return imi instanceof Obj o && PACKAGE.equals(Beans.value(o, "packageName", TEXT))
        && CLASS.equals(Beans.value(o, "serviceName", TEXT));
  }
  static List<Object> enabled(Vm vm) { return new ArrayList<>(List.of(current(vm))); }
  static List<Object> all(Vm vm) {
    List<Object> out = enabled(vm);
    Obj intent = vm.construct("Landroid/content/Intent;", "(" + TEXT + ")V", "android.view.InputMethod");
    Obj manager = (Obj) vm.call(vm.framework.app, "getPackageManager", "()" + MANAGER);
    for (Object o : (List<?>) Interpreter.identity(vm.call(manager, "queryIntentServices", "(Landroid/content/Intent;I)Ljava/util/List;", intent, 0))) {
      Obj service = (Obj) Beans.value((Obj) o, "serviceInfo", "Landroid/content/pm/ServiceInfo;");
      String pkg = (String) Beans.value(service, "packageName", TEXT), type = (String) Beans.value(service, "name", TEXT);
      out.add(info(vm, pkg, type, String.valueOf(vm.call(service, "loadLabel", "(" + MANAGER + ")" + LABEL, manager))));
    }
    return out;
  }

  static Object invoke(Vm vm, Obj self, String method, Object[] a) {
    String pkg = self == null ? null : (String) Beans.value(self, "packageName", TEXT), type = self == null ? null : (String) Beans.value(self, "serviceName", TEXT);
    return switch (method) {
      case "getId()" + TEXT -> id(self);
      case "hashCode()I" -> id(self).hashCode();
      case "equals(Ljava/lang/Object;)Z" -> a[0] instanceof Obj o && INFO.equals(o.type) && id(self).equals(id(o)) ? 1 : 0;
      case "getComponent()" + COMPONENT -> vm.construct(COMPONENT, "(" + TEXT + TEXT + ")V", pkg, type);
      case "loadLabel(" + MANAGER + ")" + LABEL -> Beans.value(self, "label", LABEL);
      case "getServiceInfo()Landroid/content/pm/ServiceInfo;" -> Beans.make(vm, "Landroid/content/pm/ServiceInfo;", "packageName", pkg, "name", type, "enabled", 1, "exported", 1,
          "permission", "android.permission.BIND_INPUT_METHOD");
      case "getSubtypeCount()I" -> isBuiltIn(self) ? 1 : 0;
      case "getSubtypeAt(I)" + SUBTYPE -> {
        if (isBuiltIn(self) && (int) a[0] == 0) yield defaultSubtype(vm);
        throw new Vm.Thrown(new IndexOutOfBoundsException("subtype index " + a[0]));
      }
      case "getIsDefaultResourceId()I" -> 0;
      default -> Platform.MISSING;
    };
  }

  static Object subtype(Vm vm, Obj self, String method, Object[] a) {
    java.util.Locale locale = self != null && self.data instanceof java.util.Locale l ? l : vm.resources.locale();
    return switch (method) {
      case "getLocale()" + TEXT -> locale.toString();
      case "getLanguageTag()" + TEXT -> locale.toLanguageTag();
      case "getLocaleObject()Ljava/util/Locale;" -> locale;
      case "getMode()" + TEXT -> "keyboard";
      case "getExtraValue()" + TEXT -> "";
      case "getExtraValueOf(" + TEXT + ")" + TEXT -> null;
      case "containsExtraValueKey(" + TEXT + ")Z", "isAuxiliary()Z", "overridesImplicitlyEnabledSubtype()Z",
           "getNameResId()I", "getIconResId()I", "describeContents()I" -> 0;
      case "isAsciiCapable()Z", "getSubtypeId()I" -> 1;
      case "getDisplayName(Landroid/content/Context;" + TEXT + "Landroid/content/pm/ApplicationInfo;)" + LABEL -> locale.getDisplayName(locale);
      case "hashCode()I" -> locale.hashCode();
      case "equals(Ljava/lang/Object;)Z" -> a[0] instanceof Obj o && SUBTYPE.equals(o.type)
          && locale.equals(o.data instanceof java.util.Locale l ? l : vm.resources.locale()) ? 1 : 0;
      default -> Platform.MISSING;
    };
  }
}
