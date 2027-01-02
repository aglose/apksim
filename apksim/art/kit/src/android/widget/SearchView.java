package android.widget;

import android.app.SearchManager;
import android.app.SearchableInfo;
import android.content.Context;
import android.content.Intent;
import android.content.res.TypedArray;
import android.database.Cursor;
import android.graphics.Rect;
import android.graphics.drawable.Drawable;
import android.net.Uri;
import android.os.Parcel;
import android.os.Parcelable;
import android.text.Editable;
import android.text.InputType;
import android.text.Spannable;
import android.text.SpannableStringBuilder;
import android.text.TextUtils;
import android.text.TextWatcher;
import android.text.style.ImageSpan;
import android.util.AttributeSet;
import android.view.CollapsibleActionView;
import android.view.KeyEvent;
import android.view.LayoutInflater;
import android.view.View;
import android.view.ViewGroup;
import android.view.inputmethod.EditorInfo;
import android.view.inputmethod.InputMethodManager;
import com.android.internal.Res;
import java.util.WeakHashMap;

/** A search field that can fold into an icon, with a clear button, a submit button and suggestions. */
public class SearchView extends LinearLayout implements CollapsibleActionView {
  public interface OnQueryTextListener {
    boolean onQueryTextSubmit(String query);
    boolean onQueryTextChange(String newText);
  }
  public interface OnCloseListener { boolean onClose(); }
  public interface OnSuggestionListener {
    boolean onSuggestionSelect(int position);
    boolean onSuggestionClick(int position);
  }

  private final SearchAutoComplete text;
  private final View frame, plate, submitArea;
  private final ImageView searchButton, goButton, closeButton, voiceButton, collapsedIcon;
  private final Drawable hintIcon;
  private final CharSequence defaultHint;
  private final int suggestionRow;
  private OnQueryTextListener onQuery;
  private OnCloseListener onClose;
  private OnSuggestionListener onSuggestion;
  private OnFocusChangeListener onFocus;
  private OnClickListener onSearch;
  private CursorAdapter suggestions;
  private SearchableInfo searchable;
  private CharSequence hint, before = "", typed = "";
  private boolean byDefault, iconified, submitEnabled, refine, clearing, expanded;
  private int maxWidth, collapsedOptions;

