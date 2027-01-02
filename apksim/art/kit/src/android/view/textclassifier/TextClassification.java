package android.view.textclassifier;

import android.app.RemoteAction;
import android.content.Intent;
import android.graphics.drawable.Drawable;
import android.view.View;
import java.util.ArrayList;
import java.util.Collections;
import java.util.List;

public final class TextClassification implements android.os.Parcelable {
  private String text, id;
  private Scores<String> kinds = new Scores<>();
  private List<RemoteAction> actions = new ArrayList<>();
  private Drawable icon;
  private CharSequence label;
  private Intent intent;
  private View.OnClickListener click;
  private android.os.Bundle extras;
  private TextClassification() {}
  public String getText() { return text; }
  public int getEntityCount() { return kinds.size(); }
  public String getEntity(int i) { return kinds.get(i); }
  public float getConfidenceScore(String kind) { return kinds.score(kind); }
  public List<RemoteAction> getActions() { return actions; }
  @Deprecated public Drawable getIcon() { return icon; }
  @Deprecated public CharSequence getLabel() { return label; }
  @Deprecated public Intent getIntent() { return intent; }
  public View.OnClickListener getOnClickListener() { return click; }
  public String getId() { return id; }
  public android.os.Bundle getExtras() { return extras == null ? android.os.Bundle.EMPTY : new android.os.Bundle(extras); }
  @Override public int describeContents() { return 0; }
  @Override public void writeToParcel(android.os.Parcel out, int flags) { throw new UnsupportedOperationException("TextClassification.writeToParcel"); }
  @Override public String toString() { return "TextClassification {text=" + text + ", entities=" + kinds + ", actions=" + actions + ", id=" + id + ", extras=" + extras + "}"; }

  public static final class Builder {
    private final TextClassification t = new TextClassification();
    public Builder setText(String v) { t.text = v; return this; }
    public Builder setEntityType(String kind, float score) { t.kinds.put(kind, score); return this; }
    public Builder addAction(RemoteAction v) { t.actions.add(v); return this; }
    @Deprecated public Builder setIcon(Drawable v) { t.icon = v; return this; }
    @Deprecated public Builder setLabel(String v) { t.label = v; return this; }
    @Deprecated public Builder setIntent(Intent v) { t.intent = v; return this; }
    @Deprecated public Builder setOnClickListener(View.OnClickListener v) { t.click = v; return this; }
    public Builder setId(String v) { t.id = v; return this; }
    public Builder setExtras(android.os.Bundle v) { t.extras = v; return this; }
    public TextClassification build() {
      TextClassification c = new TextClassification();
      c.text = t.text;
      c.kinds = t.kinds.copy();
      c.actions = Collections.unmodifiableList(new ArrayList<>(t.actions));
      c.icon = t.icon;
      c.label = t.label;
      c.intent = t.intent;
      c.click = t.click;
      c.id = t.id;
      c.extras = t.extras;
      return c;
    }
  }

  public static final class Request implements android.os.Parcelable {
    private CharSequence text;
    private int start, end;
    private android.os.LocaleList locales;
    private java.time.ZonedDateTime time;
    private android.os.Bundle extras;
    private Request() {}
    public CharSequence getText() { return text; }
    public int getStartIndex() { return start; }
    public int getEndIndex() { return end; }
    public android.os.LocaleList getDefaultLocales() { return locales; }
    public java.time.ZonedDateTime getReferenceTime() { return time; }
    public String getCallingPackageName() { return null; } // filled in by a classifier service
    public android.os.Bundle getExtras() { return extras == null ? android.os.Bundle.EMPTY : new android.os.Bundle(extras); }
    @Override public int describeContents() { return 0; }
    @Override public void writeToParcel(android.os.Parcel out, int flags) { throw new UnsupportedOperationException("TextClassification.Request.writeToParcel"); }
    public static final class Builder {
      private final Request r = new Request();
      public Builder(CharSequence text, int start, int end) {
        if (text == null) throw new NullPointerException();
        if (start < 0 || end > text.length() || start >= end) throw new IllegalArgumentException("Invalid range " + start + ".." + end + " of " + text.length());
        r.text = text;
        r.start = start;
        r.end = end;
      }
      public Builder setDefaultLocales(android.os.LocaleList v) { r.locales = v; return this; }
      public Builder setReferenceTime(java.time.ZonedDateTime v) { r.time = v; return this; }
      public Builder setExtras(android.os.Bundle v) { r.extras = v; return this; }
      public Request build() { return r; }
    }
  }
}
