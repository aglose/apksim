package android.view.textclassifier;

import android.os.LocaleList;
import java.util.ArrayList;
import java.util.Collection;
import java.util.Collections;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Set;

/** What a text is about. The device has no classifier service, so its own is NO_OP: every text is of no known kind. */
public interface TextClassifier {
  String EXTRA_FROM_TEXT_CLASSIFIER = "android.view.textclassifier.extra.FROM_TEXT_CLASSIFIER", EXTRA_OTP_TRUSTED_PACKAGES = "android.view.textclassifier.extra.OTP_TRUSTED_PACKAGES", EXTRA_TEXT_ORIGIN_PACKAGE = "android.view.textclassifier.extra.TEXT_ORIGIN_PACKAGE";
  String HINT_TEXT_IS_EDITABLE = "android.text_is_editable", HINT_TEXT_IS_NOT_EDITABLE = "android.text_is_not_editable";
  String TYPE_UNKNOWN = "", TYPE_OTHER = "other", TYPE_EMAIL = "email", TYPE_PHONE = "phone", TYPE_ADDRESS = "address", TYPE_URL = "url", TYPE_DATE = "date", TYPE_DATE_TIME = "datetime", TYPE_FLIGHT_NUMBER = "flight";
  String WIDGET_TYPE_TEXTVIEW = "textview", WIDGET_TYPE_EDITTEXT = "edittext", WIDGET_TYPE_UNSELECTABLE_TEXTVIEW = "nosel-textview", WIDGET_TYPE_WEBVIEW = "webview", WIDGET_TYPE_EDIT_WEBVIEW = "edit-webview",
      WIDGET_TYPE_CUSTOM_TEXTVIEW = "customview", WIDGET_TYPE_CUSTOM_EDITTEXT = "customedit", WIDGET_TYPE_CUSTOM_UNSELECTABLE_TEXTVIEW = "nosel-customview", WIDGET_TYPE_NOTIFICATION = "notification", WIDGET_TYPE_CLIPBOARD = "clipboard", WIDGET_TYPE_UNKNOWN = "unknown";
  TextClassifier NO_OP = new TextClassifier() { @Override public String toString() { return "TextClassifier.NO_OP"; } };

  default TextSelection suggestSelection(TextSelection.Request request) { return new TextSelection.Builder(request.getStartIndex(), request.getEndIndex()).build(); }
  default TextSelection suggestSelection(CharSequence text, int start, int end, LocaleList locales) { return suggestSelection(new TextSelection.Request.Builder(text, start, end).setDefaultLocales(locales).build()); }
  default TextClassification classifyText(TextClassification.Request request) { return new TextClassification.Builder().build(); }
  default TextClassification classifyText(CharSequence text, int start, int end, LocaleList locales) { return classifyText(new TextClassification.Request.Builder(text, start, end).setDefaultLocales(locales).build()); }
  default TextLinks generateLinks(TextLinks.Request request) { return new TextLinks.Builder(request.getText().toString()).build(); }
  default int getMaxGenerateLinksTextLength() { return Integer.MAX_VALUE; }
  default TextLanguage detectLanguage(TextLanguage.Request request) { return new TextLanguage.Builder().build(); }
  default ConversationActions suggestConversationActions(ConversationActions.Request request) { return new ConversationActions(Collections.emptyList(), null); }
  default void onSelectionEvent(SelectionEvent event) {} // reports to the classifier, which a classifier may ignore
  default void onTextClassifierEvent(TextClassifierEvent event) {}
  default void destroy() {}
  default boolean isDestroyed() { return false; }

  final class EntityConfig implements android.os.Parcelable {
    private List<String> hints = new ArrayList<>(), in = new ArrayList<>(), out = new ArrayList<>();
    private boolean own = true;
    private EntityConfig() {}
    private static List<String> list(Collection<String> c) { return c == null ? new ArrayList<>() : new ArrayList<>(c); }
    public static EntityConfig createWithHints(Collection<String> hints) { return new Builder().setHints(hints).build(); }
    public static EntityConfig create(Collection<String> hints, Collection<String> in, Collection<String> out) { return new Builder().setHints(hints).setIncludedTypes(in).setExcludedTypes(out).build(); }
    public static EntityConfig createWithExplicitEntityList(Collection<String> in) { return new Builder().setIncludedTypes(in).includeTypesFromTextClassifier(false).build(); }
    public Collection<String> resolveEntityListModifications(Collection<String> types) {
      Set<String> all = new LinkedHashSet<>();
      if (own) all.addAll(types);
      all.addAll(in);
      all.removeAll(out);
      return all;
    }
    public Collection<String> getHints() { return hints; }
    public boolean shouldIncludeTypesFromTextClassifier() { return own; }
    @Override public int describeContents() { return 0; }
    @Override public void writeToParcel(android.os.Parcel out, int flags) { throw new UnsupportedOperationException("EntityConfig.writeToParcel"); }
    public static final class Builder {
      private final EntityConfig made = new EntityConfig();
      public Builder setIncludedTypes(Collection<String> v) { made.in = list(v); return this; }
      public Builder setExcludedTypes(Collection<String> v) { made.out = list(v); return this; }
      public Builder includeTypesFromTextClassifier(boolean v) { made.own = v; return this; }
      public Builder setHints(Collection<String> v) { made.hints = list(v); return this; }
      public EntityConfig build() {
        EntityConfig c = new EntityConfig();
        c.hints = Collections.unmodifiableList(new ArrayList<>(made.hints));
        c.in = new ArrayList<>(made.in);
        c.out = new ArrayList<>(made.out);
        c.own = made.own;
        return c;
      }
    }
  }
}
