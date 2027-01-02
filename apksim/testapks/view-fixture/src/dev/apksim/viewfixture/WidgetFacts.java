package dev.apksim.viewfixture;

import static dev.apksim.viewfixture.Facts.say;

import android.app.Activity;
import android.os.Parcelable;
import android.util.SparseArray;
import android.view.LayoutInflater;
import android.view.View;
import android.view.ViewGroup;
import android.view.accessibility.AccessibilityNodeInfo;
import android.widget.*;
import java.util.ArrayList;
import java.util.List;

final class WidgetFacts {
  static void run(Activity c) {
    View all = LayoutInflater.from(c).inflate(R.layout.widgets, new FrameLayout(c), false);
    say("check", () -> {
      CheckBox b = all.findViewById(R.id.w_check);
      List<String> log = new ArrayList<>();
      b.setOnCheckedChangeListener((v, on) -> log.add("" + on));
      b.toggle(); b.performClick(); b.setChecked(true);
      return b.isChecked() + " " + log + " " + b.isClickable() + " " + b.getCompoundPaddingLeft() + " " + b.getMinimumHeight();
    });
    // Attributes that only a few views name.
    View named = LayoutInflater.from(c).inflate(R.layout.named, new FrameLayout(c), false);
    say("named.view", () -> {
      View v = named.findViewById(R.id.n_view);
      return Integer.toHexString(v.getOutlineSpotShadowColor()) + " " + Integer.toHexString(v.getOutlineAmbientShadowColor()) + " " + v.isScrollbarFadingEnabled() + " " + v.getScrollBarFadeDuration()
          + " " + v.getScrollBarDefaultDelayBeforeFade() + " " + (v.getVerticalScrollbarThumbDrawable() != null) + " " + (v.getVerticalScrollbarTrackDrawable() != null) + " " + v.getVerticalScrollbarPosition()
          + " " + v.isHapticFeedbackEnabled() + v.isSoundEffectsEnabled() + v.isFocusedByDefault() + v.getFilterTouchesWhenObscured() + v.isForceDarkAllowed() + v.getImportantForAutofill()
          + v.getImportantForContentCapture() + v.getDefaultFocusHighlightEnabled() + v.isPreferKeepClear() + " " + (v.getAccessibilityTraversalBefore() == R.id.n_text) + (v.getAccessibilityTraversalAfter() == R.id.n_seek)
          + (v.getNextClusterForwardId() == R.id.n_text);
    });
    say("named.text", () -> {
      android.widget.TextView t = named.findViewById(R.id.n_text);
      return t.getFirstBaselineToTopHeight() + " " + t.getLastBaselineToBottomHeight() + " " + t.getMarqueeRepeatLimit() + " " + t.getTextScaleX() + " " + t.getTextLocales().toLanguageTags()
          + " " + t.isElegantTextHeight() + t.isFallbackLineSpacing() + " " + t.getLineBreakWordStyle();
    });
    say("named.modes", () -> {
      SeekBar s = named.findViewById(R.id.n_seek);
      Switch w = named.findViewById(R.id.n_switch);
      return s.getProgressTintMode() + " " + s.getThumbTintMode() + " " + s.getProgressBackgroundTintMode() + " " + s.getSecondaryProgressTintMode() + " " + s.getIndeterminateTintMode() + " " + s.getTickMarkTintMode()
          + " " + w.getThumbTintMode() + " " + w.getTrackTintMode();
    });
    say("named.switch", () -> {
      Switch a = named.findViewById(R.id.n_switch), b = new Switch(c);
      b.setShowText(true); b.setTextOn("ON"); b.setTextOff("OFF");
      a.measure(0, 0); b.measure(0, 0);
      int big = a.getMeasuredWidth();
      a.setSwitchTextAppearance(c, R.style.Named);
      return (big > b.getMeasuredWidth() * 1.3) + " " + (a.getMeasuredHeight() == b.getMeasuredHeight());
    });
    say("named.bar", () -> { android.widget.Toolbar t = named.findViewById(R.id.n_bar); 
      String before = t.getCollapseContentDescription() + " " + (t.getCollapseIcon() != null) + " " + t.getLogoDescription();
      t.setCollapseContentDescription("close");
      return before + " " + t.getCollapseContentDescription() + " " + (t.getCollapseIcon() != null);
    });
    say("badge", () -> {
      android.widget.QuickContactBadge b = named.findViewById(R.id.n_badge);
      String out = b.isEnabled() + " " + b.isClickable();
      b.assignContactFromPhone("555", true);
      out += " " + b.isEnabled();
      b.assignContactUri(null);
      b.setImageToDefault();
      return out + " " + b.isEnabled() + " " + b.getDrawable().getIntrinsicWidth();
    });
    // What a delegate hears without any accessibility service.
    say("delegate.told", () -> {
      List<Integer> told = new ArrayList<>();
      EditText e = new EditText(c);
      e.setText("some text");
      new android.widget.FrameLayout(c).addView(e);
      e.setAccessibilityDelegate(new View.AccessibilityDelegate() {
        @Override public void sendAccessibilityEvent(View v, int type) { told.add(type); super.sendAccessibilityEvent(v, type); }
      });
      e.setSelection(2, 5);
      e.performClick();
      e.performLongClick();
      e.setSelected(true);
      return told;
    });
    say("group", () -> {
      RadioGroup g = all.findViewById(R.id.w_group);
      List<String> log = new ArrayList<>();
      g.setOnCheckedChangeListener((v, id) -> log.add(id == -1 ? "none" : c.getResources().getResourceEntryName(id)));
      boolean two = g.getCheckedRadioButtonId() == R.id.w_r2;
      ((RadioButton) g.getChildAt(0)).performClick();
      g.clearCheck();
      return two + " " + log + " " + g.getCheckedRadioButtonId();
    });
    say("toggle", () -> { ToggleButton t = all.findViewById(R.id.w_toggle); String s = "" + t.getText(); t.setChecked(true); return s + t.getText(); });
    say("switch", () -> { Switch s = all.findViewById(R.id.w_switch); return s.isChecked() + " " + s.getSwitchMinWidth() + " " + s.getThumbTextPadding() + " " + s.getShowText() + " " + s.getCompoundPaddingRight(); });
    say("edit", () -> {
      EditText e = all.findViewById(R.id.w_edit);
      e.setText("a long text here");
      e.setSelection(2, 5);
      e.append("!");
      e.getText().replace(0, 1, "XY");
      return e.getText() + " " + e.getSelectionStart() + "-" + e.getSelectionEnd() + " " + Integer.toHexString(e.getInputType()) + " " + e.getHint() + " " + e.getImeOptions() + " " + e.getMaxLines() + " " + e.isFocusable() + " " + e.getFilters().length;
    });
    say("secret", () -> { EditText e = all.findViewById(R.id.w_secret); return e.getText() + " " + e.getLayout() + " " + e.getTransformationMethod().getTransformation("abc", e) + " " + e.getTypeface().equals(android.graphics.Typeface.DEFAULT); });
    say("seek", () -> {
      SeekBar s = all.findViewById(R.id.w_seek);
      List<String> log = new ArrayList<>();
      s.setOnSeekBarChangeListener(new SeekBar.OnSeekBarChangeListener() {
        @Override public void onProgressChanged(SeekBar b, int p, boolean user) { log.add(p + "" + user); }
        @Override public void onStartTrackingTouch(SeekBar b) { log.add("start"); }
        @Override public void onStopTrackingTouch(SeekBar b) { log.add("stop"); }
      });
      s.setProgress(40); s.setProgress(-2); s.setMin(3); s.incrementProgressBy(4);
      return log + " " + s.getProgress() + " " + s.getMax() + " " + s.getMin() + " " + s.getKeyProgressIncrement() + " " + s.getThumbOffset();
    });
    say("bar", () -> { ProgressBar b = all.findViewById(R.id.w_bar); b.incrementProgressBy(100); return b.getProgress() + " " + b.getSecondaryProgress() + " " + b.isIndeterminate() + " " + ((ProgressBar) all.findViewById(R.id.w_spin)).isIndeterminate(); });
    say("rating", () -> { RatingBar b = all.findViewById(R.id.w_rating); b.setRating(3.3f); return b.getRating() + " " + b.getStepSize() + " " + b.getNumStars() + " " + b.getMax() + " " + b.getProgress(); });
    say("spinner", () -> { Spinner s = all.findViewById(R.id.w_spinner); s.setSelection(2); return s.getCount() + " " + s.getSelectedItem() + " " + s.getSelectedItemPosition() + " " + s.getPrompt(); });
    say("image", () -> { ImageView i = all.findViewById(R.id.w_fit); return i.getScaleType() + " " + i.getAdjustViewBounds() + " " + i.getDrawable().getIntrinsicWidth() + " " + i.getMaxWidth() + " " + i.getImageAlpha() + " " + i.getBaseline(); });
    say("compound", () -> { ((Main) c).root.addView(all); TextView t = all.findViewById(R.id.w_icons); TextFacts.size(all, 800); ((Main) c).root.removeView(all); return t.getCompoundPaddingLeft() + " " + t.getCompoundPaddingRight() + " " + (t.getCompoundDrawables()[0] != null) + " " + (t.getCompoundDrawablesRelative()[2] != null) + " " + t.getCompoundDrawablePadding(); });
    say("adapter", () -> {
      ArrayAdapter<String> a = new ArrayAdapter<>(c, android.R.layout.simple_list_item_1, new ArrayList<>(java.util.Arrays.asList("b", "a", "ab")));
      a.sort(null);
      a.add("z"); a.remove("b"); a.insert("q", 0);
      TextView v = (TextView) a.getView(1, null, new ListView(c));
      return a.getCount() + " " + a.getItem(0) + " " + v.getText() + " " + a.getPosition("z") + " " + v.getMinHeight() + " " + v.getPaddingStart() + " " + v.getTextSize();
    });
    say("list", () -> {
      ListView l = new ListView(c);
      l.setAdapter(new ArrayAdapter<>(c, android.R.layout.simple_list_item_1, new String[] {"one", "two", "three", "four", "five", "six"}));
      l.addHeaderView(new TextView(c));
      l.measure(View.MeasureSpec.makeMeasureSpec(500, View.MeasureSpec.EXACTLY), View.MeasureSpec.makeMeasureSpec(300, View.MeasureSpec.EXACTLY));
      l.layout(0, 0, 500, 300);
      List<String> log = new ArrayList<>();
      l.setOnItemClickListener((p, v, at, id) -> log.add(at + ":" + id + ":" + p.getItemAtPosition(at)));
      l.performItemClick(l.getChildAt(1), 1, l.getItemIdAtPosition(1));
      return l.getChildCount() + " " + l.getFirstVisiblePosition() + "-" + l.getLastVisiblePosition() + " " + l.getCount() + " " + l.getHeaderViewsCount() + " " + l.getDividerHeight() + " " + log + " " + l.getChildAt(2).getTop();
    });
    say("listWrap", () -> {
      ListView l = new ListView(c);
      l.setAdapter(new ArrayAdapter<>(c, android.R.layout.simple_list_item_1, new String[] {"one", "two", "three"}));
      l.measure(View.MeasureSpec.makeMeasureSpec(500, View.MeasureSpec.AT_MOST), View.MeasureSpec.makeMeasureSpec(1000, View.MeasureSpec.AT_MOST));
      int most = l.getMeasuredHeight();
      l.measure(View.MeasureSpec.makeMeasureSpec(500, View.MeasureSpec.EXACTLY), 0);
      return l.getMeasuredWidth() + " " + most + " " + l.getMeasuredHeight();
    });
    say("gridView", () -> {
      GridView g = new GridView(c);
      g.setNumColumns(GridView.AUTO_FIT); g.setColumnWidth(120); g.setStretchMode(GridView.STRETCH_COLUMN_WIDTH); g.setVerticalSpacing(7); g.setHorizontalSpacing(9);
      g.setAdapter(new ArrayAdapter<>(c, android.R.layout.simple_list_item_1, new String[] {"1", "2", "3", "4", "5"}));
      g.measure(View.MeasureSpec.makeMeasureSpec(400, View.MeasureSpec.EXACTLY), View.MeasureSpec.makeMeasureSpec(900, View.MeasureSpec.AT_MOST));
      g.layout(0, 0, 400, g.getMeasuredHeight());
      return g.getNumColumns() + " " + g.getMeasuredHeight() + " " + Facts.box(g.getChildAt(4)) + " " + g.getColumnWidth();
    });
    say("saved", () -> {
      View a = LayoutInflater.from(c).inflate(R.layout.widgets, new FrameLayout(c), false), b = LayoutInflater.from(c).inflate(R.layout.widgets, new FrameLayout(c), false);
      ((CheckBox) a.findViewById(R.id.w_check)).setChecked(false);
      EditText e = a.findViewById(R.id.w_edit);
      e.setText("kept"); e.setSelection(1, 3);
      ((SeekBar) a.findViewById(R.id.w_seek)).setProgress(9);
      ((Spinner) a.findViewById(R.id.w_spinner)).setSelection(1);
      ((RatingBar) a.findViewById(R.id.w_rating)).setRating(1);
      SparseArray<Parcelable> s = new SparseArray<>();
      a.saveHierarchyState(s);
      b.restoreHierarchyState(s);
      EditText f = b.findViewById(R.id.w_edit);
      return ((CheckBox) b.findViewById(R.id.w_check)).isChecked() + " " + f.getText() + " " + f.getSelectionStart() + "-" + f.getSelectionEnd() + " " + ((SeekBar) b.findViewById(R.id.w_seek)).getProgress() + " " + ((Spinner) b.findViewById(R.id.w_spinner)).getSelectedItemPosition() + " " + ((RatingBar) b.findViewById(R.id.w_rating)).getRating() + " " + (s.get(R.id.w_button) == null);
    });
    more(c, all);
  }

