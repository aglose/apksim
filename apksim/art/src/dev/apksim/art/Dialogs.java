package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import java.util.ArrayList;
import java.util.List;
import java.util.function.BiConsumer;
import java.util.function.IntFunction;

/** android.app.Dialog. */
class Dialogs implements Hosts.Attached {
  static final String TYPE = "Landroid/app/Dialog;", FACE = "(Landroid/content/DialogInterface;)V";
  static final String BUNDLE = "(Landroid/os/Bundle;)V";
  final Vm vm;
  final Obj peer;
  Obj context, activity;
  PhoneWindow window;
  boolean cancelable = true, outside = true, created, showing, cancelled;
  Object onCancel, onDismiss, onShow, onKey;
  private Obj back;

  Dialogs(Vm vm, Obj peer) { this.vm = vm; this.peer = peer; }
  @Override public Obj peer() { return peer; }

  void init(Obj context) { init(context, 0); }
  void init(Obj context, int theme) { start(context, theme, A.dialogTheme); }
  void init(Obj context, boolean cancelable, Object listener) { init(context, 0); this.cancelable = cancelable; onCancel = listener; }
  final void start(Obj context, int theme, int attr) {
    if (theme == 0) {
      Resources.Value v = Themes.of(vm, context).attribute(vm.resources, attr);
      if (v != null && v.type() == 1) theme = v.data();
    }
    if (theme == 0 && attr == A.alertDialogTheme)
      theme = vm.framework.context.nightMode == 2 ? A.Theme_DeviceDefault_Dialog_Alert : A.Theme_DeviceDefault_Light_Dialog_Alert;
    this.context = Guest.themed(vm, context, theme);
    Screen screen = Screen.of(vm, context);
    window = PhoneWindow.make(vm, this.context, screen, this);
    window.callback = peer;
    window.params.type = 2;
    window.params.gravity = 17;
  }

  Obj getContext() { return context; }
  PhoneWindow getWindow() { return window; }
  Obj getLayoutInflater() { return window.getLayoutInflater(); }
  Obj getActionBar() { window.install(); return window.bar == null ? null : window.bar.peer(); }
  void setOwnerActivity(Obj a) { activity = a; }
  Obj getOwnerActivity() { return activity; }
  int getVolumeControlStream() { return window.volume; }
  void setVolumeControlStream(int v) { window.volume = v; }

  void create() { if (!created) { created = true; vm.call(peer, "onCreate", BUNDLE, (Object) null); } }
  void onCreate(Obj state) {}
  void onStart() {}
  void onStop() {}
  void show() {
    if (showing) {
      if (window.decor != null) window.decor.setVisibility(0);
      if (window.win != null) window.win.show(true);
      return;
    }
    cancelled = false;
    create();
    vm.call(peer, "onStart", "()V");
    window.show();
    showing = true;
    if (onShow != null) vm.framework.loopers.postMain(() -> { if (onShow != null) vm.call(onShow, "onShow", FACE, peer); });
  }
  void hide() {
    if (window.decor != null) window.decor.setVisibility(8);
    if (window.win != null) window.win.show(false);
  }
  boolean isShowing() { return showing && window.decor != null && window.decor.visibility == 0; }
  void dismiss() {
    if (!vm.threads.isMain()) { vm.framework.loopers.postMain(this::close); return; }
    close();
  }
  private void close() {
    if (!showing) return;
    showing = false;
    window.close();
    vm.call(peer, "onStop", "()V");
    if (onDismiss != null) vm.framework.loopers.postMain(() -> vm.call(onDismiss, "onDismiss", FACE, peer));
  }
  void cancel() {
    if (!cancelled && onCancel != null) { cancelled = true; vm.framework.loopers.postMain(() -> vm.call(onCancel, "onCancel", FACE, peer)); }
    vm.call(peer, "dismiss", "()V");
  }
  /** A touch outside the window. */
  void outside() {
    if (outside && cancelable && showing) vm.call(peer, "cancel", "()V");
  }

