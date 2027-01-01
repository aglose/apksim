package android.widget;

import android.app.LocalActivityManager;
import android.content.Context;
import android.content.Intent;
import android.graphics.drawable.Drawable;
import android.text.TextUtils;
import android.util.AttributeSet;
import android.view.KeyEvent;
import android.view.LayoutInflater;
import android.view.SoundEffectConstants;
import android.view.View;
import android.view.ViewGroup;
import android.view.ViewTreeObserver;
import java.util.ArrayList;
import java.util.List;

/** Labels, a frame, and the content of the chosen label in it. */
public class TabHost extends FrameLayout implements ViewTreeObserver.OnTouchModeChangeListener {
  public interface OnTabChangeListener { void onTabChanged(String tabId); }
  public interface TabContentFactory { View createTabContent(String tag); }

  private static final int LEFT = 0, TOP = 1, RIGHT = 2, BOTTOM = 3;
  protected int mCurrentTab = -1;
  private final List<TabSpec> specs = new ArrayList<>();
  private final int layout;
  private TabWidget tabs;
  private LocalActivityManager manager;
  private FrameLayout content;
  private View shown;
  private OnTabChangeListener onChange;
  private OnKeyListener keys;

  public TabHost(Context context) { super(context); layout = 0; initialize(); }
  public TabHost(Context context, AttributeSet attrs) { this(context, attrs, android.R.attr.tabWidgetStyle); }
  public TabHost(Context context, AttributeSet attrs, int style) { this(context, attrs, style, 0); }
  public TabHost(Context context, AttributeSet attrs, int style, int res) {
    super(context, attrs);
    layout = TabWidget.layout(context, attrs, style, res);
    initialize();
  }
  private void initialize() { setFocusableInTouchMode(true); setDescendantFocusability(FOCUS_AFTER_DESCENDANTS); }

  public TabSpec newTabSpec(String tag) {
    if (tag == null) throw new IllegalArgumentException("tag must be non-null");
    return new TabSpec(tag);
  }
  public void setup() {
    tabs = findViewById(android.R.id.tabs);
    if (tabs == null) throw new RuntimeException("Your TabHost must have a TabWidget whose id attribute is 'android.R.id.tabs'");
    keys = (v, code, event) -> {
      if (KeyEvent.isModifierKey(code)) return false;
      switch (code) {
        case KeyEvent.KEYCODE_DPAD_CENTER: case KeyEvent.KEYCODE_DPAD_LEFT: case KeyEvent.KEYCODE_DPAD_RIGHT: case KeyEvent.KEYCODE_DPAD_UP:
        case KeyEvent.KEYCODE_DPAD_DOWN: case KeyEvent.KEYCODE_TAB: case KeyEvent.KEYCODE_SPACE: case KeyEvent.KEYCODE_ENTER: return false;
        default: content.requestFocus(View.FOCUS_FORWARD); return content.dispatchKeyEvent(event);
      }
    };
    tabs.setTabSelectionListener((index, clicked) -> { setCurrentTab(index); if (clicked) content.requestFocus(View.FOCUS_FORWARD); });
    content = findViewById(android.R.id.tabcontent);
    if (content == null) throw new RuntimeException("Your TabHost must have a FrameLayout whose id attribute is 'android.R.id.tabcontent'");
  }
  @Deprecated public void setup(LocalActivityManager activities) {
    manager = activities;
    setup();
  }
  @Override public void onTouchModeChanged(boolean touch) {}

  public void addTab(TabSpec spec) {
    if (spec.label == null && spec.view == null) throw new IllegalArgumentException("you must specify a way to create the tab indicator.");
    if (spec.factory == null && spec.id == 0) throw new IllegalArgumentException("you must specify a way to create the tab content");
    View label = spec.view != null ? spec.view : label(spec);
    label.setOnKeyListener(keys);
    if (spec.view != null) tabs.setStripEnabled(false); // an app's own view has its own marks
    tabs.addView(label);
    specs.add(spec);
    if (mCurrentTab == -1) setCurrentTab(0);
  }
  private View label(TabSpec spec) {
    Context c = getContext();
    View v = LayoutInflater.from(c).inflate(layout, tabs, false);
    TextView text = v.findViewById(android.R.id.title);
    ImageView icon = v.findViewById(android.R.id.icon);
    boolean exclusive = icon.getVisibility() == View.GONE, bind = !exclusive || TextUtils.isEmpty(spec.label);
    text.setText(spec.label);
    if (bind && spec.icon != null) { icon.setImageDrawable(spec.icon); icon.setVisibility(VISIBLE); }
    return v;
  }
  public void clearAllTabs() {
    tabs.removeAllViews();
    setCurrentTabless();
    content.removeAllViews();
    specs.clear();
    requestLayout();
    invalidate();
  }
  private void setCurrentTabless() { mCurrentTab = -1; shown = null; }
  public TabWidget getTabWidget() { return tabs; }
  public int getCurrentTab() { return mCurrentTab; }
  public String getCurrentTabTag() { return mCurrentTab >= 0 && mCurrentTab < specs.size() ? specs.get(mCurrentTab).tag : null; }
  public View getCurrentTabView() { return mCurrentTab >= 0 && mCurrentTab < specs.size() ? tabs.getChildTabViewAt(mCurrentTab) : null; }
  public View getCurrentView() { return shown; }
  public FrameLayout getTabContentView() { return content; }
  public void setCurrentTabByTag(String tag) { for (int i = 0; i < specs.size(); i++) if (specs.get(i).tag.equals(tag)) { setCurrentTab(i); return; } }
  public void setOnTabChangedListener(OnTabChangeListener l) { onChange = l; }

