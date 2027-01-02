package android.app;

import android.content.ComponentName;
import android.content.Context;
import android.content.pm.ActivityInfo;
import android.content.pm.PackageManager;
import android.content.res.Resources;
import android.content.res.XmlResourceParser;
import android.os.Parcel;
import android.os.Parcelable;
import android.text.InputType;
import android.view.inputmethod.EditorInfo;
import java.io.IOException;
import org.xmlpull.v1.XmlPullParser;
import org.xmlpull.v1.XmlPullParserException;

/** The searchable file of an activity: what its search box shows and where its suggestions come from. */
public final class SearchableInfo implements Parcelable {
  private static final String ANDROID = "http://schemas.android.com/apk/res/android", META = "android.app.searchable";
  private static final int SHOW_SEARCH = 1, LAUNCH_WEB = 2, LAUNCH_RECOGNIZER = 4, FROM_DATA = 16, FROM_TEXT = 32;
  private final int hint, mode, inputType, imeOptions, settings, threshold, voice, voiceModel, voicePrompt, voiceLanguage, voiceResults;
  private final boolean global, afterZero, autoUrl;
  private final String authority, path, selection, action, data, provider;
  private final ComponentName activity;

  static SearchableInfo read(Context context, ComponentName name) {
    if (!name.getPackageName().equals(context.getPackageName())) return null; // no other app is installed
    PackageManager packages = context.getPackageManager();
    try {
      ActivityInfo info = packages.getActivityInfo(name, PackageManager.GET_META_DATA);
      if (info.metaData == null || info.metaData.getInt(META) == 0) return null;
      Resources res = context.getResources();
      try (XmlResourceParser xml = res.getXml(info.metaData.getInt(META))) {
        int event;
        while ((event = xml.next()) != XmlPullParser.START_TAG && event != XmlPullParser.END_DOCUMENT) {}
        if (event != XmlPullParser.START_TAG || !"searchable".equals(xml.getName()) || xml.getAttributeResourceValue(ANDROID, "label", 0) == 0) return null;
        return new SearchableInfo(res, xml, name, packages);
      }
    } catch (PackageManager.NameNotFoundException | XmlPullParserException | IOException none) { return null; }
  }

  private static String text(Resources res, XmlResourceParser xml, String name) {
    int id = xml.getAttributeResourceValue(ANDROID, name, 0);
    return id != 0 ? res.getString(id) : xml.getAttributeValue(ANDROID, name);
  }
  private static int number(Resources res, XmlResourceParser xml, String name, int otherwise) {
    int id = xml.getAttributeResourceValue(ANDROID, name, 0);
    return id != 0 ? res.getInteger(id) : xml.getAttributeIntValue(ANDROID, name, otherwise);
  }
  private static boolean flag(Resources res, XmlResourceParser xml, String name) {
    int id = xml.getAttributeResourceValue(ANDROID, name, 0);
    return id != 0 ? res.getBoolean(id) : xml.getAttributeBooleanValue(ANDROID, name, false);
  }

