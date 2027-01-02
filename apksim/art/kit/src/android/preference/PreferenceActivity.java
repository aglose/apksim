package android.preference;

import android.R.attr;
import android.app.Fragment;
import android.app.FragmentManager;
import android.app.FragmentTransaction;
import android.app.ListActivity;
import android.content.Context;
import android.content.Intent;
import android.content.res.Resources;
import android.content.res.XmlResourceParser;
import android.os.Bundle;
import android.os.Handler;
import android.os.Parcel;
import android.os.Parcelable;
import android.text.TextUtils;
import android.util.AttributeSet;
import android.util.Xml;
import android.view.LayoutInflater;
import android.view.MenuItem;
import android.view.View;
import android.view.ViewGroup;
import android.widget.ArrayAdapter;
import android.widget.Button;
import android.widget.FrameLayout;
import android.widget.ImageView;
import android.widget.ListView;
import android.widget.TextView;
import java.io.IOException;
import java.util.ArrayList;
import java.util.List;
import org.xmlpull.v1.XmlPullParser;
import org.xmlpull.v1.XmlPullParserException;

/** A settings activity: one screen of preferences, or a list of headers that each open a fragment. A phone shows one at a time. */
public abstract class PreferenceActivity extends ListActivity implements PreferenceManager.OnPreferenceTreeClickListener, PreferenceFragment.OnPreferenceStartFragmentCallback {
  public static final String EXTRA_NO_HEADERS = ":android:no_headers", EXTRA_SHOW_FRAGMENT = ":android:show_fragment",
      EXTRA_SHOW_FRAGMENT_ARGUMENTS = ":android:show_fragment_args",
      EXTRA_SHOW_FRAGMENT_SHORT_TITLE = ":android:show_fragment_short_title",
      EXTRA_SHOW_FRAGMENT_TITLE = ":android:show_fragment_title";
  public static final long HEADER_ID_UNDEFINED = -1l;
  private static final String HEADERS = ":android:headers", CURRENT = ":android:cur_header", PREFERENCES = ":android:preferences", BACK = ":android:prefs";
  private static final String SHOW_BAR = "extra_prefs_show_button_bar", SHOW_SKIP = "extra_prefs_show_skip", NEXT_TEXT = "extra_prefs_set_next_text", BACK_TEXT = "extra_prefs_set_back_text";

  public static final class Header implements Parcelable {
    public long id = HEADER_ID_UNDEFINED;
    public int titleRes, summaryRes, breadCrumbTitleRes, breadCrumbShortTitleRes, iconRes;
    public CharSequence title, summary, breadCrumbTitle, breadCrumbShortTitle;
    public String fragment;
    public Bundle fragmentArguments, extras;
    public Intent intent;

    public Header() {}
    Header(Parcel in) { readFromParcel(in); }
    public CharSequence getTitle(Resources r) { return titleRes != 0 ? r.getText(titleRes) : title; }
    public CharSequence getSummary(Resources r) { return summaryRes != 0 ? r.getText(summaryRes) : summary; }
    public CharSequence getBreadCrumbTitle(Resources r) { return breadCrumbTitleRes != 0 ? r.getText(breadCrumbTitleRes) : breadCrumbTitle; }
    public CharSequence getBreadCrumbShortTitle(Resources r) { return breadCrumbShortTitleRes != 0 ? r.getText(breadCrumbShortTitleRes) : breadCrumbShortTitle; }
    @Override public int describeContents() { return 0; }
    @Override public void writeToParcel(Parcel out, int flags) {
      out.writeLong(id);
      out.writeInt(titleRes);
      TextUtils.writeToParcel(title, out, flags);
      out.writeInt(summaryRes);
      TextUtils.writeToParcel(summary, out, flags);
      out.writeInt(breadCrumbTitleRes);
      TextUtils.writeToParcel(breadCrumbTitle, out, flags);
      out.writeInt(breadCrumbShortTitleRes);
      TextUtils.writeToParcel(breadCrumbShortTitle, out, flags);
      out.writeInt(iconRes);
      out.writeString(fragment);
      out.writeBundle(fragmentArguments);
      out.writeInt(intent == null ? 0 : 1);
      if (intent != null) intent.writeToParcel(out, flags);
      out.writeBundle(extras);
    }
    public void readFromParcel(Parcel in) {
      id = in.readLong();
      titleRes = in.readInt();
      title = TextUtils.CHAR_SEQUENCE_CREATOR.createFromParcel(in);
      summaryRes = in.readInt();
      summary = TextUtils.CHAR_SEQUENCE_CREATOR.createFromParcel(in);
      breadCrumbTitleRes = in.readInt();
      breadCrumbTitle = TextUtils.CHAR_SEQUENCE_CREATOR.createFromParcel(in);
      breadCrumbShortTitleRes = in.readInt();
      breadCrumbShortTitle = TextUtils.CHAR_SEQUENCE_CREATOR.createFromParcel(in);
      iconRes = in.readInt();
      fragment = in.readString();
      fragmentArguments = in.readBundle();
      if (in.readInt() != 0) intent = Intent.CREATOR.createFromParcel(in);
      extras = in.readBundle();
    }
    public static final Parcelable.Creator<Header> CREATOR = new Parcelable.Creator<>() {
      @Override public Header createFromParcel(Parcel in) { return new Header(in); }
      @Override public Header[] newArray(int size) { return new Header[size]; }
    };
  }

