package android.app;

import android.content.Context;
import android.content.res.Resources;
import android.content.res.XmlResourceParser;
import android.os.LocaleList;
import android.os.Parcel;
import android.os.Parcelable;
import java.util.ArrayList;
import java.util.Locale;
import org.xmlpull.v1.XmlPullParser;

/** The languages an app says it speaks: from code, or from the XML its manifest names. */
public class LocaleConfig implements Parcelable {
  public static final int STATUS_SUCCESS = 0, STATUS_NOT_SPECIFIED = 1, STATUS_PARSING_FAILED = 2;
  public static final String TAG_LOCALE_CONFIG = "locale-config", TAG_LOCALE = "locale";
  private static final int NAME = android.R.attr.name, DEFAULT = android.R.attr.defaultLocale;
  private LocaleList locales;
  private Locale defaultLocale;
  private int status = STATUS_NOT_SPECIFIED;

  public LocaleConfig(LocaleList locales) { this.locales = locales; status = STATUS_SUCCESS; }

  public LocaleConfig(Context context) {
    int id = resource();
    if (id == 0) return;
    Resources res = context.getResources();
    try (XmlResourceParser xml = res.getXml(id)) {
      ArrayList<Locale> found = new ArrayList<>();
      int event;
      while ((event = xml.next()) != XmlPullParser.END_DOCUMENT) {
        if (event != XmlPullParser.START_TAG) continue;
        if (xml.getName().equals(TAG_LOCALE_CONFIG)) {
          String tag = value(xml, DEFAULT);
          if (tag != null) defaultLocale = Locale.forLanguageTag(tag);
        } else if (xml.getName().equals(TAG_LOCALE)) {
          String tag = value(xml, NAME);
          if (tag != null) found.add(Locale.forLanguageTag(tag));
        }
      }
      locales = new LocaleList(found.toArray(new Locale[0]));
      status = STATUS_SUCCESS;
    } catch (Exception e) {
      android.util.Log.w("LocaleConfig", "Failed to parse XML configuration", e);
      status = STATUS_PARSING_FAILED;
    }
  }

  /** What the manifest's application element names. */
  private static native int resource();

  private static String value(XmlResourceParser xml, int attribute) {
    for (int i = 0; i < xml.getAttributeCount(); i++) if (xml.getAttributeNameResource(i) == attribute) return xml.getAttributeValue(i);
    return null;
  }

  public static LocaleConfig fromContextIgnoringOverride(Context context) { return new LocaleConfig(context); }
  public LocaleList getSupportedLocales() { return locales; }
  public Locale getDefaultLocale() { return defaultLocale; }
  public int getStatus() { return status; }

  @Override public int describeContents() { return 0; }
  @Override public void writeToParcel(Parcel to, int flags) { to.writeInt(status); to.writeParcelable(locales, flags); }
  private LocaleConfig(Parcel from) { status = from.readInt(); locales = from.readParcelable(LocaleList.class.getClassLoader()); }
  public static final Creator<LocaleConfig> CREATOR = new Creator<>() {
    @Override public LocaleConfig createFromParcel(Parcel from) { return new LocaleConfig(from); }
    @Override public LocaleConfig[] newArray(int size) { return new LocaleConfig[size]; }
  };
}