  void setCancelable(boolean v) { cancelable = v; }
  void setCanceledOnTouchOutside(boolean v) { if (v) cancelable = true; outside = v; }
  void setOnCancelListener(Object o) { onCancel = o; }
  void setOnDismissListener(Object o) { onDismiss = o; }
  void setOnShowListener(Object o) { onShow = o; }
  void setOnKeyListener(Object o) { onKey = o; }
  void setCancelMessage(Obj m) { onCancel = m == null ? null : Guest.callback("Landroid/content/DialogInterface$OnCancelListener;", (n, a) -> send(m)); }
  void setDismissMessage(Obj m) { onDismiss = m == null ? null : Guest.callback("Landroid/content/DialogInterface$OnDismissListener;", (n, a) -> send(m)); }
  final Object send(Obj m) { vm.call(vm.callStatic("Landroid/os/Message;", "obtain", "(Landroid/os/Message;)Landroid/os/Message;", m), "sendToTarget", "()V"); return null; }

  void setContentView(int id) { window.setContentView(id); }
  @Hosts.Sig("(Landroid/view/View;)") void setContentView(View v) { window.setContentView(v); }
  void setContentView(View v, Lp lp) { window.setContentView(v, lp); }
  void addContentView(View v, Lp lp) { window.addContentView(v, lp); }
  View findViewById(int id) { return window.findViewById(id); }
  View requireViewById(int id) { return window.requireViewById(id); }
  View getCurrentFocus() { return window.getCurrentFocus(); }
  void setTitle(int id) { vm.call(peer, "setTitle", "(Ljava/lang/CharSequence;)V", vm.call(context, "getText", "(I)Ljava/lang/CharSequence;", id)); }
  @Hosts.Sig("(Ljava/lang/CharSequence;)") void setTitle(Object v) { window.setTitle(v); }
  boolean requestWindowFeature(int id) { return window.requestFeature(id); }
  void setFeatureDrawable(int f, Obj d) { window.setFeatureDrawable(f, d); }
  void setFeatureDrawableResource(int f, int id) { window.setFeatureDrawableResource(f, id); }
  void setFeatureDrawableUri(int f, Obj u) { window.setFeatureDrawableUri(f, u); }
  void setFeatureDrawableAlpha(int f, int a) { window.setFeatureDrawableAlpha(f, a); }
  void takeKeyEvents(boolean v) {}

  Obj getOnBackInvokedDispatcher() { if (back == null) back = Backs.make(vm); return back; }
  void onBackPressed() { if (cancelable) vm.call(peer, "cancel", "()V"); }
  Obj backs() { return back; }
  /** Back, from a key or the gesture. */
  void back() {
    if (back != null && window.win.owner.platformBack() && Backs.invoke(vm, back)) return;
    vm.call(peer, "onBackPressed", "()V");
  }

  boolean dispatchTouchEvent(Motion e) { return window.superDispatchTouchEvent(e) || (int) vm.call(peer, "onTouchEvent", Widget.MOTION, e.peer) != 0; }
  boolean onTouchEvent(Motion e) {
    if (cancelable && showing && outside && e.masked() == 0
        && (window.decor == null || !window.decor.pointIn(e.x(), e.y(), 0))) {
      vm.call(peer, "cancel", "()V");
      return true;
    }
    return false;
  }
  boolean dispatchGenericMotionEvent(Motion e) { return window.superDispatchGenericMotionEvent(e); }
  boolean onGenericMotionEvent(Motion e) { return false; }
  boolean dispatchTrackballEvent(Motion e) { return false; }
  boolean onTrackballEvent(Motion e) { return false; }
  boolean dispatchKeyShortcutEvent(Keys e) {
    return window.superDispatchKeyShortcutEvent(e) || (int) vm.call(peer, "onKeyShortcut", "(I" + Widget.KEY + ")Z", e.code, e.peer) != 0;
  }
  boolean onKeyShortcut(int code, Keys e) { return false; }
  boolean dispatchPopulateAccessibilityEvent(Obj e) { return false; }
  boolean dispatchKeyEvent(Keys e) {
    if (onKey != null && (int) vm.call(onKey, "onKey", "(Landroid/content/DialogInterface;ILandroid/view/KeyEvent;)Z", peer, e.code, e.peer) != 0) return true;
    if (window.superDispatchKeyEvent(e)) return true;
    return e.dispatch(peer, window.decor == null ? null : window.decor.getKeyDispatcherState(), peer);
  }
  boolean onKeyDown(int code, Keys e) { if (code == 4) { e.startTracking(); return true; } return false; }
  boolean onKeyUp(int code, Keys e) { if ((code == 4 || code == 111) && !e.isCanceled()) { back(); return true; } return false; }
  boolean onKeyLongPress(int code, Keys e) { return false; }
  boolean onKeyMultiple(int code, int n, Keys e) { return false; }