  private static final class HeaderRows extends ArrayAdapter<Header> {
    private final int layout;
    HeaderRows(Context context, List<Header> all) {
      super(context, 0, all);
      layout = context.getResources().getIdentifier("preference_header_item_material", "layout", "android");
    }
    @Override public View getView(int position, View reuse, ViewGroup parent) {
      View view = reuse != null ? reuse : LayoutInflater.from(getContext()).inflate(layout, parent, false);
      Header h = getItem(position);
      ImageView icon = view.findViewById(android.R.id.icon);
      if (h.iconRes == 0) icon.setVisibility(View.GONE);
      else {
        icon.setVisibility(View.VISIBLE);
        icon.setImageResource(h.iconRes);
      }
      ((TextView) view.findViewById(android.R.id.title)).setText(h.getTitle(getContext().getResources()));
      TextView s = view.findViewById(android.R.id.summary);
      CharSequence text = h.getSummary(getContext().getResources());
      s.setVisibility(TextUtils.isEmpty(text) ? View.GONE : View.VISIBLE);
      s.setText(text);
      return view;
    }
  }

  private final ArrayList<Header> headers = new ArrayList<>();
  private final Handler handler = new Handler();
  private final Runnable bind = this::bindPreferences, build = this::rebuild;
  private PreferenceManager manager; // of an activity with one screen of its own
  private FrameLayout footer;
  private ViewGroup headersBox, panel;
  private Header current;
  private CharSequence name; // the headers' title
  private Button next;
  private Bundle saved;

  private int id(String name) { return getResources().getIdentifier(name, "id", "android"); }

  @Override protected void onCreate(Bundle state) {
    super.onCreate(state);
    setContentView(getResources().getIdentifier("preference_list_content_material", "layout", "android"));
    footer = findViewById(id("list_footer"));
    panel = findViewById(id("prefs_frame"));
    headersBox = findViewById(id("headers"));
    String first = getIntent().getStringExtra(EXTRA_SHOW_FRAGMENT);
    Bundle arguments = getIntent().getBundleExtra(EXTRA_SHOW_FRAGMENT_ARGUMENTS);
    name = getTitle();
    int title = getIntent().getIntExtra(EXTRA_SHOW_FRAGMENT_TITLE, 0);
    if (state != null && state.getParcelableArrayList(HEADERS) != null) {
      ArrayList<Header> kept = state.getParcelableArrayList(HEADERS);
      headers.addAll(kept);
      int at = state.getInt(CURRENT, (int) HEADER_ID_UNDEFINED);
      if (at >= 0 && at < headers.size()) select(headers.get(at));
      else if (first == null && at < 0) select(null);
    } else if (first != null) switchToHeader(first, arguments);
    else onBuildHeaders(headers);
    if (title != 0) {
      CharSequence t = getText(title);
      showBreadCrumbs(t, null);
    }
    if (headers.isEmpty() && first == null) {
      setContentView(getResources().getIdentifier("preference_list_content_single", "layout", "android") != 0
          ? getResources().getIdentifier("preference_list_content_single", "layout", "android") : android.R.layout.list_content);
      footer = findViewById(id("list_footer"));
      headersBox = panel = null;
      manager = new PreferenceManager(this, 100);
      manager.treeListener = this;
      return;
    }
    if (first == null) setListAdapter(new HeaderRows(this, headers));
    show(first != null || current != null);
    buttons();
  }
  private void buttons() {
    Intent i = getIntent();
    if (!i.getBooleanExtra(SHOW_BAR, false)) return;
    findViewById(id("button_bar")).setVisibility(View.VISIBLE);
    Button back = findViewById(id("back_button")), skip = findViewById(id("skip_button"));
    next = findViewById(id("next_button"));
    back.setOnClickListener(v -> { setResult(RESULT_CANCELED); finish(); });
    skip.setOnClickListener(v -> { setResult(RESULT_OK); finish(); });
    next.setOnClickListener(v -> { setResult(RESULT_OK); finish(); });
    text(next, i, NEXT_TEXT);
    text(back, i, BACK_TEXT);
    if (i.getBooleanExtra(SHOW_SKIP, false)) skip.setVisibility(View.VISIBLE);
  }
  private static void text(Button b, Intent i, String key) {
    if (!i.hasExtra(key)) return;
    String s = i.getStringExtra(key);
    if (TextUtils.isEmpty(s)) b.setVisibility(View.GONE);
    else b.setText(s);
  }

