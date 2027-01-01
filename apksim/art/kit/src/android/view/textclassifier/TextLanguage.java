package android.view.textclassifier;

import android.icu.util.ULocale;

public final class TextLanguage implements android.os.Parcelable {
  private final String id;
  private final Scores<ULocale> kinds;
  private final android.os.Bundle extras;
  private TextLanguage(String id, Scores<ULocale> kinds, android.os.Bundle extras) { this.id = id; this.kinds = kinds; this.extras = extras; }
  public String getId() { return id; }
  public int getLocaleHypothesisCount() { return kinds.size(); }
  public ULocale getLocale(int i) { return kinds.get(i); }
  public float getConfidenceScore(ULocale v) { return kinds.score(v); }
  public android.os.Bundle getExtras() { return extras == null ? android.os.Bundle.EMPTY : new android.os.Bundle(extras); }
  @Override public int describeContents() { return 0; }
  @Override public void writeToParcel(android.os.Parcel out, int flags) { throw new UnsupportedOperationException("TextLanguage.writeToParcel"); }
  @Override public String toString() { return "TextLanguage {id=" + id + ", locales=" + kinds + ", bundle=" + extras + "}"; }
  public static final class Builder {
    private String id;
    private final Scores<ULocale> kinds = new Scores<>();
    private android.os.Bundle extras;
    public Builder putLocale(ULocale v, float score) { kinds.put(v, score); return this; }
    public Builder setId(String v) { id = v; return this; }
    public Builder setExtras(android.os.Bundle v) { extras = v; return this; }
    public TextLanguage build() { return new TextLanguage(id, kinds.copy(), extras); }
  }

  public static final class Request implements android.os.Parcelable {
    private CharSequence text;
    private android.os.Bundle extras;
    private Request() {}
    public CharSequence getText() { return text; }
    public String getCallingPackageName() { return null; } // filled in by a classifier service
    public android.os.Bundle getExtras() { return extras == null ? android.os.Bundle.EMPTY : new android.os.Bundle(extras); }
    @Override public int describeContents() { return 0; }
    @Override public void writeToParcel(android.os.Parcel out, int flags) { throw new UnsupportedOperationException("TextLanguage.Request.writeToParcel"); }
    public static final class Builder {
      private final Request r = new Request();
      public Builder(CharSequence text) {
        if (text == null) throw new NullPointerException();
        r.text = text;
      }
      public Builder setExtras(android.os.Bundle v) { r.extras = v; return this; }
      public Request build() { return r; }
    }
  }
}
