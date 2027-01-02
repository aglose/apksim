package android.content;

import android.content.pm.ApplicationInfo;
import android.content.pm.PackageManager;
import android.content.res.Resources;
import android.content.res.XmlResourceParser;
import android.os.Bundle;
import android.os.Parcelable;
import android.os.PersistableBundle;
import java.io.IOException;
import java.util.ArrayList;
import java.util.Collections;
import java.util.List;
import org.xmlpull.v1.XmlPullParser;
import org.xmlpull.v1.XmlPullParserException;

/** The settings an administrator may fix, as the app's manifest declares them. This phone has no administrator. */
public class RestrictionsManager {
  public static final String
      ACTION_PERMISSION_RESPONSE_RECEIVED = "android.content.action.PERMISSION_RESPONSE_RECEIVED",
      ACTION_REQUEST_LOCAL_APPROVAL = "android.content.action.REQUEST_LOCAL_APPROVAL",
      ACTION_REQUEST_PERMISSION = "android.content.action.REQUEST_PERMISSION",
      EXTRA_PACKAGE_NAME = "android.content.extra.PACKAGE_NAME",
      EXTRA_REQUEST_BUNDLE = "android.content.extra.REQUEST_BUNDLE",
      EXTRA_REQUEST_ID = "android.content.extra.REQUEST_ID", EXTRA_REQUEST_TYPE = "android.content.extra.REQUEST_TYPE",
      EXTRA_RESPONSE_BUNDLE = "android.content.extra.RESPONSE_BUNDLE",
      META_DATA_APP_RESTRICTIONS = "android.content.APP_RESTRICTIONS",
      REQUEST_KEY_APPROVE_LABEL = "android.request.approve_label", REQUEST_KEY_DATA = "android.request.data",
      REQUEST_KEY_DENY_LABEL = "android.request.deny_label", REQUEST_KEY_ICON = "android.request.icon",
      REQUEST_KEY_ID = "android.request.id", REQUEST_KEY_MESSAGE = "android.request.mesg",
      REQUEST_KEY_NEW_REQUEST = "android.request.new_request", REQUEST_KEY_TITLE = "android.request.title",
      REQUEST_TYPE_APPROVAL = "android.request.type.approval", RESPONSE_KEY_ERROR_CODE = "android.response.errorcode",
      RESPONSE_KEY_MESSAGE = "android.response.msg", RESPONSE_KEY_RESPONSE_TIMESTAMP = "android.response.timestamp",
      RESPONSE_KEY_RESULT = "android.response.result";
  public static final int RESULT_APPROVED = 1, RESULT_DENIED = 2, RESULT_ERROR = 5, RESULT_ERROR_BAD_REQUEST = 1,
      RESULT_ERROR_INTERNAL = 3, RESULT_ERROR_NETWORK = 2, RESULT_NO_RESPONSE = 3, RESULT_UNKNOWN_REQUEST = 4;
  private static final String ANDROID = "http://schemas.android.com/apk/res/android";
  private final Context context;
  RestrictionsManager(Context context) { this.context = context; }

  public Bundle getApplicationRestrictions() { return new Bundle(); }
  public List<Bundle> getApplicationRestrictionsPerAdmin() { return Collections.emptyList(); }
  public boolean hasRestrictionsProvider() { return false; }
  public Intent createLocalApprovalIntent() { return null; }
  public void requestPermission(String type, String id, PersistableBundle request) {
    if (type == null || id == null || request == null) throw new NullPointerException("request arguments cannot be null");
    throw new IllegalStateException("Cannot request permission without a restrictions provider registered");
  }
  public void notifyPermissionResponse(String app, PersistableBundle response) {
    throw new SecurityException("Only the restrictions provider may answer");
  }

  public List<RestrictionEntry> getManifestRestrictions(String app) {
    ApplicationInfo info;
    try { info = context.getPackageManager().getApplicationInfo(app, PackageManager.GET_META_DATA); }
    catch (PackageManager.NameNotFoundException e) { throw new IllegalArgumentException("No such package " + app); }
    int id = info.metaData == null ? 0 : info.metaData.getInt("android.content.APP_RESTRICTIONS");
    if (id == 0) return null;
    Resources res = context.getResources();
    try (XmlResourceParser xml = res.getXml(id)) {
      List<RestrictionEntry> all = new ArrayList<>();
      int event;
      while ((event = xml.next()) != XmlPullParser.END_DOCUMENT)
        if (event == XmlPullParser.START_TAG && xml.getName().equals("restriction")) { RestrictionEntry e = entry(res, xml); if (e != null) all.add(e); }
      return all;
    } catch (XmlPullParserException | IOException wrong) {
      android.util.Log.w("RestrictionsManager", "Reading restriction metadata for " + app, wrong);
      return null;
    }
  }