  public SearchView(Context context) { this(context, null); }
  public SearchView(Context context, AttributeSet attrs) { this(context, attrs, android.R.attr.searchViewStyle); }
  public SearchView(Context context, AttributeSet attrs, int defStyleAttr) { this(context, attrs, defStyleAttr, 0); }
  public SearchView(Context context, AttributeSet attrs, int defStyleAttr, int defStyleRes) {
    super(context, attrs, defStyleAttr, defStyleRes);
    int[] names = {android.R.attr.layout, android.R.attr.queryBackground, android.R.attr.submitBackground, android.R.attr.searchIcon,
        android.R.attr.goIcon, android.R.attr.closeIcon, android.R.attr.voiceIcon, android.R.attr.searchHintIcon,
        android.R.attr.iconifiedByDefault, android.R.attr.maxWidth, android.R.attr.queryHint, Res.defaultQueryHint,
        android.R.attr.imeOptions, android.R.attr.inputType, android.R.attr.focusable, android.R.attr.suggestionRowLayout};
    // obtainStyledAttributes wants its names in order, and the ids are not listed that way above.
    TypedArray a = context.obtainStyledAttributes(attrs, sorted(names), defStyleAttr, defStyleRes);
    LayoutInflater.from(context).inflate(a.getResourceId(at(names, android.R.attr.layout), Res.layout("search_view")), this, true);
    text = Res.find(this, "search_src_text");
    text.owner = this;
    frame = Res.find(this, "search_edit_frame");
    plate = Res.find(this, "search_plate");
    submitArea = Res.find(this, "submit_area");
    searchButton = Res.find(this, "search_button");
    goButton = Res.find(this, "search_go_btn");
    closeButton = Res.find(this, "search_close_btn");
    voiceButton = Res.find(this, "search_voice_btn");
    collapsedIcon = Res.find(this, "search_mag_icon");
    plate.setBackground(a.getDrawable(at(names, android.R.attr.queryBackground)));
    submitArea.setBackground(a.getDrawable(at(names, android.R.attr.submitBackground)));
    Drawable icon = a.getDrawable(at(names, android.R.attr.searchIcon));
    searchButton.setImageDrawable(icon);
    collapsedIcon.setImageDrawable(icon);
    goButton.setImageDrawable(a.getDrawable(at(names, android.R.attr.goIcon)));
    closeButton.setImageDrawable(a.getDrawable(at(names, android.R.attr.closeIcon)));
    voiceButton.setImageDrawable(a.getDrawable(at(names, android.R.attr.voiceIcon)));
    hintIcon = a.getDrawable(at(names, android.R.attr.searchHintIcon));
    suggestionRow = a.getResourceId(at(names, android.R.attr.suggestionRowLayout), Res.layout("search_dropdown_item_icons_2line"));
    defaultHint = a.getText(at(names, Res.defaultQueryHint));
    hint = a.getText(at(names, android.R.attr.queryHint));

    searchButton.setOnClickListener(v -> open());
    closeButton.setOnClickListener(v -> close());
    goButton.setOnClickListener(v -> submit());
    text.addTextChangedListener(new TextWatcher() {
      @Override public void beforeTextChanged(CharSequence s, int start, int count, int after) {}
      @Override public void onTextChanged(CharSequence s, int start, int count, int after) { changed(s); }
      @Override public void afterTextChanged(Editable s) {}
    });
    text.setOnEditorActionListener((v, action, event) -> { submit(); return true; });
    text.setOnItemClickListener((parent, view, position, id) -> clicked(position));
    text.setOnItemSelectedListener(new AdapterView.OnItemSelectedListener() {
      @Override public void onItemSelected(AdapterView<?> parent, View view, int position, long id) { selected(position); }
      @Override public void onNothingSelected(AdapterView<?> parent) {}
    });
    text.setOnFocusChangeListener((v, has) -> { if (onFocus != null) onFocus.onFocusChange(this, has); });

    setIconifiedByDefault(a.getBoolean(at(names, android.R.attr.iconifiedByDefault), true));
    int width = a.getDimensionPixelSize(at(names, android.R.attr.maxWidth), -1);
    if (width != -1) setMaxWidth(width);
    int options = a.getInt(at(names, android.R.attr.imeOptions), -1);
    if (options != -1) setImeOptions(options);
    int type = a.getInt(at(names, android.R.attr.inputType), -1);
    if (type != -1) setInputType(type);
    setFocusable(a.getBoolean(at(names, android.R.attr.focusable), true));
    a.recycle();
    text.setDropDownAnchor(text.getDropDownAnchor());
    show(byDefault);
    decorate();
  }

  private static int[] sorted(int[] names) { int[] out = names.clone(); java.util.Arrays.sort(out); return out; }
  private static int at(int[] names, int name) {
    int out = 0;
    for (int n : names) if (n < name) out++;
    return out;
  }

  public void setSearchableInfo(SearchableInfo info) {
    searchable = info;
    if (info != null) {
      text.setThreshold(info.getSuggestThreshold());
      text.setImeOptions(info.getImeOptions());
      int type = info.getInputType();
      if ((type & InputType.TYPE_MASK_CLASS) == InputType.TYPE_CLASS_TEXT) {
        type &= ~InputType.TYPE_TEXT_FLAG_AUTO_COMPLETE;
        if (info.getSuggestAuthority() != null) type |= InputType.TYPE_TEXT_FLAG_AUTO_COMPLETE | InputType.TYPE_TEXT_FLAG_NO_SUGGESTIONS;
      }
      text.setInputType(type);
      if (info.getSuggestAuthority() != null) setSuggestionsAdapter(new Suggested(getContext(), info));
      decorate();
    }
    show(iconified);
  }
  public void setImeOptions(int options) { text.setImeOptions(options); }
  public int getImeOptions() { return text.getImeOptions(); }
  public void setInputType(int type) { text.setInputType(type); }
  public int getInputType() { return text.getInputType(); }

