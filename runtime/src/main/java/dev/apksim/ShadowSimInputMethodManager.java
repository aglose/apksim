package dev.apksim;

import android.content.pm.ApplicationInfo;
import android.content.pm.ResolveInfo;
import android.content.pm.ServiceInfo;
import android.view.View;
import android.view.WindowManagerGlobal;
import android.view.inputmethod.InputMethodInfo;
import android.view.inputmethod.InputMethodManager;
import android.view.inputmethod.InputMethodSubtype;
import java.util.Collections;
import java.util.List;
import java.util.Map;
import org.robolectric.annotation.Implementation;
import org.robolectric.annotation.Implements;
import org.robolectric.shadows.ShadowInputMethodManager;
import org.robolectric.util.ReflectionHelpers;

/**
 * Provides a default system input method (en_US keyboard subtype) on first query so InputMethodManager does not look
 * like a device with no keyboard installed, answers getShortcutInputMethodsAndSubtypes() with a map instead of
 * throwing, reports isActive() true while a window of the app has focus, and isAcceptingText() true while a text editor
 * does. Honors explicit ShadowInputMethodManager overrides set by tests.
 */
@Implements(InputMethodManager.class)
public class ShadowSimInputMethodManager extends ShadowInputMethodManager {
  private static InputMethodSubtype defaultSubtype;
  private static InputMethodInfo defaultIme;

  private static synchronized InputMethodSubtype defaultSubtype() {
    if (defaultSubtype == null) {
      defaultSubtype = new InputMethodSubtype.InputMethodSubtypeBuilder()
          .setSubtypeId(1)
          .setSubtypeLocale("en_US")
          .setLanguageTag("en-US")
          .setSubtypeMode("keyboard")
          .setIsAsciiCapable(true)
          .build();
    }
    return defaultSubtype;
  }

  private static synchronized InputMethodInfo defaultIme() {
    if (defaultIme == null) {
      ApplicationInfo appInfo = new ApplicationInfo();
      appInfo.packageName = "dev.apksim.inputmethod";
      appInfo.flags = ApplicationInfo.FLAG_SYSTEM;
      ServiceInfo serviceInfo = new ServiceInfo();
      serviceInfo.packageName = appInfo.packageName;
      serviceInfo.name = "dev.apksim.inputmethod.SimInputMethodService";
      serviceInfo.applicationInfo = appInfo;
      ResolveInfo resolveInfo = new ResolveInfo();
      resolveInfo.serviceInfo = serviceInfo;
      defaultIme = new InputMethodInfo(resolveInfo, false, "dev.apksim.inputmethod.SettingsActivity",
          List.of(defaultSubtype()), 0, false);
    }
    return defaultIme;
  }

  @Implementation
  @Override
  protected List<InputMethodInfo> getInputMethodList() {
    List<InputMethodInfo> list = super.getInputMethodList();
    return list != null && !list.isEmpty() ? list : List.of(defaultIme());
  }

  @Implementation
  @Override
  protected List<InputMethodInfo> getEnabledInputMethodList() {
    List<InputMethodInfo> list = super.getEnabledInputMethodList();
    return list != null && !list.isEmpty() ? list : List.of(defaultIme());
  }

  @Implementation
  protected List<InputMethodSubtype> getEnabledInputMethodSubtypeList(
      InputMethodInfo imi, boolean allowsImplicitlySelectedSubtypes) {
    if (imi == null || imi.equals(defaultIme())) return List.of(defaultSubtype());
    int count = imi.getSubtypeCount();
    if (count == 0) return Collections.emptyList();
    java.util.ArrayList<InputMethodSubtype> out = new java.util.ArrayList<>(count);
    for (int i = 0; i < count; i++) out.add(imi.getSubtypeAt(i));
    return out;
  }

  @Implementation
  protected InputMethodInfo getCurrentInputMethodInfo() {
    return defaultIme();
  }

  @Implementation
  @Override
  protected InputMethodSubtype getCurrentInputMethodSubtype() {
    InputMethodSubtype sub = super.getCurrentInputMethodSubtype();
    return sub != null ? sub : defaultSubtype();
  }

  @Implementation
  protected Map<InputMethodInfo, List<InputMethodSubtype>> getShortcutInputMethodsAndSubtypes() {
    return Map.of(defaultIme(), List.of(defaultSubtype()));
  }

  @Implementation
  @Override
  protected boolean isActive() {
    if (super.isActive()) return true;
    List<View> views = ReflectionHelpers.getField(WindowManagerGlobal.getInstance(), "mViews");
    if (views != null) {
      for (int i = views.size() - 1; i >= 0; i--) {
        View v = views.get(i);
        if (v.getVisibility() == View.VISIBLE && v.hasWindowFocus()) return true;
      }
    }
    return false;
  }

  @Implementation
  @Override
  protected boolean isActive(View view) {
    if (super.isActive(view)) return true;
    return view != null && view.hasWindowFocus() && view.hasFocus();
  }

  /** True while a text editor has input focus. No input method connects to one here, so the framework's was always false. */
  @Implementation
  protected boolean isAcceptingText() {
    List<View> views = ReflectionHelpers.getField(WindowManagerGlobal.getInstance(), "mViews");
    if (views == null) return false;
    for (int i = views.size() - 1; i >= 0; i--) {
      View v = views.get(i);
      if (v.getVisibility() != View.VISIBLE || !v.hasWindowFocus()) continue;
      View focused = v.findFocus();
      return focused != null && focused.onCheckIsTextEditor();
    }
    return false;
  }
}