  void onContentChanged() {}
  void onWindowFocusChanged(boolean v) {}
  void onWindowAttributesChanged(Lp.Window v) {}
  void onAttachedToWindow() {}
  void onDetachedFromWindow() {}
  View onCreatePanelView(int f) { return null; }
  boolean onCreatePanelMenu(int f, Obj menu) { return f == 0 && (int) vm.call(peer, "onCreateOptionsMenu", "(Landroid/view/Menu;)Z", menu) != 0; }
  boolean onPreparePanel(int f, View v, Obj menu) { return f != 0 || (int) vm.call(peer, "onPrepareOptionsMenu", "(Landroid/view/Menu;)Z", menu) != 0; }
  boolean onMenuOpened(int f, Obj menu) { return true; }
  boolean onMenuItemSelected(int f, Obj item) { return false; }
  void onPanelClosed(int f, Obj menu) {}
  boolean onCreateOptionsMenu(Obj menu) { return true; }
  boolean onPrepareOptionsMenu(Obj menu) { return true; }
  boolean onOptionsItemSelected(Obj item) { return false; }
  void onOptionsMenuClosed(Obj menu) {}
  void openOptionsMenu() { window.openPanel(0, null); }
  void closeOptionsMenu() { window.closePanel(0); }
  void invalidateOptionsMenu() { window.invalidatePanelMenu(0); }
  void onCreateContextMenu(Obj menu, View v, Obj info) {}
  boolean onContextItemSelected(Obj item) { return false; }
  void registerForContextMenu(View v) { ((Widget) v).setOnCreateContextMenuListener(peer); }
  void unregisterForContextMenu(View v) { ((Widget) v).setOnCreateContextMenuListener(null); }
  void openContextMenu(View v) { ((Widget) v).showContextMenu(); }
  boolean onSearchRequested() { return false; }
  boolean onSearchRequested(Obj e) { return false; }
  Obj getSearchEvent() { return null; }
  void onActionModeStarted(Obj m) {}
  void onActionModeFinished(Obj m) {}
  Obj onWindowStartingActionMode(Obj callback) { return null; }
  Obj onWindowStartingActionMode(Obj callback, int type) { return null; }
  Obj onSaveInstanceState() {
    Obj out = vm.construct(Extras.BUNDLE);
    vm.call(out, "putBoolean", "(Ljava/lang/String;Z)V", "android:dialogShowing", showing ? 1 : 0);
    vm.call(out, "putBundle", "(Ljava/lang/String;Landroid/os/Bundle;)V", "android:dialogHierarchy", window.saveHierarchyState());
    return out;
  }
  void onRestoreInstanceState(Obj state) {
    Obj views = (Obj) vm.call(state, "getBundle", "(Ljava/lang/String;)Landroid/os/Bundle;", "android:dialogHierarchy");
    if (views == null) return;
    create();
    window.restoreHierarchyState(views);
    if ((int) vm.call(state, "getBoolean", "(Ljava/lang/String;)Z", "android:dialogShowing") != 0) vm.call(peer, "show", "()V");
  }

  // ---------------------------------------------------------------- alerts

  private static final String CLICK = "(Landroid/content/DialogInterface;I)V";

  /** What a builder collects. */
  static final class Contents {
    Object title, message;
    Obj icon;
    View customTitle, custom;
    int customLayout;
    final Object[] labels = new Object[3], clicks = new Object[3]; // positive, negative, neutral
    IntFunction<Object> items;
    int itemCount, checked = -1;
    boolean single, multi;
    boolean[] marks;
    Obj adapter, cursor;
    BiConsumer<Alert, Integer> pick;
    Object multiListener, itemSelected;
  }