  @Override public boolean requestFocus(int direction, Rect previous) {
    if (clearing || !isFocusable()) return false;
    if (iconified) return super.requestFocus(direction, previous);
    boolean took = text.requestFocus(direction, previous);
    if (took) show(false);
    return took;
  }
  @Override public void clearFocus() {
    clearing = true;
    super.clearFocus();
    text.clearFocus();
    keyboard(false);
    clearing = false;
  }

  public void setOnQueryTextListener(OnQueryTextListener l) { onQuery = l; }
  public void setOnCloseListener(OnCloseListener l) { onClose = l; }
  public void setOnQueryTextFocusChangeListener(OnFocusChangeListener l) { onFocus = l; }
  public void setOnSuggestionListener(OnSuggestionListener l) { onSuggestion = l; }
  public void setOnSearchClickListener(OnClickListener l) { onSearch = l; }

  public CharSequence getQuery() { return text.getText(); }
  public void setQuery(CharSequence query, boolean submit) {
    text.setText(query);
    if (query != null) {
      text.setSelection(text.length());
      typed = query;
    }
    if (submit && !TextUtils.isEmpty(query)) submit();
  }
  public void setQueryHint(CharSequence v) { hint = v; decorate(); }
  public CharSequence getQueryHint() {
    if (hint != null) return hint;
    if (searchable != null && searchable.getHintId() != 0) return getContext().getText(searchable.getHintId());
    return defaultHint;
  }
  private void decorate() {
    CharSequence words = getQueryHint();
    if (words == null) words = "";
    if (byDefault && hintIcon != null) {
      int size = (int) (text.getTextSize() * 1.25);
      hintIcon.setBounds(0, 0, size, size);
      SpannableStringBuilder with = new SpannableStringBuilder("   ");
      with.setSpan(new ImageSpan(hintIcon), 1, 2, Spannable.SPAN_EXCLUSIVE_EXCLUSIVE);
      words = with.append(words);
    }
    text.setHint(words);
  }

  public void setIconifiedByDefault(boolean v) {
    if (byDefault == v) return;
    byDefault = v;
    show(v);
    decorate();
  }
  public boolean isIconfiedByDefault() { return byDefault; }
  public boolean isIconifiedByDefault() { return byDefault; }
  public void setIconified(boolean v) { if (v) close(); else open(); }
  public boolean isIconified() { return iconified; }
  public void setSubmitButtonEnabled(boolean v) { submitEnabled = v; show(iconified); }
  public boolean isSubmitButtonEnabled() { return submitEnabled; }
  public void setQueryRefinementEnabled(boolean v) { refine = v; }
  public boolean isQueryRefinementEnabled() { return refine; }
  public void setSuggestionsAdapter(CursorAdapter v) { suggestions = v; text.setAdapter(v); }
  public CursorAdapter getSuggestionsAdapter() { return suggestions; }
  public void setMaxWidth(int px) { maxWidth = px; requestLayout(); }
  public int getMaxWidth() { return maxWidth; }

  @Override protected void onMeasure(int widthSpec, int heightSpec) {
    if (iconified) { super.onMeasure(widthSpec, heightSpec); return; }
    int mode = MeasureSpec.getMode(widthSpec), width = MeasureSpec.getSize(widthSpec);
    int likes = getResources().getDimensionPixelSize(Res.dimen("search_view_preferred_width"));
    if (mode == MeasureSpec.EXACTLY) { if (maxWidth > 0) width = Math.min(maxWidth, width); }
    else if (mode == MeasureSpec.AT_MOST) width = Math.min(maxWidth > 0 ? maxWidth : likes, width);
    else width = maxWidth > 0 ? maxWidth : likes;
    int high = MeasureSpec.getMode(heightSpec), height = MeasureSpec.getSize(heightSpec);
    int tall = getResources().getDimensionPixelSize(Res.dimen("search_view_preferred_height"));
    if (high == MeasureSpec.AT_MOST) height = Math.min(tall, height);
    else if (high == MeasureSpec.UNSPECIFIED) height = tall;
    super.onMeasure(MeasureSpec.makeMeasureSpec(width, MeasureSpec.EXACTLY), MeasureSpec.makeMeasureSpec(height, MeasureSpec.EXACTLY));
  }
  @Override protected void onLayout(boolean changed, int l, int t, int r, int b) { super.onLayout(changed, l, t, r, b); }

