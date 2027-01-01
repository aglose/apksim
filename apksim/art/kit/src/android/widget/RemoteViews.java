package android.widget;

import android.app.PendingIntent;
import android.content.Context;
import android.content.Intent;
import android.content.IntentSender;
import android.content.res.ColorStateList;
import android.content.res.Configuration;
import android.content.res.TypedArray;
import android.graphics.drawable.Icon;
import android.os.Parcel;
import android.os.Parcelable;
import android.util.SizeF;
import android.util.TypedValue;
import android.view.LayoutInflater;
import android.view.View;
import android.view.ViewGroup;
import java.lang.annotation.ElementType;
import java.lang.annotation.Retention;
import java.lang.annotation.RetentionPolicy;
import java.lang.annotation.Target;
import java.lang.reflect.InvocationTargetException;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.List;
import java.util.Map;

/** A layout and what to change in it, for somebody else to show. */
public class RemoteViews implements Parcelable, LayoutInflater.Filter {
  @Target(ElementType.TYPE) @Retention(RetentionPolicy.RUNTIME) public @interface RemoteView {}
  public static class ActionException extends RuntimeException {
    public ActionException(Exception e) { super(e); }
    public ActionException(String message) { super(message); }
  }
  public static final class DrawInstructions { private DrawInstructions() {} }

  public static final String EXTRA_CHECKED = "android.widget.extra.CHECKED", EXTRA_SHARED_ELEMENT_BOUNDS = "android.widget.extra.SHARED_ELEMENT_BOUNDS";
  public static final int MARGIN_LEFT = 0, MARGIN_TOP = 1, MARGIN_RIGHT = 2, MARGIN_BOTTOM = 3, MARGIN_START = 4, MARGIN_END = 5;
  private static final int FILL_IN = -0x7a5000, TEMPLATE = -0x7a5001, ADAPTER_BOUND_KEY = -0x7a5003;

  private interface Action { void to(View root); }
  private static final class Entry {
    final String key;
    final long bytes;
    final Action action;
    Entry(String key, long bytes, Action action) { this.key = key; this.bytes = bytes; this.action = action; }
  }
  private interface At { void to(View v); }
  private interface Value { Object in(Context c); }
  private final String pkg;
  private final int layout, viewId;
  private int light;
  private boolean darkText;
  private long bitmapBytes;
  private final List<Entry> actions = new ArrayList<>();
  private RemoteViews landscape, portrait;
  private Map<SizeF, RemoteViews> sizes;

  public RemoteViews(String packageName, int layoutId) { this(packageName, layoutId, View.NO_ID); }
  public RemoteViews(String packageName, int layoutId, int viewId) { pkg = packageName; layout = layoutId; this.viewId = viewId; }
  public RemoteViews(RemoteViews landscape, RemoteViews portrait) {
    this(both(landscape, portrait).pkg, portrait.layout, portrait.viewId);
    this.landscape = landscape;
    this.portrait = portrait;
  }
  private static RemoteViews both(RemoteViews a, RemoteViews b) {
    if (a == null || b == null) throw new IllegalArgumentException("Both RemoteViews must be non-null");
    if (!java.util.Objects.equals(a.pkg, b.pkg)) throw new IllegalArgumentException("Both RemoteViews must share the same package and user");
    return b;
  }
  public RemoteViews(Map<SizeF, RemoteViews> remoteViews) {
    this(first(remoteViews).pkg, first(remoteViews).layout, first(remoteViews).viewId);
    sizes = new HashMap<>(remoteViews);
  }
  private static RemoteViews first(Map<SizeF, RemoteViews> all) {
    if (all.isEmpty()) throw new IllegalArgumentException("The set of RemoteViews cannot be empty");
    RemoteViews least = null;
    float area = Float.MAX_VALUE;
    for (Map.Entry<SizeF, RemoteViews> e : all.entrySet()) { float a = e.getKey().getWidth() * e.getKey().getHeight(); if (least == null || a < area) { least = e.getValue(); area = a; } }
    return least;
  }
  public RemoteViews(RemoteViews src) {
    this(src.pkg, src.layout, src.viewId);
    light = src.light;
    darkText = src.darkText;
    bitmapBytes = src.bitmapBytes;
    actions.addAll(src.actions);
    landscape = src.landscape;
    portrait = src.portrait;
    sizes = src.sizes;
  }
  public RemoteViews(DrawInstructions d) { throw new UnsupportedOperationException("RemoteViews(DrawInstructions)"); }
  public RemoteViews(Parcel parcel) { throw new UnsupportedOperationException("RemoteViews(Parcel)"); }
  public static final Creator<RemoteViews> CREATOR = new Creator<RemoteViews>() {
    @Override public RemoteViews createFromParcel(Parcel p) { return new RemoteViews(p); }
    @Override public RemoteViews[] newArray(int n) { return new RemoteViews[n]; }
  };
  @Deprecated @Override public RemoteViews clone() { return new RemoteViews(this); }
  @Override public int describeContents() { return 0; }
  @Override public void writeToParcel(Parcel out, int flags) { throw new UnsupportedOperationException("RemoteViews.writeToParcel"); }