  /** The panel or the headers. */
  private void show(boolean fragment) {
    headersBox.setVisibility(fragment ? View.GONE : View.VISIBLE);
    panel.setVisibility(fragment ? View.VISIBLE : View.GONE);
  }
  @Override public void onBackPressed() {
    if (current == null || getFragmentManager().getBackStackEntryCount() != 0 || getIntent().getStringExtra(EXTRA_SHOW_FRAGMENT) != null) {
      super.onBackPressed();
      return;
    }
    current = null;
    show(false);
    if (name != null) showBreadCrumbs(name, null);
    getListView().clearChoices();
  }
  public boolean hasHeaders() { return headersBox != null && headersBox.getVisibility() == View.VISIBLE; }
  public boolean isMultiPane() { return false; }
  public boolean onIsMultiPane() { return getResources().getConfiguration().smallestScreenWidthDp >= 720; }
  public boolean onIsHidingHeaders() { return getIntent().getBooleanExtra(EXTRA_NO_HEADERS, false); }
  public Header onGetInitialHeader() {
    for (Header h : headers) if (h.fragment != null) return h;
    throw new IllegalStateException("Must have at least one header with a fragment");
  }
  public Header onGetNewHeader() { return null; }
  public void onBuildHeaders(List<Header> target) {}
  public void invalidateHeaders() {
    if (handler.hasCallbacks(build)) return;
    handler.post(build);
  }
  private void rebuild() {
    ArrayList<Header> old = new ArrayList<>(headers);
    headers.clear();
    onBuildHeaders(headers);
    if (getListAdapter() instanceof HeaderRows rows) rows.notifyDataSetChanged();
    if (current == null) return;
    for (Header h : headers) if (h.fragment != null && h.fragment.equals(current.fragment) && h.id == current.id) current = h;
  }
  public void loadHeadersFromResource(int resource, List<Header> target) {
    try (XmlResourceParser parser = getResources().getXml(resource)) {
      AttributeSet attrs = Xml.asAttributeSet(parser);
      int type;
      while ((type = parser.next()) != XmlPullParser.END_DOCUMENT && type != XmlPullParser.START_TAG) {}
      if (!"preference-headers".equals(parser.getName()))
        throw new RuntimeException("XML document must start with <preference-headers> tag; found" + parser.getName() + " at " + parser.getPositionDescription());
      int outer = parser.getDepth();
      while ((type = parser.next()) != XmlPullParser.END_DOCUMENT && (type != XmlPullParser.END_TAG || parser.getDepth() > outer)) {
        if (type != XmlPullParser.START_TAG || !"header".equals(parser.getName())) continue;
        Header h = new Header();
        Values v = new Values(this, attrs, 0, 0, attr.id, attr.title, attr.summary, attr.breadCrumbTitle, attr.breadCrumbShortTitle, attr.icon, attr.fragment);
        h.id = v.array.getResourceId(v.at(attr.id), (int) HEADER_ID_UNDEFINED);
        h.titleRes = v.res(attr.title);
        if (h.titleRes == 0) h.title = v.text(attr.title);
        h.summaryRes = v.res(attr.summary);
        if (h.summaryRes == 0) h.summary = v.text(attr.summary);
        h.breadCrumbTitleRes = v.res(attr.breadCrumbTitle);
        if (h.breadCrumbTitleRes == 0) h.breadCrumbTitle = v.text(attr.breadCrumbTitle);
        h.breadCrumbShortTitleRes = v.res(attr.breadCrumbShortTitle);
        if (h.breadCrumbShortTitleRes == 0) h.breadCrumbShortTitle = v.text(attr.breadCrumbShortTitle);
        h.iconRes = v.res(attr.icon);
        h.fragment = v.string(attr.fragment);
        v.done();
        Bundle extras = new Bundle();
        int inner = parser.getDepth();
        while ((type = parser.next()) != XmlPullParser.END_DOCUMENT && (type != XmlPullParser.END_TAG || parser.getDepth() > inner)) {
          if (type != XmlPullParser.START_TAG) continue;
          if (parser.getName().equals("extra")) getResources().parseBundleExtra("extra", attrs, extras);
          else if (parser.getName().equals("intent")) h.intent = Intent.parseIntent(getResources(), parser, attrs);
        }
        if (extras.size() > 0) h.fragmentArguments = extras;
        target.add(h);
      }
    } catch (XmlPullParserException | IOException e) {
      throw new RuntimeException("Error parsing headers", e);
    }
  }
  protected boolean isValidFragment(String name) {
    if (getApplicationInfo().targetSdkVersion >= 19)
      throw new RuntimeException("Subclasses of PreferenceActivity must override isValidFragment(String) to verify that the Fragment class is valid! " + getClass().getName() + " has not checked if fragment " + name + " is valid.");
    return true;
  }

