package android.view.textclassifier;

import android.text.Spannable;
import android.text.style.ClickableSpan;
import android.view.View;
import java.util.ArrayList;
import java.util.Collection;
import java.util.Collections;
import java.util.List;
import java.util.Map;
import java.util.function.Function;

public final class TextLinks implements android.os.Parcelable {
  public static final int APPLY_STRATEGY_IGNORE = 0, APPLY_STRATEGY_REPLACE = 1;
  public static final int STATUS_LINKS_APPLIED = 0, STATUS_NO_LINKS_FOUND = 1, STATUS_NO_LINKS_APPLIED = 2, STATUS_DIFFERENT_TEXT = 3, STATUS_UNSUPPORTED_CHARACTER = 4;
  private final String text;
  private final List<TextLink> links;
  private final android.os.Bundle extras;
  private TextLinks(String text, List<TextLink> links, android.os.Bundle extras) { this.text = text; this.links = Collections.unmodifiableList(links); this.extras = extras; }
  public CharSequence getText() { return text; }
  public Collection<TextLink> getLinks() { return links; }
  public android.os.Bundle getExtras() { return extras == null ? android.os.Bundle.EMPTY : new android.os.Bundle(extras); }
  @Override public int describeContents() { return 0; }
  @Override public void writeToParcel(android.os.Parcel out, int flags) { throw new UnsupportedOperationException("TextLinks.writeToParcel"); }
  @Override public String toString() { return "TextLinks{fullText=" + text + ", links=" + links + "}"; }
  public int apply(Spannable into, int strategy, Function<TextLink, TextLinkSpan> factory) {
    if (into == null) throw new NullPointerException();
    if (!into.toString().startsWith(text)) return STATUS_DIFFERENT_TEXT;
    if (links.isEmpty()) return STATUS_NO_LINKS_FOUND;
    int count = 0;
    for (TextLink l : links) {
      TextLinkSpan span = factory == null ? new TextLinkSpan(l) : factory.apply(l);
      if (span == null) continue;
      ClickableSpan[] there = into.getSpans(l.getStart(), l.getEnd(), ClickableSpan.class);
      if (there.length > 0) {
        if (strategy != APPLY_STRATEGY_REPLACE) continue;
        for (ClickableSpan s : there) into.removeSpan(s);
      }
      into.setSpan(span, l.getStart(), l.getEnd(), android.text.Spanned.SPAN_EXCLUSIVE_EXCLUSIVE);
      count++;
    }
    return count == 0 ? STATUS_NO_LINKS_APPLIED : STATUS_LINKS_APPLIED;
  }

  public static final class TextLink implements android.os.Parcelable {
    private final int start, end;
    private final Scores<String> kinds = new Scores<>();
    private final android.os.Bundle extras;
    private TextLink(int start, int end, Map<String, Float> scores, android.os.Bundle extras) {
      if (scores.isEmpty()) throw new IllegalArgumentException();
      if (start > end) throw new IllegalArgumentException();
      this.start = start;
      this.end = end;
      this.extras = extras;
      for (Map.Entry<String, Float> e : scores.entrySet()) kinds.put(e.getKey(), e.getValue());
    }
    public int getStart() { return start; }
    public int getEnd() { return end; }
    public int getEntityCount() { return kinds.size(); }
    public String getEntity(int i) { return kinds.get(i); }
    public float getConfidenceScore(String kind) { return kinds.score(kind); }
    public android.os.Bundle getExtras() { return extras == null ? android.os.Bundle.EMPTY : new android.os.Bundle(extras); }
    @Override public int describeContents() { return 0; }
    @Override public void writeToParcel(android.os.Parcel out, int flags) { throw new UnsupportedOperationException("TextLink.writeToParcel"); }
    @Override public String toString() { return "TextLink{start=" + start + ", end=" + end + ", entityScores=" + kinds + "}"; }
  }

  public static class TextLinkSpan extends ClickableSpan {
    private final TextLink link;
    public TextLinkSpan(TextLink link) { this.link = link; }
    public final TextLink getTextLink() { return link; }
    /** The floating bar with what can be done with the link: a device without a classifier has nothing for it. */
    @Override public void onClick(View v) {}
  }

  public static final class Builder {
    private final String text;
    private final List<TextLink> links = new ArrayList<>();
    private android.os.Bundle extras;
    public Builder(String text) { if (text == null) throw new NullPointerException(); this.text = text; }
    public Builder addLink(int start, int end, Map<String, Float> scores) { return addLink(start, end, scores, null); }
    public Builder addLink(int start, int end, Map<String, Float> scores, android.os.Bundle extras) { links.add(new TextLink(start, end, scores, extras)); return this; }
    public Builder clearTextLinks() { links.clear(); return this; }
    public Builder setExtras(android.os.Bundle v) { extras = v; return this; }
    public TextLinks build() { return new TextLinks(text, new ArrayList<>(links), extras); }
  }

  public static final class Request implements android.os.Parcelable {
    private CharSequence text;
    private android.os.LocaleList locales;
    private TextClassifier.EntityConfig config;
    private java.time.ZonedDateTime time;
    private android.os.Bundle extras;
    private Request() {}
    public CharSequence getText() { return text; }
    public android.os.LocaleList getDefaultLocales() { return locales; }
    public TextClassifier.EntityConfig getEntityConfig() { return config; }
    public java.time.ZonedDateTime getReferenceTime() { return time; }
    public String getCallingPackageName() { return null; } // filled in by a classifier service
    public android.os.Bundle getExtras() { return extras == null ? android.os.Bundle.EMPTY : new android.os.Bundle(extras); }
    @Override public int describeContents() { return 0; }
    @Override public void writeToParcel(android.os.Parcel out, int flags) { throw new UnsupportedOperationException("TextLinks.Request.writeToParcel"); }
    public static final class Builder {
      private final Request r = new Request();
      public Builder(CharSequence text) {
        if (text == null) throw new NullPointerException();
        r.text = text;
      }
      public Builder setDefaultLocales(android.os.LocaleList v) { r.locales = v; return this; }
      public Builder setEntityConfig(TextClassifier.EntityConfig v) { r.config = v; return this; }
      public Builder setReferenceTime(java.time.ZonedDateTime v) { r.time = v; return this; }
      public Builder setExtras(android.os.Bundle v) { r.extras = v; return this; }
      public Request build() { return r; }
    }
  }
}