  private void show(boolean fold) {
    iconified = fold;
    boolean has = !TextUtils.isEmpty(text.getText());
    searchButton.setVisibility(fold ? VISIBLE : GONE);
    frame.setVisibility(fold ? GONE : VISIBLE);
    collapsedIcon.setVisibility(collapsedIcon.getDrawable() == null || byDefault ? GONE : VISIBLE);
    buttons(has);
    requestLayout();
  }
  private void buttons(boolean has) {
    closeButton.setVisibility(has || byDefault && !expanded ? VISIBLE : GONE);
    Drawable cross = closeButton.getDrawable();
    if (cross != null) cross.setState(has ? ENABLED_STATE_SET : EMPTY_STATE_SET);
    boolean go = submitEnabled && !iconified && has && hasFocus();
    goButton.setVisibility(go ? VISIBLE : GONE);
    submitArea.setVisibility(go ? VISIBLE : GONE);
  }
  private void keyboard(boolean up) {
    InputMethodManager m = getContext().getSystemService(InputMethodManager.class);
    if (up) m.showSoftInput(text, 0); else m.hideSoftInputFromWindow(getWindowToken(), 0);
  }

  private void changed(CharSequence now) {
    typed = text.getText();
    buttons(!TextUtils.isEmpty(typed));
    if (onQuery != null && !TextUtils.equals(now, before)) onQuery.onQueryTextChange(now.toString());
    before = now.toString();
  }
  private void submit() {
    CharSequence query = text.getText();
    if (query == null || TextUtils.getTrimmedLength(query) == 0) return;
    if (onQuery == null || !onQuery.onQueryTextSubmit(query.toString())) {
      if (searchable != null) getContext().startActivity(intent(Intent.ACTION_SEARCH, null, null, query.toString()));
      keyboard(false);
      text.dismissDropDown();
    }
  }
  private void close() {
    if (!TextUtils.isEmpty(text.getText())) {
      text.setText("");
      text.requestFocus();
      keyboard(true);
    } else if (byDefault && (onClose == null || !onClose.onClose())) {
      clearFocus();
      show(true);
    }
  }
  private void open() {
    show(false);
    text.requestFocus();
    keyboard(true);
    if (onSearch != null) onSearch.onClick(this);
  }
  @Override public void onActionViewExpanded() {
    if (expanded) return;
    expanded = true;
    collapsedOptions = text.getImeOptions();
    text.setImeOptions(collapsedOptions | EditorInfo.IME_FLAG_NO_FULLSCREEN);
    text.setText("");
    setIconified(false);
  }
  @Override public void onActionViewCollapsed() {
    setQuery("", false);
    clearFocus();
    show(true);
    text.setImeOptions(collapsedOptions);
    expanded = false;
  }