  public String getPackage() { return pkg; }
  public int getLayoutId() { return darkText && light != 0 ? light : layout; }
  public int getViewId() { return viewId; }
  public void setLightBackgroundLayoutId(int id) { light = id; }
  public void mergeRemoteViews(RemoteViews other) {
    if (other == null) return;
    for (Entry incoming : other.actions) {
      if (incoming.key != null) {
        int replaced = -1;
        for (int i = 0; i < actions.size(); i++) {
          if (incoming.key.equals(actions.get(i).key)) { replaced = i; break; }
        }
        if (replaced >= 0) {
          actions.set(replaced, incoming);
          continue;
        }
      }
      actions.add(incoming);
    }
    long total = 0;
    for (Entry e : actions) total += e.bytes;
    bitmapBytes = total;
  }
  public int estimateMemoryUsage() { return (int) Math.min(Integer.MAX_VALUE, bitmapBytes); }
  @Override public boolean onLoadClass(Class type) { return type.isAnnotationPresent(RemoteView.class) || type.getName().startsWith("android."); }

  // ---- showing ----

  private RemoteViews chosen(Context c) {
    if (sizes != null) return first(sizes); // no size is known before it is shown
    if (landscape == null) return this;
    return c.getResources().getConfiguration().orientation == Configuration.ORIENTATION_LANDSCAPE ? landscape : portrait;
  }
  private Context context(Context c) {
    if (pkg == null || pkg.equals(c.getPackageName())) return c;
    try { return c.createPackageContext(pkg, Context.CONTEXT_RESTRICTED); }
    catch (android.content.pm.PackageManager.NameNotFoundException e) { android.util.Log.e("RemoteViews", "Package name " + pkg + " not found"); return c; }
  }
  public View apply(Context context, ViewGroup parent) {
    RemoteViews r = chosen(context);
    View v = LayoutInflater.from(context).cloneInContext(r.context(context)).inflate(r.getLayoutId(), parent, false);
    if (r.viewId != View.NO_ID) v.setId(r.viewId);
    for (Entry a : r.actions) a.action.to(v);
    return v;
  }
  public void reapply(Context context, View v) { for (Entry a : chosen(context).actions) a.action.to(v); }

