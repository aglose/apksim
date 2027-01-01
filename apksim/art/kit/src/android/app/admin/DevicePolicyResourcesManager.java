package android.app.admin;

import android.graphics.drawable.Drawable;
import android.graphics.drawable.Icon;
import java.util.function.Supplier;

/** Texts and pictures an organisation puts in place of the app's. No organisation manages this device, so the app keeps its own. */
public class DevicePolicyResourcesManager {
  DevicePolicyResourcesManager() {}
  private static <T> T own(String id, Supplier<T> own) {
    java.util.Objects.requireNonNull(id, "id can't be null");
    return java.util.Objects.requireNonNull(own, "defaultLoader can't be null").get();
  }
  public Drawable getDrawable(String id, String style, Supplier<Drawable> own) { return own(id, own); }
  public Drawable getDrawable(String id, String style, String source, Supplier<Drawable> own) { return own(id, own); }
  public Drawable getDrawableForDensity(String id, String style, int density, Supplier<Drawable> own) { return own(id, own); }
  public Drawable getDrawableForDensity(String id, String style, String source, int density, Supplier<Drawable> own) { return own(id, own); }
  public Icon getDrawableAsIcon(String id, String style, String source, Icon own) { return own; }
  public Icon getDrawableAsIcon(String id, String style, Icon own) { return own; }
  public String getString(String id, Supplier<String> own) { return own(id, own); }
  public String getString(String id, Supplier<String> own, Object... args) { return own(id, own); }
}