  static class Alert extends Dialogs {
    Contents c = new Contents();
    private Text titleText, messageText;
    private Image iconView;
    private final Text[] buttons = new Text[3];
    private Lists.Rows list;
    // ProgressDialog
    private final boolean waiting;
    private Progress bar;
    private int style, max = 100, progress, secondary;
    private boolean indeterminate = true;
    private Text percent, number;

    Alert(Vm vm, Obj peer) { super(vm, peer); waiting = Widget.platformType(vm, peer.type).endsWith("ProgressDialog;"); }
    @Override void init(Obj context, int theme) {
      if (theme >= 1 && theme <= 5) theme = theme == 2 || theme == 4 ? A.Theme_DeviceDefault_Dialog_Alert : A.Theme_DeviceDefault_Light_Dialog_Alert;
      start(context, theme, A.alertDialogTheme);
      window.requestFeature(1);
    }

    static Obj show(Vm vm, Obj context, Object title, Object message) { return show(vm, context, title, message, false, false, null); }
    static Obj show(Vm vm, Obj context, Object title, Object message, boolean indeterminate) { return show(vm, context, title, message, indeterminate, false, null); }
    static Obj show(Vm vm, Obj context, Object title, Object message, boolean indeterminate, boolean cancelable) { return show(vm, context, title, message, indeterminate, cancelable, null); }
    static Obj show(Vm vm, Obj context, Object title, Object message, boolean indeterminate, boolean cancelable, Object onCancel) {
      Obj d = vm.allocate("Landroid/app/ProgressDialog;");
      vm.call(d, "<init>", "(Landroid/content/Context;)V", context);
      Alert a = (Alert) d.data;
      a.setTitle(title);
      a.setMessage(message);
      a.indeterminate = indeterminate;
      a.cancelable = cancelable;
      a.onCancel = onCancel;
      vm.call(d, "show", "()V");
      return d;
    }

    private int themed(int attr) { Resources.Value v = Themes.of(vm, context).attribute(vm.resources, attr); return v != null && v.type() == 1 ? v.data() : 0; }