  private void addAction(String key, long bytes, Action action) {
    actions.add(new Entry(key, bytes, action));
    bitmapBytes += bytes;
  }
  private void at(int id, At what) { at(id, null, 0L, what); }
  private void at(int id, String key, long bytes, At what) {
    addAction(key, bytes, root -> { View v = root.findViewById(id); if (v != null) what.to(v); });
  }
  private void set(int id, String method, Class<?> type, Value value) { set(id, method, 0L, type, value); }
  private void set(int id, String method, long bytes, Class<?> type, Value value) {
    at(id, id + ":" + method, bytes, v -> {
      try { v.getClass().getMethod(method, type).invoke(v, value.in(v.getContext())); }
      catch (NoSuchMethodException e) { throw new ActionException("view: " + v.getClass().getName() + " doesn't have method: " + method + "(" + type.getName() + ")"); }
      catch (InvocationTargetException | IllegalAccessException e) { throw new ActionException(e); }
    });
  }
  public void setBitmap(int id, String method, android.graphics.Bitmap v) {
    long bytes = v != null ? v.getAllocationByteCount() : 0L;
    set(id, method, bytes, android.graphics.Bitmap.class, c -> v);
  }
  public void setBlendMode(int id, String method, android.graphics.BlendMode v) { set(id, method, android.graphics.BlendMode.class, c -> v); }
  public void setBoolean(int id, String method, boolean v) { set(id, method, boolean.class, c -> v); }
  public void setBundle(int id, String method, android.os.Bundle v) { set(id, method, android.os.Bundle.class, c -> v); }
  public void setByte(int id, String method, byte v) { set(id, method, byte.class, c -> v); }
  public void setChar(int id, String method, char v) { set(id, method, char.class, c -> v); }
  public void setCharSequence(int id, String method, CharSequence v) { set(id, method, CharSequence.class, c -> v); }
  public void setDouble(int id, String method, double v) { set(id, method, double.class, c -> v); }
  public void setFloat(int id, String method, float v) { set(id, method, float.class, c -> v); }
  public void setIcon(int id, String method, android.graphics.drawable.Icon v) { set(id, method, android.graphics.drawable.Icon.class, c -> v); }
  public void setInt(int id, String method, int v) { set(id, method, int.class, c -> v); }
  public void setIntent(int id, String method, android.content.Intent v) { set(id, method, android.content.Intent.class, c -> v); }
  public void setLong(int id, String method, long v) { set(id, method, long.class, c -> v); }
  public void setShort(int id, String method, short v) { set(id, method, short.class, c -> v); }
  public void setString(int id, String method, String v) { set(id, method, String.class, c -> v); }
  public void setUri(int id, String method, android.net.Uri v) { set(id, method, android.net.Uri.class, c -> v); }
  public void setColorStateList(int id, String method, ColorStateList v) { set(id, method, ColorStateList.class, c -> v); }
  public void setCharSequence(int id, String method, int res) { set(id, method, CharSequence.class, c -> res == 0 ? null : c.getText(res)); }
  public void setCharSequenceAttr(int id, String method, int attr) { set(id, method, CharSequence.class, c -> { TypedArray a = c.obtainStyledAttributes(new int[] {attr}); try { return a.getText(0); } finally { a.recycle(); } }); }
  public void setColor(int id, String method, int res) { set(id, method, int.class, c -> res == 0 ? 0 : c.getColor(res)); }
  public void setColorAttr(int id, String method, int attr) { set(id, method, int.class, c -> { TypedArray a = c.obtainStyledAttributes(new int[] {attr}); try { return a.getColor(0, 0); } finally { a.recycle(); } }); }
  public void setColorInt(int id, String method, int notNight, int night) { set(id, method, int.class, c -> night(c) ? night : notNight); }
  public void setColorStateList(int id, String method, ColorStateList notNight, ColorStateList night) { set(id, method, ColorStateList.class, c -> night(c) ? night : notNight); }
  public void setColorStateList(int id, String method, int res) { set(id, method, ColorStateList.class, c -> res == 0 ? null : c.getColorStateList(res)); }
  public void setColorStateListAttr(int id, String method, int attr) { set(id, method, ColorStateList.class, c -> { TypedArray a = c.obtainStyledAttributes(new int[] {attr}); try { return a.getColorStateList(0); } finally { a.recycle(); } }); }
  public void setIcon(int id, String method, Icon notNight, Icon night) { set(id, method, Icon.class, c -> night(c) ? night : notNight); }
  public void setFloatDimen(int id, String method, int res) { set(id, method, float.class, c -> size(c, 0, res)); }
  public void setFloatDimen(int id, String method, float v, int unit) { set(id, method, float.class, c -> size(c, v, unit, false)); }
  public void setFloatDimenAttr(int id, String method, int attr) { set(id, method, float.class, c -> attr(c, attr)); }
  public void setIntDimen(int id, String method, int res) { set(id, method, int.class, c -> res == 0 ? 0 : c.getResources().getDimensionPixelSize(res)); }
  public void setIntDimen(int id, String method, float v, int unit) { set(id, method, int.class, c -> (int) size(c, v, unit, true)); }
  public void setIntDimenAttr(int id, String method, int attr) { set(id, method, int.class, c -> (int) attr(c, attr)); }
  private static boolean night(Context c) { return (c.getResources().getConfiguration().uiMode & Configuration.UI_MODE_NIGHT_MASK) == Configuration.UI_MODE_NIGHT_YES; }
  private static float size(Context c, int none, int res) { return res == 0 ? none : c.getResources().getDimension(res); }
  private static float size(Context c, float v, int unit, boolean whole) {
    float px = TypedValue.applyDimension(unit, v, c.getResources().getDisplayMetrics());
    if (!whole) return px;
    int n = (int) (px >= 0 ? px + .5f : px - .5f);
    return n != 0 || v == 0 ? n : v > 0 ? 1 : -1;
  }
  private static float attr(Context c, int attr) { TypedArray a = c.obtainStyledAttributes(new int[] {attr}); try { return a.getDimension(0, 0); } finally { a.recycle(); } }

