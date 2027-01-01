package android.icu.text;

import android.icu.util.ULocale;
import java.text.CharacterIterator;
import java.util.Locale;

/** Where words, lines, sentences and characters end. */
public class BreakIterator implements Cloneable {
  public static final int DONE = -1;
  public static final int KIND_CHARACTER = 0;
  public static final int KIND_LINE = 2;
  public static final int KIND_SENTENCE = 3;
  public static final int KIND_TITLE = 4;
  public static final int KIND_WORD = 1;
  public static final int WORD_IDEO = 400;
  public static final int WORD_IDEO_LIMIT = 500;
  public static final int WORD_KANA = 300;
  public static final int WORD_KANA_LIMIT = 400;
  public static final int WORD_LETTER = 200;
  public static final int WORD_LETTER_LIMIT = 300;
  public static final int WORD_NONE = 0;
  public static final int WORD_NONE_LIMIT = 100;
  public static final int WORD_NUMBER = 100;
  public static final int WORD_NUMBER_LIMIT = 200;

  private java.text.BreakIterator plain;
  private final int kind;
  protected BreakIterator() { this(java.text.BreakIterator.getWordInstance(), KIND_WORD); }
  private BreakIterator(java.text.BreakIterator plain, int kind) { this.plain = plain; this.kind = kind; }
  public static BreakIterator getWordInstance() { return getWordInstance(Locale.getDefault()); }
  public static BreakIterator getWordInstance(ULocale where) { return getWordInstance(where.toLocale()); }
  public static BreakIterator getWordInstance(Locale where) { return new BreakIterator(java.text.BreakIterator.getWordInstance(where), KIND_WORD); }
  public static BreakIterator getLineInstance() { return getLineInstance(Locale.getDefault()); }
  public static BreakIterator getLineInstance(ULocale where) { return getLineInstance(where.toLocale()); }
  public static BreakIterator getLineInstance(Locale where) { return new BreakIterator(java.text.BreakIterator.getLineInstance(where), KIND_LINE); }
  public static BreakIterator getSentenceInstance() { return getSentenceInstance(Locale.getDefault()); }
  public static BreakIterator getSentenceInstance(ULocale where) { return getSentenceInstance(where.toLocale()); }
  public static BreakIterator getSentenceInstance(Locale where) { return new BreakIterator(java.text.BreakIterator.getSentenceInstance(where), KIND_SENTENCE); }
  public static BreakIterator getCharacterInstance() { return getCharacterInstance(Locale.getDefault()); }
  public static BreakIterator getCharacterInstance(ULocale where) { return getCharacterInstance(where.toLocale()); }
  public static BreakIterator getCharacterInstance(Locale where) { return new BreakIterator(java.text.BreakIterator.getCharacterInstance(where), KIND_CHARACTER); }
  public int first() { return plain.first(); }
  public int last() { return plain.last(); }
  public int next() { return plain.next(); }
  public int next(int n) { return plain.next(n); }
  public int previous() { return plain.previous(); }
  public int current() { return plain.current(); }
  public int following(int offset) { return plain.following(offset); }
  public int preceding(int offset) { return plain.preceding(offset); }
  public boolean isBoundary(int offset) { return plain.isBoundary(offset); }
  public CharacterIterator getText() { return plain.getText(); }
  public void setText(String text) { plain.setText(text); }
  public void setText(CharSequence text) { plain.setText(text.toString()); }
  public void setText(CharacterIterator text) { plain.setText(text); }

  /** What stands before the current boundary. */
  public int getRuleStatus() {
    if (kind != KIND_WORD) return 0;
    java.text.BreakIterator back = (java.text.BreakIterator) plain.clone();
    int end = plain.current(), start = back.preceding(Math.max(1, end)), status = WORD_NONE;
    CharacterIterator text = (CharacterIterator) plain.getText().clone();
    if (end == 0) return WORD_NONE;
    for (int i = Math.max(0, start); i < end; i++) {
      char c = text.setIndex(i);
      Character.UnicodeScript script = Character.UnicodeScript.of(c);
      if (script == Character.UnicodeScript.HAN || script == Character.UnicodeScript.HIRAGANA || script == Character.UnicodeScript.KATAKANA) return script == Character.UnicodeScript.HAN ? WORD_IDEO : WORD_KANA;
      if (Character.isLetter(c) || Character.isSurrogate(c) && Character.isLetter(Character.toCodePoint(c, text.next()))) return WORD_LETTER;
      if (Character.isDigit(c)) status = WORD_NUMBER;
    }
    return status;
  }
  @Override public Object clone() { return new BreakIterator((java.text.BreakIterator) plain.clone(), kind); }
}