    /** The theme's own layout of a dialog, with what is set in place and the rest hidden. */
    @Override void onCreate(Obj state) {
      super.onCreate(state);
      if (waiting) progress();
      Attrs look = look();
      window.setContentView(look.res(A.layout, 0));
      Widget customPanel = part("customPanel");
      View own = c.customLayout != 0 ? (View) ((Layouts) getLayoutInflater().data).inflate(c.customLayout, customPanel.peer, false).data : c.custom;
      if (own == null || !takesText(own)) window.params.flags |= 0x20000; // the keyboard stays below a dialog without a text field
      if (own != null) {
        Group box = (Group) window.decor.find(0x0102002b);
        if (own.parent instanceof Group g) g.removeView(own);
        box.addView(own, -1, Views.frame(vm, Lp.MATCH, Lp.MATCH));
      } else customPanel.setVisibility(8);
      Widget topPanel = panel("topPanel", own), contentPanel = panel("contentPanel", own), buttonPanel = panel("buttonPanel", own);

      Scroll scroller = (Scroll) part("scrollView");
      scroller.setFocusable(false);
      messageText = (Text) window.decor.find(0x0102000b);
      list();
      if (c.message != null) {
        messageText.setText(c.message);
        if (movement != null) messageText.setMovementMethod(movement);
      } else {
        messageText.setVisibility(8);
        if (list != null) {
          ((Group) contentPanel).removeAllViews();
          ((Group) contentPanel).addView(list, -1, Views.frame(vm, Lp.MATCH, Lp.MATCH));
          contentPanel.setLayoutParams(Views.linear(vm, Lp.MATCH, 0, 1));
        } else contentPanel.setVisibility(8);
      }

      boolean any = false;
      int[] ids = {0x01020019, 0x0102001a, 0x0102001b};
      for (int i = 0; i < 3; i++) {
        Text b = buttons[i] = (Text) window.decor.find(ids[i]);
        int which = -1 - i;
        b.setOnClickListener(Guest.callback("Landroid/view/View$OnClickListener;", (n, a) -> { press(which); return null; }));
        boolean on = c.labels[i] != null && !c.labels[i].toString().isEmpty();
        if (on) b.setText(c.labels[i]);
        b.setVisibility(on ? 0 : 8);
        any |= on;
      }
      if (!any) {
        buttonPanel.setVisibility(8);
        show("textSpacerNoButtons");
      }

      titleText = (Text) part("alertTitle");
      iconView = (Image) window.decor.find(0x01020006);
      boolean titled = c.title != null && !c.title.toString().isEmpty();
      if (c.customTitle != null) {
        ((Group) topPanel).addView(c.customTitle, 0, Views.linear(vm, Lp.MATCH, Lp.WRAP, 0));
        part("title_template").setVisibility(8);
      } else if (titled && look.b(A.showTitle, true)) {
        titleText.setText(c.title);
        if (c.icon != null) iconView.setImageDrawable(c.icon); else iconView.setVisibility(8);
      } else {
        part("title_template").setVisibility(8);
        iconView.setVisibility(8);
        topPanel.setVisibility(8);
      }
      boolean top = topPanel.visibility != 8;

      if (own != null && list != null) ((Lp.Linear) customPanel.lp).weight = 0;
      if (top) {
        scroller.setClipToPadding(true);
        if (c.message != null || list != null || own != null) show(own == null ? "titleDividerNoCustom" : "titleDivider");
      } else show("textSpacerNoTitle");
      if (list instanceof AlertLayouts.Rows r) r.near(top, any);
      if (own == null) (list != null ? list : scroller).setScrollIndicators((top ? 1 : 0) | (any ? 2 : 0), 3);
    }
    private Object movement;
    private Attrs look() {
      Attrs a = new Attrs(vm, context, null, A.alertDialogStyle, 0);
      if (a.res(A.layout, 0) != 0) return a;
      int fallback = vm.framework.context.nightMode == 2 ? A.Theme_DeviceDefault_Dialog_Alert : A.Theme_DeviceDefault_Light_Dialog_Alert;
      return new Attrs(vm, Guest.themed(vm, context, fallback), null, A.alertDialogStyle, 0);
    }
    private Widget part(String name) { return (Widget) window.decor.find(AlertLayouts.id(vm, name)); }
    /** A panel of this layout, or the one a dialog's own view brings for it: the buttons beside a clock's switch. */
    private Widget panel(String name, View own) {
      View brought = own == null ? null : own.find(AlertLayouts.id(vm, name));
      if (brought == null) return part(name);
      Widget usual = null;
      for (View v : part("parentPanel").children) if (v.id == brought.id) usual = (Widget) v;
      if (usual != null) ((Group) usual.parent).removeView(usual);
      return brought instanceof Box.Stub stub ? (Widget) stub.inflate() : (Widget) brought;
    }
    private void show(String name) { Widget w = part(name); if (w != null) w.setVisibility(0); } // not every layout has each divider
    private boolean takesText(View v) {
      if ((int) vm.call(v.peer, "onCheckIsTextEditor", "()Z") != 0) return true;
      for (View child : v.children) if (takesText(child)) return true;
      return false;
    }

    private void press(int which) {
      Object click = c.clicks[-1 - which];
      if (click instanceof Obj m && m.type.equals("Landroid/os/Message;")) send(m);
      else if (click != null) vm.call(click, "onClick", CLICK, peer, which);
      vm.call(peer, "dismiss", "()V");
    }