  // ---- by name of what is set ----

  public void addView(int id, RemoteViews nested) {
    RemoteViews copy = nested == null ? null : new RemoteViews(nested);
    long bytes = copy != null ? copy.bitmapBytes : 0L;
    at(id, null, bytes, v -> { if (copy == null) ((ViewGroup) v).removeAllViews(); else ((ViewGroup) v).addView(copy.apply(v.getContext(), (ViewGroup) v)); });
  }
  public void addStableView(int id, RemoteViews nested, int stableId) { addView(id, nested); } // stable ids only save work when a widget is shown again
  public void removeAllViews(int id) { at(id, v -> ((ViewGroup) v).removeAllViews()); }
  public void showNext(int id) { at(id, v -> { if (v instanceof ViewAnimator) ((ViewAnimator) v).showNext(); else set(v, "showNext"); }); }
  public void showPrevious(int id) { at(id, v -> { if (v instanceof ViewAnimator) ((ViewAnimator) v).showPrevious(); else set(v, "showPrevious"); }); }
  private static void set(View v, String method) { try { v.getClass().getMethod(method).invoke(v); } catch (ReflectiveOperationException e) { throw new ActionException(e); } }
  public void setDisplayedChild(int id, int child) { setInt(id, "setDisplayedChild", child); }
  public void setViewVisibility(int id, int v) { setInt(id, "setVisibility", v); }
  public void setTextViewText(int id, CharSequence v) { setCharSequence(id, "setText", v); }
  public void setTextViewTextSize(int id, int units, float size) { at(id, v -> ((TextView) v).setTextSize(units, size)); }
  public void setTextViewCompoundDrawables(int id, int l, int t, int r, int b) { at(id, v -> ((TextView) v).setCompoundDrawablesWithIntrinsicBounds(l, t, r, b)); }
  public void setTextViewCompoundDrawablesRelative(int id, int s, int t, int e, int b) { at(id, v -> ((TextView) v).setCompoundDrawablesRelativeWithIntrinsicBounds(s, t, e, b)); }
  public void setImageViewResource(int id, int res) { setInt(id, "setImageResource", res); }
  public void setImageViewUri(int id, android.net.Uri uri) { setUri(id, "setImageURI", uri); }
  public void setImageViewBitmap(int id, android.graphics.Bitmap b) { setBitmap(id, "setImageBitmap", b); }
  public void setImageViewIcon(int id, Icon icon) { setIcon(id, "setImageIcon", icon); }
  public void setEmptyView(int id, int emptyId) { addAction(id + ":setEmptyView", 0L, root -> { View v = root.findViewById(id); if (v instanceof AdapterView) ((AdapterView<?>) v).setEmptyView(root.findViewById(emptyId)); }); }
  public void setChronometer(int id, long base, String format, boolean started) {
    setLong(id, "setBase", base);
    setString(id, "setFormat", format);
    at(id, v -> { if (started) ((Chronometer) v).start(); else ((Chronometer) v).stop(); });
  }
  public void setChronometerCountDown(int id, boolean down) { setBoolean(id, "setCountDown", down); }
  public void setProgressBar(int id, int max, int progress, boolean indeterminate) { setBoolean(id, "setIndeterminate", indeterminate); if (!indeterminate) { setInt(id, "setMax", max); setInt(id, "setProgress", progress); } }
  public void setTextColor(int id, int color) { setInt(id, "setTextColor", color); }
  public void setScrollPosition(int id, int position) { setInt(id, "smoothScrollToPosition", position); }
  public void setRelativeScrollPosition(int id, int offset) { setInt(id, "smoothScrollByOffset", offset); }
  public void setViewPadding(int id, int l, int t, int r, int b) { at(id, v -> v.setPadding(l, t, r, b)); }
  public void setViewPadding(int id, float l, float t, float r, float b, int unit) { at(id, v -> { Context c = v.getContext(); v.setPadding((int) size(c, l, unit, true), (int) size(c, t, unit, true), (int) size(c, r, unit, true), (int) size(c, b, unit, true)); }); }
  public void setContentDescription(int id, CharSequence v) { setCharSequence(id, "setContentDescription", v); }
  public void setAccessibilityTraversalBefore(int id, int next) { setInt(id, "setAccessibilityTraversalBefore", next); }
  public void setAccessibilityTraversalAfter(int id, int next) { setInt(id, "setAccessibilityTraversalAfter", next); }
  public void setLabelFor(int id, int labeled) { setInt(id, "setLabelFor", labeled); }
  public void setAppWidgetEventTag(int id, int tag) {} // names a view in the host's usage reports
  public void setCompoundButtonChecked(int id, boolean on) { at(id, v -> ((CompoundButton) v).setChecked(on)); }
  public void setRadioGroupChecked(int id, int checked) { at(id, v -> ((RadioGroup) v).check(checked)); }
  public void setOnStylusHandwritingPendingIntent(int id, PendingIntent p) {} // the device has no stylus