  /** What a screen reader hears of views on the screen. */
  static void nodes(Main c) {
    View all = c.child(R.layout.widgets);
    for (int id : new int[] {R.id.w_button, R.id.w_check, R.id.w_edit, R.id.w_secret, R.id.w_seek, R.id.w_bar, R.id.w_image, R.id.w_switch, R.id.w_r1, R.id.w_group, R.id.w_spinner, R.id.w_fit, R.id.w_toggle})
      say("node." + c.getResources().getResourceEntryName(id), () -> {
        AccessibilityNodeInfo n = AccessibilityNodeInfo.obtain();
        View v = all.findViewById(id);
        v.onInitializeAccessibilityNodeInfo(n);
        List<Integer> acts = new ArrayList<>();
        for (AccessibilityNodeInfo.AccessibilityAction a : n.getActionList()) if (a.getId() < 0x200000) acts.add(a.getId());
        java.util.Collections.sort(acts);
        return n.getClassName() + " " + n.getText() + " " + n.getContentDescription() + " " + (n.isCheckable() ? "c" : "") + (n.isChecked() ? "C" : "") + (n.isClickable() ? "k" : "") + (n.isFocusable() ? "f" : "") + (n.isEnabled() ? "e" : "") + (n.isPassword() ? "p" : "") + (n.isEditable() ? "d" : "") + (n.isScrollable() ? "s" : "") + " " + acts + " " + (n.getRangeInfo() == null ? "" : n.getRangeInfo().getMin() + "/" + n.getRangeInfo().getCurrent() + "/" + n.getRangeInfo().getMax());
      });
  }