    /** The rows to choose from exist before the dialog is on the screen. */
    private Lists.Rows list() {
      if (list != null || c.items == null && c.adapter == null) return list;
      Attrs look = look();
      Layouts inflater = (Layouts) getLayoutInflater().data;
      list = (Lists.Rows) (View) inflater.inflate(look.res(A.listLayout, 0), (View) null);
      int layout = look.res(c.multi ? A.multiChoiceItemLayout : c.single ? A.singleChoiceItemLayout : A.listItemLayout, 0);
      Obj adapter = c.adapter;
      if (adapter == null) {
        adapter = vm.allocate("Landroid/widget/BaseAdapter;");
        adapter.data = new Lists.Base(vm, adapter) {
          int getCount() { return c.itemCount; }
          Object getItem(int i) { return c.items.apply(i); }
          long getItemId(int i) { return i; }
          Object getView(int i, View convert, View parent) {
            Text t = convert != null ? (Text) convert : (Text) inflater.inflate(layout, parent.peer, false).data;
            t.setText(c.items.apply(i));
            return t.peer;
          }
        };
      }
      list.setChoiceMode(c.multi ? 2 : c.single ? 1 : 0);
      list.setAdapter(adapter);
      if (c.marks != null) for (int i = 0; i < c.marks.length; i++) if (c.marks[i]) list.setItemChecked(i, true);
      if (c.checked >= 0) { list.setItemChecked(c.checked, true); list.setSelection(c.checked); }
      list.setOnItemClickListener(Guest.callback("Landroid/widget/AdapterView$OnItemClickListener;", (n, a) -> {
        int i = (int) a[2];
        if (c.multi) {
          boolean on = list.isItemChecked(i);
          if (c.marks != null) c.marks[i] = on;
          if (c.multiListener != null) vm.call(c.multiListener, "onClick", "(Landroid/content/DialogInterface;IZ)V", peer, i, on ? 1 : 0);
        } else {
          if (c.pick != null) c.pick.accept(this, i);
          if (!c.single) vm.call(peer, "dismiss", "()V");
        }
        return null;
      }));
      if (c.itemSelected != null) list.setOnItemSelectedListener(c.itemSelected);
      return list;
    }

    // ---- ProgressDialog ----

    private void progress() {
      c.custom = ((Layouts) getLayoutInflater().data).inflate(look().res(style == 1 ? A.horizontalProgressLayout : A.progressLayout, 0), (View) null);
      bar = (Progress) c.custom.find(0x0102000d);
      if (style == 1) {
        percent = (Text) c.custom.find(AlertLayouts.id(vm, "progress_percent"));
        number = (Text) c.custom.find(AlertLayouts.id(vm, "progress_number"));
      } else {
        waitText = (Text) c.custom.find(0x0102000b);
        waitText.setText(c.message == null ? "" : c.message);
        c.message = null;
      }
      update();
    }
    private Text waitText;
    private void update() {
      if (bar == null) return;
      if (style == 1) bar.setIndeterminate(indeterminateSet && indeterminate);
      bar.setMax(max);
      bar.setProgress(progress);
      bar.setSecondaryProgress(secondary);
      if (percent == null) return;
      boolean counts = !(indeterminateSet && indeterminate);
      percent.setText(!counts || percentFormat == null ? "" : !(percentFormat instanceof Obj format) ? Math.round(100f * progress / Math.max(1, max)) + "%"
          : vm.call(format, "format", "(D)Ljava/lang/String;", Double.doubleToRawLongBits(progress / (double) Math.max(1, max))));
      number.setText(counts && numberFormat != null ? String.format(vm.resources.locale(), numberFormat, progress, max) : "");
    }
    private boolean indeterminateSet;
    void setProgressStyle(int v) { style = v; }
    void setIndeterminate(boolean v) { indeterminate = v; indeterminateSet = true; update(); }
    boolean isIndeterminate() { return bar != null ? bar.indeterminate : indeterminate; }
    void setMax(int v) { max = v; update(); }
    int getMax() { return max; }
    void setProgress(int v) { progress = Math.min(v, max); update(); }
    int getProgress() { return progress; }
    void setSecondaryProgress(int v) { secondary = v; update(); }
    int getSecondaryProgress() { return secondary; }
    void incrementProgressBy(int v) { setProgress(progress + v); }
    void incrementSecondaryProgressBy(int v) { setSecondaryProgress(secondary + v); }
    void setProgressDrawable(Obj d) { create(); if (bar != null) bar.setProgressDrawable(d); }
    void setIndeterminateDrawable(Obj d) { create(); if (bar != null) bar.setIndeterminateDrawable(d); }
    private String numberFormat = "%1d/%2d"; // null shows no numbers
    private Object percentFormat = "%";
    void setProgressNumberFormat(String v) { numberFormat = v; update(); }
    void setProgressPercentFormat(Object v) { percentFormat = v; update(); }

    // ---- AlertDialog ----