  private interface Px { float of(Context c); }
  private void layout(int id, Px size, int side) {
    at(id, v -> {
      ViewGroup.LayoutParams lp = v.getLayoutParams();
      if (lp == null) return;
      int px = (int) size.of(v.getContext());
      if (side == -1) lp.width = px; else if (side == -2) lp.height = px;
      else if (!(lp instanceof ViewGroup.MarginLayoutParams)) return;
      else {
        ViewGroup.MarginLayoutParams m = (ViewGroup.MarginLayoutParams) lp;
        switch (side) { case MARGIN_LEFT: m.leftMargin = px; break; case MARGIN_TOP: m.topMargin = px; break; case MARGIN_RIGHT: m.rightMargin = px; break; case MARGIN_BOTTOM: m.bottomMargin = px; break; case MARGIN_START: m.setMarginStart(px); break; default: m.setMarginEnd(px); }
      }
      v.setLayoutParams(lp);
    });
  }
  private static Px given(float v, int unit) { return c -> v == -1 || v == -2 ? v : size(c, v, unit, true); }
  private static Px dimen(int res) { return c -> size(c, 0, res); }
  public void setViewLayoutWidth(int id, float v, int unit) { layout(id, given(v, unit), -1); }
  public void setViewLayoutWidthDimen(int id, int res) { layout(id, dimen(res), -1); }
  public void setViewLayoutWidthAttr(int id, int attr) { layout(id, c -> attr(c, attr), -1); }
  public void setViewLayoutHeight(int id, float v, int unit) { layout(id, given(v, unit), -2); }
  public void setViewLayoutHeightDimen(int id, int res) { layout(id, dimen(res), -2); }
  public void setViewLayoutHeightAttr(int id, int attr) { layout(id, c -> attr(c, attr), -2); }
  public void setViewLayoutMargin(int id, int type, float v, int unit) { layout(id, c -> size(c, v, unit, true), type); }
  public void setViewLayoutMarginDimen(int id, int type, int res) { layout(id, dimen(res), type); }
  public void setViewLayoutMarginAttr(int id, int type, int attr) { layout(id, c -> attr(c, attr), type); }
  private void round(int id, Px size) {
    at(id, v -> {
      float r = size.of(v.getContext());
      v.setOutlineProvider(new android.view.ViewOutlineProvider() { @Override public void getOutline(View w, android.graphics.Outline o) { o.setRoundRect(0, 0, w.getWidth(), w.getHeight(), r); } });
      v.setClipToOutline(true);
    });
  }
  public void setViewOutlinePreferredRadius(int id, float v, int unit) { round(id, c -> size(c, v, unit, false)); }
  public void setViewOutlinePreferredRadiusDimen(int id, int res) { round(id, dimen(res)); }
  public void setViewOutlinePreferredRadiusAttr(int id, int attr) { round(id, c -> attr(c, attr)); }

  // ---- taps ----