  static void more(Activity c, View all) {
    say("toolbar", () -> {
      Toolbar t = new Toolbar(c);
      t.setTitle("Title"); t.setSubtitle("Sub"); t.setNavigationIcon(android.R.drawable.ic_menu_help);
      t.inflateMenu(R.menu.main);
      t.measure(View.MeasureSpec.makeMeasureSpec(800, View.MeasureSpec.EXACTLY), 0);
      t.layout(0, 0, 800, t.getMeasuredHeight());
      return t.getTitle() + " " + t.getSubtitle() + " " + t.getMenu().size() + " " + t.getMeasuredHeight() + " " + t.getContentInsetStart() + " " + Facts.tree(t);
    });
    say("toolbar.full", () -> {
      Toolbar t = new Toolbar(c);
      for (int i = 0; i < 5; i++) t.getMenu().add(0, i, 0, "Item " + i).setIcon(android.R.drawable.ic_menu_add).setShowAsAction(i == 3 ? android.view.MenuItem.SHOW_AS_ACTION_ALWAYS : i == 4 ? android.view.MenuItem.SHOW_AS_ACTION_NEVER : android.view.MenuItem.SHOW_AS_ACTION_IF_ROOM);
      t.measure(View.MeasureSpec.makeMeasureSpec(800, View.MeasureSpec.EXACTLY), View.MeasureSpec.makeMeasureSpec(112, View.MeasureSpec.EXACTLY));
      t.layout(0, 0, 800, 112);
      ViewGroup bar = (ViewGroup) t.getChildAt(0);
      StringBuilder s = new StringBuilder(Facts.box(bar));
      for (int i = 0; i < bar.getChildCount(); i++) s.append(' ').append(bar.getChildAt(i).getContentDescription()).append(' ').append(Facts.box(bar.getChildAt(i)));
      return s;
    });
    say("menu", () -> {
      android.view.Menu m = new PopupMenu(c, all).getMenu();
      c.getMenuInflater().inflate(R.menu.main, m);
      StringBuilder s = new StringBuilder();
      for (int i = 0; i < m.size(); i++) { android.view.MenuItem x = m.getItem(i); s.append(x.getTitle()).append(x.isCheckable()).append(x.isChecked()).append(x.isEnabled()).append(x.hasSubMenu()).append(x.getOrder()).append(' '); }
      m.findItem(R.id.blue).setChecked(true);
      return s + "" + m.findItem(R.id.red).isChecked() + " " + m.findItem(R.id.inner).isVisible() + " " + m.findItem(R.id.second).getAlphabeticShortcut() + " " + m.hasVisibleItems();
    });
    say("menu.keys", () -> {
      android.view.Menu m = new PopupMenu(c, all).getMenu();
      c.getMenuInflater().inflate(R.menu.keys, m);
      android.view.MenuItem a = m.findItem(R.id.first), b = m.findItem(R.id.second);
      long t = android.os.SystemClock.uptimeMillis();
      StringBuilder s = new StringBuilder().append(Integer.toHexString(a.getAlphabeticModifiers())).append(' ').append(Integer.toHexString(b.getAlphabeticModifiers())).append(' ').append(Integer.toHexString(b.getNumericModifiers())).append(' ').append(a.getIconTintMode()).append(' ').append(b.getIconTintMode());
      for (int meta : new int[] {0, android.view.KeyEvent.META_CTRL_ON, android.view.KeyEvent.META_CTRL_ON | android.view.KeyEvent.META_SHIFT_ON})
        for (int code : new int[] {android.view.KeyEvent.KEYCODE_A, android.view.KeyEvent.KEYCODE_B, android.view.KeyEvent.KEYCODE_5})
          s.append(m.isShortcutKey(code, new android.view.KeyEvent(t, t, 0, code, 0, meta)) ? " yes" : " no");
      return s;
    });
    say("autofill", () -> {
      EditText e = new EditText(c); CheckBox b = new CheckBox(c); TextView t = new TextView(c); RadioGroup g = new RadioGroup(c); Spinner p = new Spinner(c);
      for (int i = 0; i < 3; i++) g.addView(new RadioButton(c));
      p.setAdapter(new ArrayAdapter<>(c, android.R.layout.simple_spinner_item, new String[] {"a", "b", "c"}));
      StringBuilder s = new StringBuilder();
      for (View v : new View[] {e, b, t, g, p}) s.append(v.getAutofillType()).append(v.getAutofillValue() == null ? "- " : "+ ");
      e.autofill(android.view.autofill.AutofillValue.forText("typed"));
      e.autofill(android.view.autofill.AutofillValue.forToggle(true));
      b.autofill(android.view.autofill.AutofillValue.forToggle(true));
      t.autofill(android.view.autofill.AutofillValue.forText("typed"));
      g.autofill(android.view.autofill.AutofillValue.forList(1));
      p.autofill(android.view.autofill.AutofillValue.forList(2));
      s.append(e.getAutofillValue().getTextValue()).append(e.getSelectionStart()).append(' ').append(b.isChecked()).append(b.getAutofillValue().getToggleValue()).append(" [").append(t.getText()).append("] ")
          .append(((RadioButton) g.getChildAt(1)).isChecked()).append(g.getAutofillValue().getListValue()).append(p.getAutofillValue().getListValue());
      e.setEnabled(false); b.setEnabled(false); p.setEnabled(false);
      return s.append(' ').append(e.getAutofillType()).append(b.getAutofillType()).append(p.getAutofillType());
    });
    say("flipper", () -> { ViewFlipper f = new ViewFlipper(c); f.addView(new View(c)); f.addView(new View(c)); f.showNext(); f.showNext(); f.showPrevious(); return f.getDisplayedChild() + " " + f.getChildAt(0).getVisibility() + f.getChildAt(1).getVisibility(); });
    say("chronometer", () -> { Chronometer t = new Chronometer(c); t.setBase(android.os.SystemClock.elapsedRealtime() - 3_725_000); t.setFormat("T %s"); return t.getText(); });
    say("enabled", () -> { View v = new Button(c); v.setEnabled(false); v.setAlpha(.3f); v.setSelected(true); return java.util.Arrays.toString(v.getDrawableState()) + v.performClick(); });
  }
}