  private Intent intent(String action, Uri data, String extra, String query) {
    Intent i = new Intent(action).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
    if (data != null) i.setData(data);
    i.putExtra(SearchManager.USER_QUERY, typed);
    if (query != null) i.putExtra(SearchManager.QUERY, query);
    if (extra != null) i.putExtra(SearchManager.EXTRA_DATA_KEY, extra);
    return i.setComponent(searchable.getSearchActivity());
  }
  private void clicked(int position) {
    if (onSuggestion != null && onSuggestion.onSuggestionClick(position)) return;
    Cursor c = suggestions == null ? null : suggestions.getCursor();
    if (searchable != null && c != null && c.moveToPosition(position)) {
      String action = column(c, SearchManager.SUGGEST_COLUMN_INTENT_ACTION), data = column(c, SearchManager.SUGGEST_COLUMN_INTENT_DATA);
      if (action == null) action = searchable.getSuggestIntentAction();
      if (data == null) data = searchable.getSuggestIntentData();
      String part = column(c, SearchManager.SUGGEST_COLUMN_INTENT_DATA_ID);
      if (data != null && part != null) data += "/" + Uri.encode(part);
      getContext().startActivity(intent(action == null ? Intent.ACTION_SEARCH : action, data == null ? null : Uri.parse(data),
          column(c, SearchManager.SUGGEST_COLUMN_INTENT_EXTRA_DATA), column(c, SearchManager.SUGGEST_COLUMN_QUERY)));
    }
    keyboard(false);
    text.dismissDropDown();
  }
  private void selected(int position) {
    if (onSuggestion != null && onSuggestion.onSuggestionSelect(position)) return;
    Cursor c = suggestions == null ? null : suggestions.getCursor();
    if (c == null) return;
    CharSequence words = c.moveToPosition(position) ? suggestions.convertToString(c) : null;
    CharSequence was = typed;
    text.setText(words == null ? was : words);
    text.setSelection(text.length());
    typed = was;
  }
  static String column(Cursor c, String name) {
    int at = c.getColumnIndex(name);
    return at < 0 ? null : c.getString(at);
  }

  @Override public boolean onKeyDown(int code, KeyEvent event) {
    if (searchable == null) return false;
    return super.onKeyDown(code, event);
  }
  @Override public void onWindowFocusChanged(boolean has) {
    super.onWindowFocusChanged(has);
    if (has && text.hasFocus() && getVisibility() == VISIBLE) keyboard(true);
  }
  @Override protected void onDetachedFromWindow() { super.onDetachedFromWindow(); }
  @Override public CharSequence getAccessibilityClassName() { return SearchView.class.getName(); }

  static class Saved extends BaseSavedState {
    boolean folded;
    Saved(Parcelable of) { super(of); }
    Saved(Parcel in) { super(in); folded = in.readInt() != 0; }
    @Override public void writeToParcel(Parcel out, int flags) { super.writeToParcel(out, flags); out.writeInt(folded ? 1 : 0); }
    public static final Parcelable.Creator<Saved> CREATOR = new Parcelable.Creator<Saved>() {
      @Override public Saved createFromParcel(Parcel in) { return new Saved(in); }
      @Override public Saved[] newArray(int size) { return new Saved[size]; }
    };
  }
  @Override protected Parcelable onSaveInstanceState() {
    Saved s = new Saved(super.onSaveInstanceState());
    s.folded = iconified;
    return s;
  }
  @Override protected void onRestoreInstanceState(Parcelable state) {
    Saved s = (Saved) state;
    super.onRestoreInstanceState(s.getSuperState());
    show(s.folded);
  }

  /** The field inside. A suggestion never replaces what was typed by itself: the search view decides. */
  public static class SearchAutoComplete extends AutoCompleteTextView {
    SearchView owner;
    private int threshold = getThreshold();
    public SearchAutoComplete(Context context) { super(context); }
    public SearchAutoComplete(Context context, AttributeSet attrs) { super(context, attrs); }
    public SearchAutoComplete(Context context, AttributeSet attrs, int style) { super(context, attrs, style); }
    @Override public void setThreshold(int v) { super.setThreshold(v); threshold = v; }
    @Override protected void replaceText(CharSequence text) {}
    @Override public void performCompletion() {}
    @Override public boolean enoughToFilter() { return threshold <= 0 || super.enoughToFilter(); }
    @Override protected void onFocusChanged(boolean has, int direction, Rect from) {
      super.onFocusChanged(has, direction, from);
      if (owner != null) owner.show(owner.iconified);
    }
    @Override public boolean onKeyPreIme(int code, KeyEvent event) {
      if (code == KeyEvent.KEYCODE_BACK && owner != null) {
        if (event.getAction() == KeyEvent.ACTION_DOWN && event.getRepeatCount() == 0) {
          getKeyDispatcherState().startTracking(event, this);
          return true;
        }
        if (event.getAction() == KeyEvent.ACTION_UP) {
          getKeyDispatcherState().handleUpEvent(event);
          if (event.isTracking() && !event.isCanceled()) {
            owner.clearFocus();
            return true;
          }
        }
      }
      return super.onKeyPreIme(code, event);
    }
  }