  public static class RemoteResponse {
    private PendingIntent pending;
    private Intent fill;
    public static RemoteResponse fromPendingIntent(PendingIntent p) { RemoteResponse r = new RemoteResponse(); r.pending = p; return r; }
    public static RemoteResponse fromFillInIntent(Intent i) { RemoteResponse r = new RemoteResponse(); r.fill = i; return r; }
    public RemoteResponse addSharedElement(int viewId, String name) { return this; } // switches between activities are not animated here
    private void send(View v, PendingIntent p, Intent with) {
      try { v.getContext().startIntentSender(p.getIntentSender(), with, Intent.FLAG_ACTIVITY_NEW_TASK, Intent.FLAG_ACTIVITY_NEW_TASK, 0); }
      catch (IntentSender.SendIntentException e) { android.util.Log.e("RemoteViews", "Cannot send pending intent: ", e); }
    }
    private void click(View v, Intent more) {
      if (pending != null) { send(v, pending, more); return; }
      for (View up = v; up != null; up = up.getParent() instanceof View ? (View) up.getParent() : null) {
        Object t = up.getTag(TEMPLATE_KEY);
        if (t instanceof PendingIntent) { Intent with = new Intent(fill); if (more != null) with.putExtras(more); send(v, (PendingIntent) t, with); return; }
      }
      android.util.Log.e("RemoteViews", "Attempting setOnClickFillInIntent without calling setPendingIntentTemplate on parent.");
    }
  }
  private static final int TEMPLATE_KEY = 0x7f7a5001;
  public void setOnClickPendingIntent(int id, PendingIntent p) { setOnClickResponse(id, p == null ? null : RemoteResponse.fromPendingIntent(p)); }
  public void setOnClickFillInIntent(int id, Intent fill) { setOnClickResponse(id, RemoteResponse.fromFillInIntent(fill)); }
  public void setPendingIntentTemplate(int id, PendingIntent p) { at(id, v -> v.setTag(TEMPLATE_KEY, p)); }
  public void setOnClickResponse(int id, RemoteResponse r) { at(id, v -> { if (r == null) { v.setOnClickListener(null); v.setClickable(false); } else v.setOnClickListener(x -> r.click(x, null)); }); }
  public void setOnCheckedChangeResponse(int id, RemoteResponse r) {
    at(id, v -> ((CompoundButton) v).setOnCheckedChangeListener(r == null ? null : (b, on) -> r.click(b, new Intent().putExtra(EXTRA_CHECKED, on))));
  }

  // ---- lists ----