  public void setCurrentTab(int index) {
    if (index < 0 || index >= specs.size() || index == mCurrentTab) return;
    if (mCurrentTab != -1) specs.get(mCurrentTab).close();
    mCurrentTab = index;
    TabSpec spec = specs.get(index);
    tabs.focusCurrentTab(index);
    shown = spec.open();
    if (shown.getParent() == null) content.addView(shown, new ViewGroup.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT));
    if (!tabs.hasFocus()) shown.requestFocus();
    if (onChange != null) onChange.onTabChanged(getCurrentTabTag());
  }
  private int side() {
    if (tabs.getOrientation() == LinearLayout.VERTICAL) return content.getLeft() < tabs.getLeft() ? RIGHT : LEFT;
    return content.getTop() < tabs.getTop() ? BOTTOM : TOP;
  }
  /** From the content back to the labels in the direction where they are. */
  @Override public boolean dispatchKeyEvent(KeyEvent event) {
    boolean handled = super.dispatchKeyEvent(event);
    if (handled || event.getAction() != KeyEvent.ACTION_DOWN || shown == null || !shown.hasFocus()) return handled;
    int code, way, sound;
    switch (side()) {
      case LEFT: code = KeyEvent.KEYCODE_DPAD_LEFT; way = FOCUS_LEFT; sound = SoundEffectConstants.NAVIGATION_LEFT; break;
      case RIGHT: code = KeyEvent.KEYCODE_DPAD_RIGHT; way = FOCUS_RIGHT; sound = SoundEffectConstants.NAVIGATION_RIGHT; break;
      case BOTTOM: code = KeyEvent.KEYCODE_DPAD_DOWN; way = FOCUS_DOWN; sound = SoundEffectConstants.NAVIGATION_DOWN; break;
      default: code = KeyEvent.KEYCODE_DPAD_UP; way = FOCUS_UP; sound = SoundEffectConstants.NAVIGATION_UP;
    }
    if (event.getKeyCode() != code || shown.findFocus() == null || shown.findFocus().focusSearch(way) != null) return false;
    tabs.getChildTabViewAt(mCurrentTab).requestFocus();
    playSoundEffect(sound);
    return true;
  }
  @Override public void dispatchWindowFocusChanged(boolean on) { if (shown != null) shown.dispatchWindowFocusChanged(on); }
  @Override public CharSequence getAccessibilityClassName() { return TabHost.class.getName(); }

  public class TabSpec {
    private final String tag;
    private CharSequence label;
    private Drawable icon;
    private View view, made;
    private TabContentFactory factory;
    private int id;
    TabSpec(String tag) { this.tag = tag; }
    public TabSpec setIndicator(CharSequence label) { this.label = label; icon = null; view = null; return this; }
    public TabSpec setIndicator(CharSequence label, Drawable icon) { this.label = label; this.icon = icon; view = null; return this; }
    public TabSpec setIndicator(View view) { this.view = view; label = null; return this; }
    public TabSpec setContent(int viewId) {
      View v = content.findViewById(viewId);
      if (v == null) throw new RuntimeException("Could not create tab content because could not find view with id " + viewId);
      v.setVisibility(View.GONE);
      id = viewId;
      return this;
    }
    public TabSpec setContent(TabContentFactory f) { factory = f; return this; }
    public TabSpec setContent(Intent intent) {
      if (manager == null) throw new IllegalStateException("TabHost requires setup(LocalActivityManager) for an activity tab");
      factory = key -> manager.startActivity(key, intent).getDecorView();
      activity = true;
      return this;
    }
    private boolean activity;
    public String getTag() { return tag; }
    private View open() {
      if (made == null || activity) made = factory != null ? factory.createTabContent(tag) : content.findViewById(id);
      made.setVisibility(View.VISIBLE);
      return made;
    }
    private void close() { if (made != null) made.setVisibility(View.GONE); }
  }
}