  private static String text(Resources res, XmlResourceParser xml, String name) {
    int id = xml.getAttributeResourceValue(ANDROID, name, 0);
    return id != 0 ? res.getString(id) : xml.getAttributeValue(ANDROID, name);
  }
  private static String[] array(Resources res, XmlResourceParser xml, String name) {
    int id = xml.getAttributeResourceValue(ANDROID, name, 0);
    return id == 0 ? null : res.getStringArray(id);
  }
  private static RestrictionEntry entry(Resources res, XmlResourceParser xml) throws XmlPullParserException, IOException {
    int type = xml.getAttributeIntValue(ANDROID, "restrictionType", -1);
    String key = text(res, xml, "key"), start = text(res, xml, "defaultValue");
    if (type == -1 || key == null) return null;
    RestrictionEntry e = new RestrictionEntry(type, key);
    e.setTitle(text(res, xml, "title"));
    e.setDescription(text(res, xml, "description"));
    e.setChoiceEntries(array(res, xml, "entries"));
    e.setChoiceValues(array(res, xml, "entryValues"));
    switch (type) {
      case RestrictionEntry.TYPE_NULL: case RestrictionEntry.TYPE_CHOICE: case RestrictionEntry.TYPE_STRING: e.setSelectedString(start); break;
      case RestrictionEntry.TYPE_INTEGER: e.setIntValue(start == null ? 0 : Integer.decode(start)); break;
      case RestrictionEntry.TYPE_BOOLEAN: e.setSelectedState(Boolean.parseBoolean(start)); break;
      case RestrictionEntry.TYPE_MULTI_SELECT: e.setAllSelectedStrings(array(res, xml, "defaultValue")); break;
      case RestrictionEntry.TYPE_BUNDLE: case RestrictionEntry.TYPE_BUNDLE_ARRAY: {
        List<RestrictionEntry> parts = new ArrayList<>();
        int depth = xml.getDepth(), event;
        while ((event = xml.next()) != XmlPullParser.END_DOCUMENT && (event != XmlPullParser.END_TAG || xml.getDepth() > depth))
          if (event == XmlPullParser.START_TAG && xml.getName().equals("restriction")) { RestrictionEntry part = entry(res, xml); if (part != null) parts.add(part); }
        e.setRestrictions(parts.toArray(new RestrictionEntry[0]));
        break;
      }
      default: android.util.Log.w("RestrictionsManager", "Unknown restriction type " + type);
    }
    return e;
  }

  public static Bundle convertRestrictionsToBundle(List<RestrictionEntry> all) {
    Bundle out = new Bundle();
    for (RestrictionEntry e : all) switch (e.getType()) {
      case RestrictionEntry.TYPE_BOOLEAN: out.putBoolean(e.getKey(), e.getSelectedState()); break;
      case RestrictionEntry.TYPE_CHOICE: case RestrictionEntry.TYPE_CHOICE_LEVEL: case RestrictionEntry.TYPE_MULTI_SELECT:
        out.putStringArray(e.getKey(), e.getAllSelectedStrings()); break;
      case RestrictionEntry.TYPE_INTEGER: out.putInt(e.getKey(), e.getIntValue()); break;
      case RestrictionEntry.TYPE_STRING: case RestrictionEntry.TYPE_NULL: out.putString(e.getKey(), e.getSelectedString()); break;
      case RestrictionEntry.TYPE_BUNDLE: out.putBundle(e.getKey(), convertRestrictionsToBundle(java.util.Arrays.asList(e.getRestrictions()))); break;
      case RestrictionEntry.TYPE_BUNDLE_ARRAY: {
        Parcelable[] parts = new Parcelable[e.getRestrictions().length];
        for (int i = 0; i < parts.length; i++) parts[i] = convertRestrictionsToBundle(java.util.Arrays.asList(e.getRestrictions()[i].getRestrictions()));
        out.putParcelableArray(e.getKey(), parts);
        break;
      }
      default: throw new IllegalArgumentException("Unsupported restrictionEntry type: " + e.getType());
    }
    return out;
  }
}