  public static final class RemoteCollectionItems implements Parcelable {
    private final List<Long> ids = new ArrayList<>();
    private final List<RemoteViews> views = new ArrayList<>();
    private boolean stable;
    private int types;
    private RemoteCollectionItems() {}
    public int getItemCount() { return ids.size(); }
    public long getItemId(int i) { return ids.get(i); }
    public RemoteViews getItemView(int i) { return views.get(i); }
    public boolean hasStableIds() { return stable; }
    public int getViewTypeCount() { return types; }
    @Override public int describeContents() { return 0; }
    @Override public void writeToParcel(Parcel out, int flags) { throw new UnsupportedOperationException("RemoteCollectionItems.writeToParcel"); }
    public static final class Builder {
      private final RemoteCollectionItems r = new RemoteCollectionItems();
      public Builder addItem(long id, RemoteViews view) {
        if (view == null) throw new NullPointerException();
        r.ids.add(id);
        r.views.add(view);
        return this;
      }
      public Builder setHasStableIds(boolean v) { r.stable = v; return this; }
      public Builder setViewTypeCount(int v) { r.types = v; return this; }
      public RemoteCollectionItems build() {
        java.util.Set<Integer> layouts = new java.util.HashSet<>();
        for (RemoteViews v : r.views) layouts.add(v.getLayoutId());
        if (r.types < 1) r.types = Math.max(1, layouts.size());
        if (r.types < layouts.size()) throw new IllegalArgumentException("View type count is set to " + r.types + ", but the collection contains " + layouts.size() + " different layout ids");
        return r;
      }
    }
  }
  public void setRemoteAdapter(int id, RemoteCollectionItems items) {
    at(id, v -> {
      BaseAdapter adapter = new BaseAdapter() {
        @Override public int getCount() { return items.getItemCount(); }
        @Override public Object getItem(int i) { return null; }
        @Override public long getItemId(int i) { return items.getItemId(i); }
        @Override public boolean hasStableIds() { return items.hasStableIds(); }
        @Override public View getView(int i, View old, ViewGroup parent) { return items.getItemView(i).apply(parent.getContext(), parent); }
      };
      if (v instanceof ListView) ((ListView) v).setAdapter(adapter); else if (v instanceof GridView) ((GridView) v).setAdapter(adapter); else throw new ActionException("Cannot call setRemoteAdapter on a view which is not an AdapterView");
    });
  }
  private static final int ADAPTER_REFRESH_KEY = 0x7f7a5002;
  private static final int ADAPTER_INTENT_KEY = 0x7f7a5003;
  @Deprecated public void setRemoteAdapter(int id, Intent intent) {
    Intent copy = intent == null ? null : new Intent(intent);
    at(id, id + ":setRemoteAdapter", 0L, v -> {
      if (!(v instanceof ListView) && !(v instanceof GridView))
        throw new ActionException("Cannot call setRemoteAdapter on a view which is not an AdapterView");
      if (copy == null) return;
      Object prev = v.getTag(ADAPTER_INTENT_KEY);
      if (prev instanceof Intent && ((Intent) prev).filterEquals(copy)) return;
      v.setTag(ADAPTER_INTENT_KEY, copy);
      Context app = v.getContext().getApplicationContext();
      final RemoteViewsService.RemoteViewsFactory[] holder = new RemoteViewsService.RemoteViewsFactory[1];
      final BaseAdapter[] adapterHolder = new BaseAdapter[1];
      final boolean[] pendingRefresh = new boolean[1];
      final boolean[] unbound = new boolean[1];
      Runnable refresh = () -> {
        if (holder[0] != null && adapterHolder[0] != null) {
          holder[0].onDataSetChanged();
          adapterHolder[0].notifyDataSetChanged();
        } else {
          pendingRefresh[0] = true;
        }
      };
      v.setTag(ADAPTER_REFRESH_KEY, refresh);
      android.content.ServiceConnection conn = new android.content.ServiceConnection() {
        @Override public void onServiceConnected(android.content.ComponentName name, android.os.IBinder service) {
          if (unbound[0] || !(service instanceof RemoteViewsService.Local)) return;
          RemoteViewsService.RemoteViewsFactory factory = ((RemoteViewsService.Local) service).factory;
          if (factory == null) return;
          factory.onCreate();
          factory.onDataSetChanged();
          holder[0] = factory;
          BaseAdapter adapter = new BaseAdapter() {
            @Override public int getCount() { return factory.getCount(); }
            @Override public Object getItem(int i) { return null; }
            @Override public long getItemId(int i) { return factory.getItemId(i); }
            @Override public boolean hasStableIds() { return factory.hasStableIds(); }
            @Override public int getViewTypeCount() { return Math.max(1, factory.getViewTypeCount()); }
            @Override public View getView(int i, View old, ViewGroup parent) {
              RemoteViews rv = factory.getViewAt(i);
              if (rv == null) rv = factory.getLoadingView();
              return rv != null ? rv.apply(parent.getContext(), parent) : new View(parent.getContext());
            }
          };
          adapterHolder[0] = adapter;
          if (v instanceof ListView) ((ListView) v).setAdapter(adapter);
          else ((GridView) v).setAdapter(adapter);
          if (pendingRefresh[0]) {
            pendingRefresh[0] = false;
            factory.onDataSetChanged();
            adapter.notifyDataSetChanged();
          }
        }
        @Override public void onServiceDisconnected(android.content.ComponentName name) {
          holder[0] = null;
        }
      };
      v.addOnAttachStateChangeListener(new View.OnAttachStateChangeListener() {
        @Override public void onViewAttachedToWindow(View view) {}
        @Override public void onViewDetachedFromWindow(View view) {
          if (unbound[0]) return;
          unbound[0] = true;
          v.setTag(ADAPTER_INTENT_KEY, null);
          if (holder[0] != null) {
            holder[0].onDestroy();
            holder[0] = null;
          }
          try { app.unbindService(conn); } catch (IllegalArgumentException ignored) {}
        }
      });
      app.bindService(copy, conn, Context.BIND_AUTO_CREATE);
    });
  }
  @Deprecated public void setRemoteAdapter(int widget, int id, Intent intent) { setRemoteAdapter(id, intent); }
}