    // Once created, a dialog changes the texts it shows. What it did not have then it does not gain, as on a phone.
    @Override void setTitle(Object v) { super.setTitle(v); c.title = v; if (titleText != null) titleText.setText(v); }
    void setMessage(Object v) {
      if (waitText != null) { waitText.setText(v); return; }
      c.message = v;
      if (messageText != null) messageText.setText(v);
    }
    void setMessageMovementMethod(Object v) { movement = v; if (messageText != null) messageText.setMovementMethod(v); }
    void setCustomTitle(View v) { c.customTitle = v; }
    void setView(View v) { c.custom = v; c.customLayout = 0; }
    void setView(View v, int l, int t, int r, int b) { ((Widget) v).setPadding(l, t, r, b); setView(v); }
    void setIcon(int id) { setIcon(id == 0 ? null : Attrs.drawable(vm, Themes.of(vm, context), id)); }
    void setIcon(Obj d) { c.icon = d; if (iconView != null) { iconView.setVisibility(d == null ? 8 : 0); iconView.setImageDrawable(d); } }
    void setIconAttribute(int attr) { setIcon(themed(attr)); }
    @Hosts.Sig("(ILjava/lang/CharSequence;Landroid/content/DialogInterface$OnClickListener;)") void setButton(int which, Object text, Object click) { c.labels[-1 - which] = text; c.clicks[-1 - which] = click; }
    @Hosts.Sig("(ILjava/lang/CharSequence;Landroid/os/Message;)") void setButton(int which, Object text, Obj message) { setButton(which, text, (Object) message); }
    @Hosts.Sig("(ILjava/lang/CharSequence;Landroid/graphics/drawable/Drawable;Landroid/content/DialogInterface$OnClickListener;)") void setButton(int which, Object text, Obj icon, Object click) { setButton(which, text, click); }
    @Hosts.Sig("(Ljava/lang/CharSequence;Landroid/content/DialogInterface$OnClickListener;)") void setButton(Object text, Object click) { setButton(-1, text, click); }
    @Hosts.Sig("(Ljava/lang/CharSequence;Landroid/content/DialogInterface$OnClickListener;)") void setButton2(Object text, Object click) { setButton(-2, text, click); }
    @Hosts.Sig("(Ljava/lang/CharSequence;Landroid/content/DialogInterface$OnClickListener;)") void setButton3(Object text, Object click) { setButton(-3, text, click); }
    View getButton(int which) { return which < 0 && which > -4 ? buttons[-1 - which] : null; }
    View getListView() { return list(); }
  }

