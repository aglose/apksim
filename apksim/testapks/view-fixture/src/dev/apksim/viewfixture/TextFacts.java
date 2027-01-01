package dev.apksim.viewfixture;

import static dev.apksim.viewfixture.Facts.say;

import android.app.Activity;
import android.graphics.Typeface;
import android.text.*;
import android.text.method.*;
import android.text.style.*;
import android.util.TypedValue;
import android.view.Gravity;
import android.view.KeyEvent;
import android.view.View;
import android.view.inputmethod.*;
import android.widget.EditText;
import android.widget.TextView;
import java.util.ArrayList;
import java.util.List;

final class TextFacts {
  static final String LONG = "The quick brown fox jumps over the lazy dog, then rests beside a remarkably uncomplicated riverbank.";
  static TextView text(Activity c, CharSequence s, int width) {
    TextView t = new TextView(c);
    t.setText(s);
    size(t, width);
    return t;
  }
  static void size(View t, int width) {
    t.measure(width == 0 ? 0 : View.MeasureSpec.makeMeasureSpec(width, View.MeasureSpec.AT_MOST), 0);
    t.layout(0, 0, t.getMeasuredWidth(), t.getMeasuredHeight());
  }
  static String lines(Layout l) {
    StringBuilder s = new StringBuilder();
    for (int i = 0; i < l.getLineCount(); i++) s.append(l.getLineStart(i)).append('-').append(l.getLineEnd(i)).append('@').append(l.getLineTop(i)).append('/').append(l.getLineBaseline(i)).append('w').append(Math.round(l.getLineWidth(i))).append(l.getEllipsisCount(i) > 0 ? "e" + l.getEllipsisStart(i) + "+" + l.getEllipsisCount(i) : "").append(' ');
    return s + "h" + l.getHeight();
  }
  static void run(Activity c) {
    say("text.baseline.measured", () -> { // the box is the measured one, also before it is laid out again
      android.widget.TextView v = new android.widget.TextView(c);
      v.setGravity(android.view.Gravity.CENTER_VERTICAL);
      v.setText("Middle");
      int wide = android.view.View.MeasureSpec.makeMeasureSpec(200, android.view.View.MeasureSpec.EXACTLY);
      String out = "";
      for (int high : new int[] {100, 140, 80}) {
        v.measure(wide, android.view.View.MeasureSpec.makeMeasureSpec(high, android.view.View.MeasureSpec.EXACTLY));
        out += v.getBaseline() + "/" + v.getTotalPaddingTop() + " ";
        v.layout(0, 0, 200, high);
      }
      return out + v.getBaseline();
    });
    say("text.handles", () -> {
      android.widget.EditText field = new android.widget.EditText(c);
      StringBuilder sizes = new StringBuilder();
      for (android.graphics.drawable.Drawable handle : new android.graphics.drawable.Drawable[]{field.getTextSelectHandle(),
          field.getTextSelectHandleLeft(), field.getTextSelectHandleRight(), field.getTextCursorDrawable()}) {
        handle.mutate().setColorFilter(0xffff0000, android.graphics.PorterDuff.Mode.SRC_IN);
        sizes.append(handle.getIntrinsicWidth()).append('x').append(handle.getIntrinsicHeight()).append(' ');
      }
      sizes.append(field.getTextSelectHandle() == field.getTextSelectHandle());
      try { field.setTextSelectHandle(0); } catch (IllegalArgumentException e) { sizes.append(" refused"); }
      return sizes;
    });
    say("text.edits", () -> {
      StringBuilder log = new StringBuilder();
      class Told extends SpannableStringBuilder {
        @Override public SpannableStringBuilder replace(int from, int to, CharSequence by, int first, int last) {
          log.append(from).append(',').append(to).append(by).append(first).append(',').append(last).append(' ');
          return super.replace(from, to, by, first, last);
        }
      }
      Told t = new Told();
      t.append("abc").append('d').append("xyz", 1, 2).append("S", new Object(), 0);
      t.insert(1, "--").insert(0, "0123", 1, 3).delete(0, 1).replace(0, 1, "R");
      View field = new View(c) {
        @Override public InputConnection onCreateInputConnection(EditorInfo info) {
          return new BaseInputConnection(this, true) { @Override public Editable getEditable() { return t; } };
        }
      };
      Selection.setSelection(t, 2, 4);
      InputConnection in = field.onCreateInputConnection(new EditorInfo());
      in.commitText("typed", 1);
      in.setComposingText("co", 1);
      in.setComposingText("con", 1);
      in.deleteSurroundingText(1, 0);
      String s = t + " " + Selection.getSelectionStart(t);
      t.clear();
      return log + s + t;
    });
    say("dates", () -> {
      java.text.SimpleDateFormat f = new java.text.SimpleDateFormat("EEEEE|MMMMM|ccc|cccc|S|SSSSS|LLLL|EEE, d MMM yyyy 'at' HH:mm:ss|h a", java.util.Locale.US);
      f.setTimeZone(java.util.TimeZone.getTimeZone("UTC"));
      return f.format(new java.util.Date(1709210096789L)) + " " + f.toPattern().length() + " " + new java.text.SimpleDateFormat("c yyyy", java.util.Locale.US).parse("Tue 2024").getYear();
    });
    say("dates.best", () -> {
      StringBuilder o = new StringBuilder();
      for (String k : new String[] {"MMMMy", "EMMMd", "yMMMd", "MMMd", "yM", "Md", "hm", "Hm", "yMMMMEEEEd"}) o.append(android.text.format.DateFormat.getBestDateTimePattern(java.util.Locale.US, k)).append(" | ").append(android.text.format.DateFormat.getBestDateTimePattern(java.util.Locale.GERMANY, k)).append(" ; ");
      return o;
    });
    say("text.size", () -> { TextView t = text(c, "Hello", 0); return t.getMeasuredWidth() + "x" + t.getMeasuredHeight() + " " + t.getBaseline() + " " + t.getTextSize() + " " + t.getLineHeight() + " " + Integer.toHexString(t.getCurrentTextColor()); });
    say("text.wrap", () -> lines(text(c, LONG, 400).getLayout()));
    say("text.newlines", () -> lines(text(c, "a\n\nb\n", 400).getLayout()));
    say("text.empty", () -> { TextView t = text(c, "", 400); return t.getMeasuredWidth() + "x" + t.getMeasuredHeight() + " " + t.getLineCount(); });
    say("text.maxLines", () -> { TextView t = new TextView(c); t.setText(LONG); t.setMaxLines(2); size(t, 400); return t.getMeasuredHeight() + " " + t.getLineCount(); });
    for (TextUtils.TruncateAt at : new TextUtils.TruncateAt[] {TextUtils.TruncateAt.END, TextUtils.TruncateAt.START, TextUtils.TruncateAt.MIDDLE})
      say("text.ellipsize." + at, () -> { TextView t = new TextView(c); t.setText(LONG); t.setSingleLine(); t.setEllipsize(at); size(t, 400); return lines(t.getLayout()) + " " + t.getMeasuredWidth(); });
    say("text.ellipsizeLines", () -> { TextView t = new TextView(c); t.setText(LONG); t.setMaxLines(2); t.setEllipsize(TextUtils.TruncateAt.END); size(t, 400); return lines(t.getLayout()) + " " + t.getMeasuredHeight(); });
    say("text.spacing", () -> { TextView t = new TextView(c); t.setText(LONG); t.setLineSpacing(6, 1.5f); t.setLetterSpacing(.1f); size(t, 400); return lines(t.getLayout()); });
    say("text.noPadding", () -> { TextView t = new TextView(c); t.setText("Ag"); t.setIncludeFontPadding(false); size(t, 0); return t.getMeasuredHeight() + " " + t.getBaseline(); });
    say("text.minMax", () -> { TextView t = new TextView(c); t.setText("x"); t.setMinEms(4); t.setMinLines(3); size(t, 0); String s = t.getMeasuredWidth() + "x" + t.getMeasuredHeight(); t.setMaxWidth(30); t.setMaxHeight(20); size(t, 0); return s + " " + t.getMeasuredWidth() + "x" + t.getMeasuredHeight(); });
    say("text.style", () -> { TextView t = new TextView(c); t.setTextAppearance(R.style.Words); t.setText("Mixed"); size(t, 0); return t.getTextSize() + " " + t.getTypeface().getStyle() + " " + t.isAllCaps() + " " + t.getTransformationMethod().getTransformation("Mixed", t) + " " + t.getMeasuredWidth() + " " + Integer.toHexString(t.getCurrentTextColor()); });
    say("text.fonts", () -> { StringBuilder s = new StringBuilder(); for (String f : new String[] {"sans-serif", "sans-serif-medium", "sans-serif-light", "sans-serif-condensed", "serif", "monospace"}) { TextView t = new TextView(c); t.setTypeface(Typeface.create(f, Typeface.NORMAL)); t.setText("Quick brown"); size(t, 0); s.append(t.getMeasuredWidth()).append('x').append(t.getMeasuredHeight()).append(' '); } return s; });
    say("text.auto", () -> { TextView t = new TextView(c); t.setAutoSizeTextTypeUniformWithConfiguration(8, 60, 2, TypedValue.COMPLEX_UNIT_SP); t.setText("Automatic size"); t.measure(View.MeasureSpec.makeMeasureSpec(300, View.MeasureSpec.EXACTLY), View.MeasureSpec.makeMeasureSpec(100, View.MeasureSpec.EXACTLY)); t.layout(0, 0, 300, 100); return t.getTextSize() + " " + t.getAutoSizeMinTextSize() + " " + t.getAutoSizeTextAvailableSizes().length; });
    say("text.spans", () -> {
      SpannableStringBuilder b = new SpannableStringBuilder("Big small link");
      b.setSpan(new RelativeSizeSpan(2), 0, 3, 0); b.setSpan(new AbsoluteSizeSpan(8, true), 4, 9, 0); b.setSpan(new StyleSpan(Typeface.BOLD), 10, 14, 0); b.setSpan(new URLSpan("http://x.test"), 10, 14, 0);
      TextView t = text(c, b, 0);
      return t.getMeasuredWidth() + "x" + t.getMeasuredHeight() + " " + t.getUrls().length + " " + t.getText().getClass().getSimpleName();
    });
    say("text.margins", () -> { SpannableString b = new SpannableString("one two three four five six\nseven eight nine"); b.setSpan(new LeadingMarginSpan.Standard(40, 10), 0, 27, 0); b.setSpan(new BulletSpan(12), 27, b.length(), 0); b.setSpan(new AlignmentSpan.Standard(Layout.Alignment.ALIGN_OPPOSITE), 27, b.length(), 0); TextView t = text(c, b, 200); Layout l = t.getLayout(); return lines(l) + " " + l.getLineLeft(0) + l.getParagraphAlignment(0) + l.getAlignment() + l.getWidth() + "/" + l.getLineMax(0) + "/" + l.getParagraphDirection(0) + " " + l.getParagraphLeft(1) + " " + Math.round(l.getLineLeft(l.getLineCount() - 1)); });
    say("text.image", () -> { SpannableString b = new SpannableString("a * b"); android.graphics.drawable.Drawable d = c.getDrawable(R.drawable.box); d.setBounds(0, 0, 40, 70); b.setSpan(new ImageSpan(d), 2, 3, 0); TextView t = text(c, b, 0); return t.getMeasuredWidth() + "x" + t.getMeasuredHeight() + " " + t.getBaseline(); });
    say("text.offsets", () -> { TextView t = text(c, LONG, 400); Layout l = t.getLayout(); return t.getOffsetForPosition(100, 30) + " " + l.getOffsetForHorizontal(1, 60) + " " + Math.round(l.getPrimaryHorizontal(10)) + " " + l.getLineForVertical(60) + " " + l.getLineForOffset(50); });
    say("text.gravity", () -> { TextView t = new TextView(c); t.setText("a\nlonger"); t.setGravity(Gravity.END | Gravity.BOTTOM); t.measure(View.MeasureSpec.makeMeasureSpec(300, View.MeasureSpec.EXACTLY), View.MeasureSpec.makeMeasureSpec(200, View.MeasureSpec.EXACTLY)); t.layout(0, 0, 300, 200); return t.getExtendedPaddingTop() + " " + t.getTotalPaddingTop() + " " + Math.round(t.getLayout().getLineLeft(0)) + " " + t.getLayout().getAlignment(); });
    say("text.html", () -> { Spanned s = Html.fromHtml("<p>One <b>two</b></p><ul><li>three</li></ul><a href='u'>four</a>", 0); return s + "|" + s.getSpans(0, s.length(), Object.class).length; });
    say("text.advances", () -> {
      StringBuilder s = new StringBuilder();
      for (int style = 0; style < 4; style++) for (float size : new float[] {17, 24, 28, 32, 38}) { TextPaint p = new TextPaint(android.graphics.Paint.ANTI_ALIAS_FLAG); p.setTypeface(Typeface.create(Typeface.DEFAULT, style)); p.setTextSize(size); s.append(String.format("%.3f ", p.measureText("Plain check"))); }
      return s;
    });
    say("text.advances.each", () -> { TextPaint p = new TextPaint(android.graphics.Paint.ANTI_ALIAS_FLAG); p.setTextSize(28); float[] w = new float[LONG.length()]; p.getTextWidths(LONG, w); StringBuilder s = new StringBuilder(); for (float f : w) s.append(String.format("%.2f ", f)); return s; });
    say("text.linkify", () -> { SpannableString s = new SpannableString("see www.example.com or a@b.co"); android.text.util.Linkify.addLinks(s, android.text.util.Linkify.WEB_URLS | android.text.util.Linkify.EMAIL_ADDRESSES); StringBuilder o = new StringBuilder(); for (URLSpan u : s.getSpans(0, s.length(), URLSpan.class)) o.append(u.getURL()).append(' '); return o; });
    say("utils", () -> TextUtils.ellipsize(LONG, new TextPaint(), 100, TextUtils.TruncateAt.END) + " " + TextUtils.join("-", new String[] {"a", "b"}) + " " + TextUtils.getTrimmedLength("  a ") + " " + TextUtils.htmlEncode("<&>") + " " + TextUtils.expandTemplate("^1 and ^2", "x", "y") + " " + TextUtils.getCapsMode("Hi. there", 4, TextUtils.CAP_MODE_SENTENCES));

    say("watch", () -> {
      EditText e = new EditText(c);
      List<String> log = new ArrayList<>();
      e.addTextChangedListener(new TextWatcher() {
        @Override public void beforeTextChanged(CharSequence s, int a, int n, int m) { log.add("b" + a + n + m); }
        @Override public void onTextChanged(CharSequence s, int a, int n, int m) { log.add("o" + s + a + n + m); }
        @Override public void afterTextChanged(Editable s) { log.add("a" + s); }
      });
      e.setText("ab"); e.append("c"); e.getText().delete(0, 1);
      return log;
    });
    say("filters", () -> { EditText e = new EditText(c); e.setFilters(new InputFilter[] {new InputFilter.AllCaps(), new InputFilter.LengthFilter(4)}); e.setText("abcdef"); e.setSelection(2); e.getText().insert(2, "zz"); return e.getText() + " " + e.getSelectionStart(); });
    say("connection", () -> {
      EditText e = new EditText(c);
      e.setInputType(InputType.TYPE_CLASS_TEXT | InputType.TYPE_TEXT_FLAG_CAP_WORDS);
      e.setImeOptions(EditorInfo.IME_ACTION_SEARCH);
      EditorInfo info = new EditorInfo();
      InputConnection ic = e.onCreateInputConnection(info);
      List<String> log = new ArrayList<>();
      ic.commitText("Hello", 1); log.add(e.getText() + "" + e.getSelectionStart());
      ic.setComposingText(" wor", 1); log.add(e.getText() + "" + BaseInputConnection.getComposingSpanStart(e.getText()) + "-" + BaseInputConnection.getComposingSpanEnd(e.getText()));
      ic.setComposingText(" world", 1); ic.finishComposingText(); log.add(e.getText() + "" + BaseInputConnection.getComposingSpanStart(e.getText()));
      ic.deleteSurroundingText(2, 0); log.add("" + e.getText());
      ic.setSelection(1, 3); log.add(ic.getSelectedText(0) + " " + ic.getTextBeforeCursor(5, 0) + " " + ic.getTextAfterCursor(3, 0));
      ic.commitText("--", -1); log.add(e.getText() + "" + e.getSelectionStart());
      ExtractedText x = ic.getExtractedText(new ExtractedTextRequest(), 0); log.add(x.text + "" + x.selectionStart + x.partialStartOffset);
      return log + " " + Integer.toHexString(info.inputType & 0xfffff) + " " + Integer.toHexString(info.imeOptions) + " " + info.initialSelStart + " " + info.initialCapsMode + " " + info.fieldId;
    });
    say("keys", () -> {
      EditText e = new EditText(c);
      e.setText("ab cd"); e.setSelection(5);
      int[] keys = {KeyEvent.KEYCODE_DEL, KeyEvent.KEYCODE_DPAD_LEFT, KeyEvent.KEYCODE_X, KeyEvent.KEYCODE_MOVE_HOME, KeyEvent.KEYCODE_FORWARD_DEL, KeyEvent.KEYCODE_SPACE};
      size(e, 300);
      StringBuilder s = new StringBuilder();
      for (int k : keys) { boolean d = e.onKeyDown(k, new KeyEvent(0, k)); e.onKeyUp(k, new KeyEvent(1, k)); s.append(d).append(e.getText()).append(e.getSelectionStart()).append(' '); }
      return s;
    });
    say("phoneInput", () -> { EditText e = new EditText(c); e.setInputType(InputType.TYPE_CLASS_NUMBER | InputType.TYPE_NUMBER_FLAG_DECIMAL); e.setText("12.5"); e.getText().insert(4, "a.6"); return e.getText() + " " + e.getKeyListener().getClass().getSimpleName() + " " + Integer.toHexString(e.getInputType()); });
    say("singleLine", () -> { EditText e = new EditText(c); e.setSingleLine(true); e.setText("a\nb"); size(e, 0); return e.getLineCount() + " " + e.getMaxLines() + " " + e.getTransformationMethod().getClass().getSimpleName() + " " + e.getMeasuredHeight(); });
    say("error", () -> { EditText e = new EditText(c); ((Main) c).root.addView(e); e.setError("bad"); size(e, 0); ((Main) c).root.removeView(e); return e.getError() + " " + (e.getCompoundDrawables()[2] != null); });
  }
}
