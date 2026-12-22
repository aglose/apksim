package dev.apksim;

import android.content.pm.ApplicationInfo;
import android.content.pm.PackageManager;
import android.content.pm.PackageManager.Property;
import android.content.res.AssetManager;
import android.content.res.Resources;
import android.content.res.TypedArray;
import android.content.res.XmlResourceParser;
import android.util.TypedValue;
import com.android.internal.R;
import java.util.ArrayList;
import java.util.List;
import java.util.Map;
import java.util.concurrent.ConcurrentHashMap;
import org.xmlpull.v1.XmlPullParser;

/**
 * An APK's {@code <property>} elements, for PackageManager.getProperty and queryXxxProperty: Robolectric answers every one
 * NameNotFoundException, and the PackageParser it installs an APK with does not keep them. Read from the APK's own
 * AndroidManifest.xml the first time an app asks, as the system reads it at install
 * (ParsingPackageUtils.parseMetaData): typed as the manifest's compiled values are, references resolved.
 *
 * <p>A component's property and its application's are apart, as in the system's PackageProperty: neither answers for the
 * other, and an activity-alias has its own.
 */
public final class ManifestProperties {
  /** One element, and the kind of the one it is in: "application", "activity" (an alias too), "provider"... */
  private record Entry(String kind, Property property) {}

  private static final Map<String, List<Entry>> BY_APK = new ConcurrentHashMap<>();

  private ManifestProperties() {}

  /** The property {@code name} of a package's application, or of its component {@code className}. */
  public static Property get(PackageManager pm, String name, String packageName, String className)
      throws PackageManager.NameNotFoundException {
    if (name == null || packageName == null) throw new NullPointerException(name == null ? "propertyName" : "packageName");
    for (Entry e : of(pm, packageName)) {
      if (e.property.getName().equals(name) && java.util.Objects.equals(e.property.getClassName(), className)) return e.property;
    }
    throw new PackageManager.NameNotFoundException(name);
  }

  /** Every property {@code name} in elements of {@code kind} that {@code packageName}'s manifest has. */
  public static List<Property> query(PackageManager pm, String kind, String name, String packageName) {
    if (name == null) throw new NullPointerException("propertyName");
    List<Property> out = new ArrayList<>();
    try {
      for (Entry e : of(pm, packageName)) {
        if (e.kind.equals(kind) && e.property.getName().equals(name)) out.add(e.property);
      }
    } catch (PackageManager.NameNotFoundException e) {
      // Not installed: it has none.
    }
    return out;
  }

  private static List<Entry> of(PackageManager pm, String packageName) throws PackageManager.NameNotFoundException {
    ApplicationInfo app = pm.getApplicationInfo(packageName, 0);
    if (app.sourceDir == null) return List.of();
    List<Entry> known = BY_APK.get(app.sourceDir);
    if (known != null) return known;
    List<Entry> read = read(pm.getResourcesForApplication(app), app);
    BY_APK.put(app.sourceDir, read);
    return read;
  }

  private static List<Entry> read(Resources res, ApplicationInfo app) {
    List<Entry> out = new ArrayList<>();
    AssetManager assets = res.getAssets();
    int cookie = assets.findCookieForPath(app.sourceDir);
    if (cookie == 0) return out;  // a package with no APK of its own (one the app or a test registered)
    try (XmlResourceParser xml = assets.openXmlResourceParser(cookie, "AndroidManifest.xml")) {
      String kind = null, component = null;
      for (int event; (event = xml.next()) != XmlPullParser.END_DOCUMENT; ) {
        if (event != XmlPullParser.START_TAG) continue;
        String tag = xml.getName();
        int depth = xml.getDepth();
        if (depth == 2) {
          kind = tag.equals("application") ? tag : null;
          component = null;
        } else if (depth == 3 && !tag.equals("property")) {
          kind = switch (tag) {
            case "activity", "activity-alias" -> "activity";
            case "provider", "receiver", "service" -> tag;
            default -> null;
          };
          component = kind == null ? null : className(app.packageName, xml.getAttributeValue(ANDROID, "name"));
        }
        if (!tag.equals("property") || depth > 4) continue;
        // An application's own can come after its components.
        boolean own = depth == 3;
        if (!own && kind == null) continue;
        Property p = property(res, xml, app.packageName, own ? null : component);
        if (p != null) out.add(new Entry(own ? "application" : kind, p));
      }
    } catch (java.io.IOException | org.xmlpull.v1.XmlPullParserException e) {
      System.err.println("[apksim] the manifest's <property> elements: " + e);
    }
    return List.copyOf(out);
  }

  private static final String ANDROID = "http://schemas.android.com/apk/res/android";

  private static String className(String packageName, String name) {
    if (name == null) return null;
    return name.startsWith(".") ? packageName + name : name.indexOf('.') < 0 ? packageName + "." + name : name;
  }

  private static Property property(Resources res, XmlResourceParser xml, String packageName, String className) {
    TypedArray a = res.obtainAttributes(xml, R.styleable.AndroidManifestProperty);
    try {
      String name = a.getNonConfigurationString(R.styleable.AndroidManifestProperty_name, 0);
      if (name == null) return null;
      TypedValue v = a.peekValue(R.styleable.AndroidManifestProperty_resource);
      if (v != null && v.resourceId != 0) return new Property(name, v.resourceId, true, packageName, className);
      v = a.peekValue(R.styleable.AndroidManifestProperty_value);
      if (v == null) return null;
      if (v.type == TypedValue.TYPE_STRING) return new Property(name, v.coerceToString().toString(), packageName, className);
      if (v.type == TypedValue.TYPE_INT_BOOLEAN) return new Property(name, v.data != 0, packageName, className);
      if (v.type >= TypedValue.TYPE_FIRST_INT && v.type <= TypedValue.TYPE_LAST_INT) {
        return new Property(name, v.data, false, packageName, className);
      }
      return v.type == TypedValue.TYPE_FLOAT ? new Property(name, v.getFloat(), packageName, className) : null;
    } finally {
      a.recycle();
    }
  }
}