  /** Rows from the content provider that a searchable activity names. */
  private final class Suggested extends ResourceCursorAdapter {
    private final SearchableInfo info;
    private final WeakHashMap<String, Drawable> icons = new WeakHashMap<>();
    Suggested(Context context, SearchableInfo info) {
      super(context, suggestionRow, null, true);
      this.info = info;
    }
    @Override public Cursor runQueryOnBackgroundThread(CharSequence typed) {
      String query = typed == null ? "" : typed.toString();
      if (getVisibility() != VISIBLE || getWindowVisibility() != VISIBLE) return null;
      Uri.Builder uri = new Uri.Builder().scheme("content").authority(info.getSuggestAuthority()).query("").fragment("");
      if (info.getSuggestPath() != null) uri.appendEncodedPath(info.getSuggestPath());
      uri.appendPath(SearchManager.SUGGEST_URI_PATH_QUERY);
      String where = info.getSuggestSelection();
      if (where == null) uri.appendPath(query);
      Cursor c = getContext().getContentResolver().query(uri.appendQueryParameter(SearchManager.SUGGEST_PARAMETER_LIMIT, "50").build(),
          null, where, where == null ? null : new String[] {query}, null);
      if (c != null) c.getCount();
      return c;
    }
    @Override public CharSequence convertToString(Cursor c) {
      if (c == null) return null;
      String query = column(c, SearchManager.SUGGEST_COLUMN_QUERY);
      if (query == null && info.shouldRewriteQueryFromData()) query = column(c, SearchManager.SUGGEST_COLUMN_INTENT_DATA);
      return query == null && info.shouldRewriteQueryFromText() ? column(c, SearchManager.SUGGEST_COLUMN_TEXT_1) : query;
    }
    @Override public void bindView(View row, Context context, Cursor c) {
      line(row.findViewById(android.R.id.text1), column(c, SearchManager.SUGGEST_COLUMN_TEXT_1));
      line(row.findViewById(android.R.id.text2), column(c, SearchManager.SUGGEST_COLUMN_TEXT_2));
      icon(row.findViewById(android.R.id.icon1), column(c, SearchManager.SUGGEST_COLUMN_ICON_1), INVISIBLE);
      icon(row.findViewById(android.R.id.icon2), column(c, SearchManager.SUGGEST_COLUMN_ICON_2), GONE);
      ImageView edit = Res.find(row, "edit_query");
      edit.setVisibility(refine && column(c, SearchManager.SUGGEST_COLUMN_TEXT_1) != null ? VISIBLE : GONE);
      String words = column(c, SearchManager.SUGGEST_COLUMN_TEXT_1);
      edit.setOnClickListener(v -> setQuery(words, false));
    }
    private void line(TextView v, String words) {
      if (v == null) return;
      v.setText(words);
      v.setVisibility(TextUtils.isEmpty(words) ? GONE : VISIBLE);
    }
    private void icon(ImageView v, String name, int none) {
      if (v == null) return;
      Drawable d = name == null || name.isEmpty() || name.equals("0") ? null : icons.get(name);
      if (d == null && name != null && !name.isEmpty() && !name.equals("0")) {
        if (TextUtils.isDigitsOnly(name)) d = getContext().getDrawable(Integer.parseInt(name));
        else try (java.io.InputStream in = getContext().getContentResolver().openInputStream(Uri.parse(name))) {
          d = Drawable.createFromStream(in, null);
        } catch (java.io.IOException e) { d = null; }
        if (d != null) icons.put(name, d);
      }
      v.setImageDrawable(d);
      v.setVisibility(d == null ? none : VISIBLE);
    }
  }
}