  static final class Builder implements Hosts.Attached {
    private static final String TEXT = "(Ljava/lang/CharSequence;Landroid/content/DialogInterface$OnClickListener;)";
    private final Vm vm;
    private final Obj peer;
    private Obj context;
    private int theme;
    private final Contents c = new Contents();
    private boolean cancelable = true;
    boolean modal; // a touch outside does not close it
    private Object onCancel, onDismiss, onKey;
    Builder(Vm vm, Obj peer) { this.vm = vm; this.peer = peer; }
    @Override public Obj peer() { return peer; }
    static Builder make(Vm vm, Obj context) {
      Obj peer = vm.allocate("Landroid/app/AlertDialog$Builder;");
      vm.call(peer, "<init>", "(Landroid/content/Context;)V", context);
      return (Builder) peer.data;
    }
    void init(Obj context) { init(context, 0); }
    void init(Obj context, int theme) {
      this.theme = theme;
      if (theme == 0) { Resources.Value v = Themes.of(vm, context).attribute(vm.resources, A.alertDialogTheme); if (v != null && v.type() == 1) this.theme = v.data(); }
      if (this.theme == 0) this.theme = vm.framework.context.nightMode == 2 ? A.Theme_DeviceDefault_Dialog_Alert : A.Theme_DeviceDefault_Light_Dialog_Alert;
      this.context = Guest.themed(vm, context, this.theme);
      base = context;
    }
    private Obj base;
    Obj getContext() { return context; }
    private Object words(int id) { return vm.call(context, "getText", "(I)Ljava/lang/CharSequence;", id); }
    Builder setTitle(int id) { return setTitle(words(id)); }
    @Hosts.Sig("(Ljava/lang/CharSequence;)") Builder setTitle(Object v) { c.title = v; return this; }
    Builder setCustomTitle(View v) { c.customTitle = v; return this; }
    Builder setMessage(int id) { return setMessage(words(id)); }
    @Hosts.Sig("(Ljava/lang/CharSequence;)") Builder setMessage(Object v) { c.message = v; return this; }
    Builder setIcon(int id) { return setIcon(id == 0 ? null : Attrs.drawable(vm, Themes.of(vm, context), id)); }
    Builder setIcon(Obj d) { c.icon = d; return this; }
    Builder setIconAttribute(int attr) { Resources.Value v = Themes.of(vm, context).attribute(vm.resources, attr); return setIcon(v == null || v.type() != 1 ? 0 : v.data()); }
    private Builder button(int i, Object text, Object click) { c.labels[i] = text; c.clicks[i] = click; return this; }
    Builder setPositiveButton(int id, Object click) { return button(0, words(id), click); }
    @Hosts.Sig(TEXT) Builder setPositiveButton(Object v, Object click) { return button(0, v, click); }
    Builder setNegativeButton(int id, Object click) { return button(1, words(id), click); }
    @Hosts.Sig(TEXT) Builder setNegativeButton(Object v, Object click) { return button(1, v, click); }
    Builder setNeutralButton(int id, Object click) { return button(2, words(id), click); }
    @Hosts.Sig(TEXT) Builder setNeutralButton(Object v, Object click) { return button(2, v, click); }
    Builder setCancelable(boolean v) { cancelable = v; return this; }
    Builder setOnCancelListener(Object o) { onCancel = o; return this; }
    Builder setOnDismissListener(Object o) { onDismiss = o; return this; }
    Builder setOnKeyListener(Object o) { onKey = o; return this; }
    private Object[] array(int id) { return (Object[]) vm.resources.lookup(null, "getTextArray(I)[Ljava/lang/CharSequence;", new Object[]{id}); }
    private Builder list(Object[] items, Object click) { return choices(i -> items[i], items.length, -1, click == null ? null : (d, i) -> vm.call(click, "onClick", CLICK, d.peer, i)); }
    Builder choices(IntFunction<Object> items, int n, int checked, BiConsumer<Alert, Integer> pick) {
      c.items = items;
      c.itemCount = n;
      c.checked = checked;
      c.single = checked >= 0;
      c.pick = pick;
      return this;
    }
    Builder setItems(int id, Object click) { return list(array(id), click); }
    Builder setItems(Object[] items, Object click) { return list(items, click); }
    Builder setAdapter(Obj adapter, Object click) { c.adapter = adapter; c.pick = click == null ? null : (d, i) -> vm.call(click, "onClick", CLICK, d.peer, i); return this; }
    Builder setSingleChoiceItems(int id, int checked, Object click) { return setSingleChoiceItems(array(id), checked, click); }
    Builder setSingleChoiceItems(Object[] items, int checked, Object click) { list(items, click); c.checked = checked; c.single = true; return this; }
    @Hosts.Sig("(Landroid/widget/ListAdapter;ILandroid/content/DialogInterface$OnClickListener;)") Builder setSingleChoiceItems(Obj adapter, int checked, Object click) { setAdapter(adapter, click); c.checked = checked; c.single = true; return this; }
    Builder setMultiChoiceItems(int id, boolean[] checked, Object click) { return setMultiChoiceItems(array(id), checked, click); }
    Builder setMultiChoiceItems(Object[] items, boolean[] checked, Object click) { list(items, null); c.multi = true; c.marks = checked; c.multiListener = click; return this; }
    Builder setOnItemSelectedListener(Object o) { c.itemSelected = o; return this; }
    Builder setView(View v) { c.custom = v; return this; }
    Builder setView(int id) { c.customLayout = id; return this; }
    Builder setView(View v, int l, int t, int r, int b) { ((Widget) v).setPadding(l, t, r, b); return setView(v); }
    Builder setInverseBackgroundForced(boolean v) { return this; }
    Builder setRecycleOnMeasureEnabled(boolean v) { return this; }
    Obj create() {
      Obj d = vm.allocate("Landroid/app/AlertDialog;");
      Alert a = new Alert(vm, d);
      d.data = a;
      a.init(base, theme);
      a.c = c;
      a.cancelable = cancelable;
      a.outside = cancelable && !modal;
      a.onCancel = onCancel;
      a.onDismiss = onDismiss;
      a.onKey = onKey;
      return d;
    }
    Obj show() { Obj d = create(); vm.call(d, "show", "()V"); return d; }
  }
}
