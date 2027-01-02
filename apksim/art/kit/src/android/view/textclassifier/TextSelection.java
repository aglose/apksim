package android.view.textclassifier;

public final class TextSelection implements android.os.Parcelable {
  private final int start, end;
  private final Scores<String> kinds;
  private final String id;
  private final TextClassification about;
  private final android.os.Bundle extras;
  private TextSelection(Builder b) { start = b.start; end = b.end; kinds = b.kinds.copy(); id = b.id; about = b.about; extras = b.extras; }
  public int getSelectionStartIndex() { return start; }
  public int getSelectionEndIndex() { return end; }
  public int getEntityCount() { return kinds.size(); }
  public String getEntity(int i) { return kinds.get(i); }
  public float getConfidenceScore(String kind) { return kinds.score(kind); }
  public String getId() { return id; }
  public TextClassification getTextClassification() { return about; }
  public android.os.Bundle getExtras() { return extras == null ? android.os.Bundle.EMPTY : new android.os.Bundle(extras); }
  @Override public int describeContents() { return 0; }
  @Override public void writeToParcel(android.os.Parcel out, int flags) { throw new UnsupportedOperationException("TextSelection.writeToParcel"); }
  @Override public String toString() { return "TextSelection {id=" + id + ", startIndex=" + start + ", endIndex=" + end + ", entities=" + kinds + "}"; }

  public static final class Builder {
    private final int start, end;
    private final Scores<String> kinds = new Scores<>();
    private String id;
    private TextClassification about;
    private android.os.Bundle extras;
    public Builder(int start, int end) {
      if (start < 0) throw new IllegalArgumentException();
      if (end <= start) throw new IllegalArgumentException();
      this.start = start;
      this.end = end;
    }
    public Builder setEntityType(String kind, float score) { kinds.put(kind, score); return this; }
    public Builder setId(String v) { id = v; return this; }
    public Builder setTextClassification(TextClassification v) { about = v; return this; }
    public Builder setExtras(android.os.Bundle v) { extras = v; return this; }
    public TextSelection build() { return new TextSelection(this); }
  }

  public static final class Request implements android.os.Parcelable {
    private CharSequence text;
    private int start, end;
    private android.os.LocaleList locales;
    private boolean classify;
    private android.os.Bundle extras;
    private Request() {}
    public CharSequence getText() { return text; }
    public int getStartIndex() { return start; }
    public int getEndIndex() { return end; }
    public android.os.LocaleList getDefaultLocales() { return locales; }
    public boolean shouldIncludeTextClassification() { return classify; }
    public String getCallingPackageName() { return null; } // filled in by a classifier service
    public android.os.Bundle getExtras() { return extras == null ? android.os.Bundle.EMPTY : new android.os.Bundle(extras); }
    @Override public int describeContents() { return 0; }
    @Override public void writeToParcel(android.os.Parcel out, int flags) { throw new UnsupportedOperationException("TextSelection.Request.writeToParcel"); }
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
      public Builder setIncludeTextClassification(boolean v) { r.classify = v; return this; }
      public Builder setExtras(android.os.Bundle v) { r.extras = v; return this; }
      public Request build() { return r; }
    }
  }
}