  private SearchableInfo(Resources res, XmlResourceParser xml, ComponentName name, PackageManager packages) {
    activity = name;
    hint = xml.getAttributeResourceValue(ANDROID, "hint", 0);
    mode = number(res, xml, "searchMode", 0);
    inputType = number(res, xml, "inputType", InputType.TYPE_CLASS_TEXT | InputType.TYPE_TEXT_VARIATION_NORMAL);
    imeOptions = number(res, xml, "imeOptions", EditorInfo.IME_ACTION_GO);
    global = flag(res, xml, "includeInGlobalSearch");
    afterZero = flag(res, xml, "queryAfterZeroResults");
    autoUrl = flag(res, xml, "autoUrlDetect");
    settings = xml.getAttributeResourceValue(ANDROID, "searchSettingsDescription", 0);
    authority = text(res, xml, "searchSuggestAuthority");
    path = text(res, xml, "searchSuggestPath");
    selection = text(res, xml, "searchSuggestSelection");
    action = text(res, xml, "searchSuggestIntentAction");
    data = text(res, xml, "searchSuggestIntentData");
    threshold = number(res, xml, "searchSuggestThreshold", 0);
    voice = number(res, xml, "voiceSearchMode", 0);
    voiceModel = xml.getAttributeResourceValue(ANDROID, "voiceLanguageModel", 0);
    voicePrompt = xml.getAttributeResourceValue(ANDROID, "voicePromptText", 0);
    voiceLanguage = xml.getAttributeResourceValue(ANDROID, "voiceLanguage", 0);
    voiceResults = number(res, xml, "voiceMaxResults", 0);
    android.content.pm.ProviderInfo from = authority == null ? null : packages.resolveContentProvider(authority, 0);
    provider = from == null ? null : from.packageName;
  }
  private SearchableInfo(Parcel in) {
    hint = in.readInt(); mode = in.readInt(); inputType = in.readInt(); imeOptions = in.readInt(); settings = in.readInt(); threshold = in.readInt();
    voice = in.readInt(); voiceModel = in.readInt(); voicePrompt = in.readInt(); voiceLanguage = in.readInt(); voiceResults = in.readInt();
    global = in.readInt() != 0; afterZero = in.readInt() != 0; autoUrl = in.readInt() != 0;
    authority = in.readString(); path = in.readString(); selection = in.readString(); action = in.readString(); data = in.readString(); provider = in.readString();
    activity = ComponentName.readFromParcel(in);
  }
  @Override public void writeToParcel(Parcel out, int flags) {
    for (int v : new int[]{hint, mode, inputType, imeOptions, settings, threshold, voice, voiceModel, voicePrompt, voiceLanguage, voiceResults,
        global ? 1 : 0, afterZero ? 1 : 0, autoUrl ? 1 : 0}) out.writeInt(v);
    for (String s : new String[]{authority, path, selection, action, data, provider}) out.writeString(s);
    ComponentName.writeToParcel(activity, out);
  }
  @Override public int describeContents() { return 0; }
  public static final Parcelable.Creator<SearchableInfo> CREATOR = new Parcelable.Creator<SearchableInfo>() {
    @Override public SearchableInfo createFromParcel(Parcel in) { return new SearchableInfo(in); }
    @Override public SearchableInfo[] newArray(int size) { return new SearchableInfo[size]; }
  };

  public String getSuggestAuthority() { return authority; }
  public String getSuggestPackage() { return provider; }
  public ComponentName getSearchActivity() { return activity; }
  public boolean shouldRewriteQueryFromData() { return (mode & FROM_DATA) != 0; }
  public boolean shouldRewriteQueryFromText() { return (mode & FROM_TEXT) != 0; }
  public int getSettingsDescriptionId() { return settings; }
  public String getSuggestPath() { return path; }
  public String getSuggestSelection() { return selection; }
  public String getSuggestIntentAction() { return action; }
  public String getSuggestIntentData() { return data; }
  public int getSuggestThreshold() { return threshold; }
  public int getHintId() { return hint; }
  public boolean getVoiceSearchEnabled() { return (voice & SHOW_SEARCH) != 0; }
  public boolean getVoiceSearchLaunchWebSearch() { return (voice & LAUNCH_WEB) != 0; }
  public boolean getVoiceSearchLaunchRecognizer() { return (voice & LAUNCH_RECOGNIZER) != 0; }
  public int getVoiceLanguageModeId() { return voiceModel; }
  public int getVoicePromptTextId() { return voicePrompt; }
  public int getVoiceLanguageId() { return voiceLanguage; }
  public int getVoiceMaxResults() { return voiceResults; }
  public int getInputType() { return inputType; }
  public int getImeOptions() { return imeOptions; }
  public boolean shouldIncludeInGlobalSearch() { return global; }
  public boolean queryAfterZeroResults() { return afterZero; }
  public boolean autoUrlDetect() { return autoUrl; }
}