  @Override protected void onListItemClick(ListView l, View v, int position, long id) {
    super.onListItemClick(l, v, position, id);
    Object at = getListAdapter() == null ? null : getListAdapter().getItem(position);
    if (at instanceof Header h) onHeaderClick(h, position);
  }
  public void onHeaderClick(Header header, int position) {
    if (header.fragment != null) switchToHeader(header);
    else if (header.intent != null) startActivity(header.intent);
  }
  public Intent onBuildStartFragmentIntent(String fragment, Bundle args, int title, int shortTitle) {
    return new Intent(Intent.ACTION_MAIN).setClass(this, getClass()).putExtra(EXTRA_SHOW_FRAGMENT, fragment).putExtra(EXTRA_SHOW_FRAGMENT_ARGUMENTS, args)
        .putExtra(EXTRA_SHOW_FRAGMENT_TITLE, title).putExtra(EXTRA_SHOW_FRAGMENT_SHORT_TITLE, shortTitle).putExtra(EXTRA_NO_HEADERS, true);
  }
  public void startWithFragment(String fragment, Bundle args, Fragment to, int request) { startWithFragment(fragment, args, to, request, 0, 0); }
  public void startWithFragment(String fragment, Bundle args, Fragment to, int request, int title, int shortTitle) {
    Intent i = onBuildStartFragmentIntent(fragment, args, title, shortTitle);
    if (to == null) startActivity(i);
    else to.startActivityForResult(i, request);
  }
  public void showBreadCrumbs(CharSequence title, CharSequence shortTitle) { if (title != null) setTitle(title); } // a phone has them in its title
  public void setParentTitle(CharSequence title, CharSequence shortTitle, View.OnClickListener listener) {}
  private void select(Header h) {
    current = h;
    if (h != null) showBreadCrumbs(h.getBreadCrumbTitle(getResources()) != null ? h.getBreadCrumbTitle(getResources()) : h.getTitle(getResources()), null);
    else showBreadCrumbs(name, null);
  }
  private void open(String fragment, Bundle args) {
    getFragmentManager().popBackStack(BACK, FragmentManager.POP_BACK_STACK_INCLUSIVE);
    if (!isValidFragment(fragment)) throw new IllegalArgumentException("Invalid fragment for this activity: " + fragment);
    Fragment f = Fragment.instantiate(this, fragment, args);
    getFragmentManager().beginTransaction().setTransition(FragmentTransaction.TRANSIT_NONE).replace(id("prefs"), f).commitAllowingStateLoss();
    show(true);
  }
  public void switchToHeader(String fragment, Bundle args) {
    Header h = null;
    for (Header each : headers) if (fragment.equals(each.fragment)) h = each;
    current = h;
    open(fragment, args);
  }
  public void switchToHeader(Header header) {
    if (current == header) {
      getFragmentManager().popBackStack(BACK, FragmentManager.POP_BACK_STACK_INCLUSIVE);
      return;
    }
    if (header.fragment == null) throw new IllegalStateException("can't switch to header that has no fragment");
    open(header.fragment, header.fragmentArguments);
    select(header);
  }
  public void startPreferenceFragment(Fragment fragment, boolean push) {
    FragmentTransaction t = getFragmentManager().beginTransaction().replace(id("prefs"), fragment);
    if (push) t.setTransition(FragmentTransaction.TRANSIT_FRAGMENT_OPEN).addToBackStack(BACK);
    else t.setTransition(FragmentTransaction.TRANSIT_FRAGMENT_FADE);
    t.commitAllowingStateLoss();
  }
  public void startPreferencePanel(String fragment, Bundle args, int title, CharSequence text, Fragment to, int request) {
    Fragment f = Fragment.instantiate(this, fragment, args);
    if (to != null) f.setTargetFragment(to, request);
    FragmentTransaction t = getFragmentManager().beginTransaction().replace(id("prefs"), f);
    if (title != 0) t.setBreadCrumbTitle(title);
    else if (text != null) t.setBreadCrumbTitle(text);
    t.setTransition(FragmentTransaction.TRANSIT_FRAGMENT_OPEN).addToBackStack(BACK).commitAllowingStateLoss();
  }
  public void finishPreferencePanel(Fragment caller, int result, Intent data) {
    onBackPressed();
    if (caller != null && caller.getTargetFragment() != null) caller.getTargetFragment().onActivityResult(caller.getTargetRequestCode(), result, data);
  }
  @Override public boolean onPreferenceStartFragment(PreferenceFragment caller, Preference p) {
    startPreferencePanel(p.getFragment(), p.getExtras(), p.getTitleRes(), p.getTitle(), null, 0);
    return true;
  }
  public void setListFooter(View view) {
    footer.removeAllViews();
    footer.addView(view, new FrameLayout.LayoutParams(FrameLayout.LayoutParams.MATCH_PARENT, FrameLayout.LayoutParams.WRAP_CONTENT));
  }
  protected boolean hasNextButton() { return next != null; }
  protected Button getNextButton() { return next; }
  @Override public boolean onOptionsItemSelected(MenuItem item) {
    if (item.getItemId() == android.R.id.home) {
      onBackPressed();
      return true;
    }
    return super.onOptionsItemSelected(item);
  }

  // -- An activity with a screen of its own

  private void own() {
    if (manager != null) return;
    throw new RuntimeException(getListAdapter() == null ? "This should be called after super.onCreate." : "Modern two-pane PreferenceActivity requires use of a PreferenceFragment");
  }
  private void bindPreferences() {
    PreferenceScreen s = getPreferenceScreen();
    if (s == null) return;
    s.bind(getListView());
    if (saved != null) {
      super.onRestoreInstanceState(saved);
      saved = null;
    }
  }
  public PreferenceManager getPreferenceManager() { return manager; }
  public void setPreferenceScreen(PreferenceScreen screen) {
    own();
    if (!manager.setPreferences(screen) || screen == null) return;
    if (!handler.hasCallbacks(bind)) handler.post(bind);
    CharSequence title = screen.getTitle();
    if (title != null) setTitle(title);
  }
  public PreferenceScreen getPreferenceScreen() { return manager == null ? null : manager.getPreferenceScreen(); }
  public void addPreferencesFromIntent(Intent intent) { throw new UnsupportedOperationException("PreferenceActivity.addPreferencesFromIntent"); }
  public void addPreferencesFromResource(int resource) {
    own();
    setPreferenceScreen(manager.inflate(this, resource, getPreferenceScreen()));
  }
  @Override public boolean onPreferenceTreeClick(PreferenceScreen screen, Preference p) { return false; }
  public Preference findPreference(CharSequence key) { return manager == null ? null : manager.findPreference(key); }

  @Override protected void onStop() { super.onStop(); }
  @Override protected void onDestroy() {
    handler.removeCallbacks(bind);
    handler.removeCallbacks(build);
    super.onDestroy();
    if (manager != null) manager.activityDestroyed();
  }
  @Override protected void onSaveInstanceState(Bundle out) {
    super.onSaveInstanceState(out);
    if (!headers.isEmpty()) {
      out.putParcelableArrayList(HEADERS, headers);
      int at = current == null ? -1 : headers.indexOf(current);
      if (at >= 0) out.putInt(CURRENT, at);
    }
    PreferenceScreen s = getPreferenceScreen();
    if (s == null) return;
    Bundle b = new Bundle();
    s.saveHierarchyState(b);
    out.putBundle(PREFERENCES, b);
  }
  @Override protected void onRestoreInstanceState(Bundle state) {
    Bundle b = state.getBundle(PREFERENCES);
    PreferenceScreen s = getPreferenceScreen();
    if (b != null && s != null) {
      s.restoreHierarchyState(b);
      saved = state; // the list has its rows once the screen is bound
      return;
    }
    super.onRestoreInstanceState(state);
  }
  @Override protected void onActivityResult(int request, int result, Intent data) {
    super.onActivityResult(request, result, data);
    if (manager != null) manager.activityResult(request, result, data);
  }
  @Override public void onContentChanged() {
    super.onContentChanged();
    if (manager != null && getPreferenceScreen() != null) handler.post(bind);
  }
  @Override protected void onNewIntent(Intent intent) { if (manager != null) manager.dismissScreens(); }
}
