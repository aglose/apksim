package dev.apksim.art;

import static dev.apksim.art.Framework.*;

import dev.apksim.ArtManifest;
import dev.apksim.art.Vm.Obj;
import java.util.*;
import java.util.concurrent.atomic.AtomicReference;

/** One activity on the stack: its window and the Activity calls about windows, input, menus and content. */
final class Screen {
  private static final String CONTEXT = "Landroid/content/Context;", ITEM = "Landroid/view/MenuItem;", MENU = "Landroid/view/Menu;",
      SETTINGS = "Landroid/view/WindowManager$LayoutParams;", MODE = "Landroid/view/ActionMode;", CALLBACK = "Landroid/view/ActionMode$Callback;",
      BUNDLE = "Landroid/os/Bundle;", STATE = "android:viewHierarchyState";
  final Framework fw;
  final Vm vm;
  final Obj activity;
  final Lifecycle lifecycle;
  NativeActivity nativeActivity;
  Obj base;
  final PhoneWindow window;
  Obj intent;
  final Obj launched; // what started it, which starts it again whatever setIntent said since
  AppTask task;
  AppTask.Border border;
  boolean answers; // started for a result, or to give another's
  boolean dockOverlays;
  Obj backDispatcher, component, taskDescription, mediaController;
  Object title;
  int label;
  String parentActivity;
  int theme;
  String[] permissionRequest;
  int permissionCode;
  int request = -1, result;
  Obj resultData;
  ArtManifest.Info info;
  Screen caller;
  int processId, peerToken;
  Obj remote; // process Binder, only on the hub's stand-in
  boolean remoteEnded, remoteTransparent;
  Screen parent; // an embedded activity lives in a parent's content, outside the task stack
  AtomicReference<Screen> place = new AtomicReference<>(this); // the one there now, for all that were made again one after the other; null once it has ended
  final ArrayDeque<Framework.Result> results = new ArrayDeque<>();
  boolean leaving, noHistory, wantsFocus;
  Boolean outsideFinishes; // unless set, the theme decides
  Boolean showWhenLocked, inheritShowWhenLocked; // and here the manifest
  Integer orientation;
  int keyMode;
  int volumeStream = Integer.MIN_VALUE;
  Object retained;
  Obj saved; // what onSaveInstanceState wrote when the activity stopped
  boolean forgotten; // made again as after the end of the process
  boolean finishing, started, resumed, recreate, ended;

  private Obj token;
  /** What the window manager knows the activity by. */
  Obj token() {
    if (token == null) { token = vm.allocate("Landroid/os/Binder;"); token.data = this; }
    return token;
  }

  /** Whether one of the activity's windows may take input. */
  void windowFocus(boolean value) {
    wantsFocus = value;
    fw.windows.refocus();
  }

  /** This one, or the one in its place since it was made again: what calls an activity may have kept the old one. */
  Screen now() {
    Screen now = place.get();
    return now == null ? this : now;
  }

  /** Whether both are one activity, made again in between. Only the same one will do once it has been, and another thread may not know of that yet. */
  boolean is(Screen other) { return place == other.place; }

  /** The same for a call that ends it, which a device does to the new one. The result is the one that this one has set. */
  Screen ending() {
    Screen now = now();
    if (now == this) return this;
    finishing = true;
    if (!now.finishing) {
      now.result = result;
      now.resultData = resultData;
    }
    return now;
  }

  void finish() { fw.finish(List.of(this)); }

  /** It is finishing from now on. Whether {@link Framework#finish} is to take it off the stack: not if it was finishing before, and an embedded one goes with its parent. */
  boolean finishes() {
    if (finishing) return false;
    if (vm.bundles != null && vm.threads.isMain()) vm.bundles.finishing(vm, this); // else as it is destroyed
    resultData = Intents.copy(resultData);
    if (result == -1 && intent != null && "android.appwidget.action.APPWIDGET_CONFIGURE".equals(Intents.of(intent).action)) {
      Obj source = resultData != null ? resultData : intent;
      int id = (int) vm.call(source, "getIntExtra", "(Ljava/lang/String;I)I", "appWidgetId", 0);
      if (id != 0) vm.callStatic("Landroid/appwidget/AppWidgetManager;", "configured", "(I)V", id);
    }
    finishing = true;
    if (parent != null) parent.finish();
    return parent == null;
  }

  Screen(Framework fw, Obj activity, Obj intent) {
    this.fw = fw;
    vm = fw.vm;
    this.activity = activity;
    if (fw.manifest != null) {
      ArtManifest.Info info = fw.manifest.component(false, name());
      if (info != null) {
        theme = info.theme();
        label = info.label();
        title = info.literal("label");
        parentActivity = info.parentActivityName();
      }
      if (label == 0 && title == null && fw.manifest.appInfo() != null) {
        label = fw.manifest.appInfo().label();
        title = fw.manifest.appInfo().literal("label");
      }
      if (theme == 0 && fw.manifest.appInfo() != null) theme = fw.manifest.appInfo().theme();
    }
    Themes.set(activity, theme);
    // A helper launched from the test package has its own Application. The instrumentation
    // monitor still sees it, but the target application's callbacks do not.
    lifecycle = new Lifecycle(vm, activity, Launches.ofTest(fw, name()) ? java.util.List.of() : fw.applicationCallbacks);
    this.intent = launched = intent;
    activity.data = this;
    window = PhoneWindow.make(vm, activity, this, null);
    window.callback = activity;
    window.params.type = 1;
    if (info() != null) window.params.softInputMode = info().number("windowSoftInputMode", 0);
  }
  private ArtManifest.Info info() { return fw.manifest == null ? null : fw.manifest.component(false, name()); }

  /** The activity a context belongs to, or the one in front for a context of the application. */
  static Screen of(Vm vm, Obj context) {
    Screen s = Launches.screen(context);
    if (s == null) s = vm.framework.stack.peek();
    if (s == null) throw new Vm.Thrown(new IllegalStateException("Unable to add window: no activity is running"));
    return s;
  }

  String name() { return activity.type.substring(1, activity.type.length() - 1).replace('/', '.'); }

  /** Whether what is behind this activity shows through. */
  boolean translucent() {
    if (remote != null) return remoteTransparent;
    // Both APKs use package id 0x7f. A helper activity's theme belongs to the test APK.
    if (info != null && Launches.ofTest(fw, name())) {
      Resources resources = vm.instrumentation.test;
      int style = info.theme();
      if (style == 0) style = vm.instrumentation.manifest.appInfo().theme();
      return windowFlag(resources, style, A.windowIsFloating) || windowFlag(resources, style, A.windowIsTranslucent);
    }
    Attrs a = new Attrs(vm, activity, null, 0, 0);
    return a.b(A.windowIsTranslucent, false) || a.b(A.windowIsFloating, false);
  }

  private static boolean windowFlag(Resources resources, int style, int key) {
    Resources.Value flag = resources.style(style, key);
    if (flag != null && flag.type() == 1) flag = resources.resolve(flag.data(), 0);
    return flag != null && flag.type() == 18 && flag.data() != 0;
  }

  /** Whether it may be over the lock screen: setShowWhenLocked or the manifest says so, or a window's FLAG_SHOW_WHEN_LOCKED. */
  boolean showsWhenLocked() { return manifestFlag(showWhenLocked, "showWhenLocked") || asks(0x00080000); }
  boolean inheritsShowWhenLocked() { return manifestFlag(inheritShowWhenLocked, "inheritShowWhenLocked"); }
  private boolean manifestFlag(Boolean set, String name) { return set != null ? set : info() != null && info().flag(name, false); }

  /** Whether one of its windows, its dialogs' too, has this flag. */
  boolean asks(int flag) {
    if ((window.params.flags & flag) != 0) return true;
    for (Win w : fw.windows.all) if (w.owner == this && w.params.type < 1000 && (w.params.flags & flag) != 0) return true;
    return false;
  }

  private boolean clientVisible = true, serverVisible;

  private void updateVisibility() {
    if (serverVisible && clientVisible) window.show();
    else if (window.win != null) window.win.show(false);
  }

  /** The window goes to or from the screen with the activity. */
  void shown(boolean on) {
    serverVisible = on;
    updateVisibility();
    for (Win w : List.copyOf(fw.windows.all)) if (w.owner == this && w != window.win && w.params.type < 2000) w.show(on);
    fw.invalidate();
  }

  void closeWindows() {
    Broadcasts.of(vm).destroyed(activity);
    window.close();
    for (Win w : List.copyOf(fw.windows.all)) if (w.owner == this) fw.windows.remove(w);
  }

  /** Whether Back goes to the window's callbacks here, and not to onBackPressed: the manifest or the target SDK says so. */
  boolean platformBack() { return fw.manifest != null && fw.manifest.platformBack(activity.type); }
  void back() {
    if (backDispatcher != null && platformBack() && Backs.invoke(vm, backDispatcher)) return;
    if (platformBack()) { if (!lifecycle.back() && !fw.behind.backed(this)) finish(); }
    else vm.call(activity, "onBackPressed", "()V");
  }

  private Object title() {
    if (title == null && label != 0) title = vm.resources.text(label);
    return title;
  }
  private void title(Object value) {
    title = value;
    vm.call(activity, "onTitleChanged", "(Ljava/lang/CharSequence;I)V", value, 0);
  }


  Object invoke(String owner, String name, String descriptor, Obj self, Object[] a) {
    String method = name + descriptor;
    switch (method) {
      case "requestPermissions([Ljava/lang/String;I)V" -> {
        String[] requested = ((String[]) a[0]).clone();
        int code = (int) a[1];
        // Only one request may be in flight. Even a repeated request from the recreated
        // activity gets an empty result, while the original stays with its new owner.
        if (permissionRequest == null) {
          permissionRequest = requested;
          permissionCode = code;
          fw.prompts.requestPermissions(this);
        } else {
          fw.loopers.postMain(() -> vm.call(activity, "onRequestPermissionsResult",
              "(I[Ljava/lang/String;[I)V", code, new String[0], new int[0]));
        }
      }
      case "onRequestPermissionsResult(I[Ljava/lang/String;[I)V" -> {}
      case "getComponentName()Landroid/content/ComponentName;" -> {
        if (component == null) component = Component.peer(new Component(fw.context.pkg, info == null ? name() : info.name()));
        return component;
      }
      case "getOnBackInvokedDispatcher()" + Backs.TYPE -> {
        if (backDispatcher == null) backDispatcher = Backs.make(vm);
        return backDispatcher;
      }

      // Window and content
      case "getWindow()" + PhoneWindow.TYPE -> { return window.peer; }
      case "getWindowManager()Landroid/view/WindowManager;" -> { return window.getWindowManager(); }
      case "getLayoutInflater()" + Layouts.INFLATER -> { return Layouts.from(vm, activity); }
      case "setVisible(Z)V" -> {
        clientVisible = (int) a[0] != 0;
        updateVisibility();
      }
      case "setContentView(I)V" -> window.setContentView((int) a[0]);
      case "setContentView(" + VIEW + ")V" -> window.setContentView(view(a[0]));
      case "setContentView(" + VIEW + Group.PARAMS + ")V" -> window.setContentView(view(a[0]), (Lp) ((Obj) a[1]).data);
      case "addContentView(" + VIEW + Group.PARAMS + ")V" -> window.addContentView(view(a[0]), (Lp) ((Obj) a[1]).data);
      case "findViewById(I)" + VIEW -> { View v = window.findViewById((int) a[0]); return v == null ? null : v.peer; }
      case "requireViewById(I)" + VIEW -> {
        Object v = vm.call(activity, "findViewById", "(I)" + VIEW, a);
        if (v == null) throw new Vm.Thrown(new IllegalArgumentException("ID does not reference a View inside this Activity"));
        return v;
      }
      case "getCurrentFocus()" + VIEW -> { View v = window.getCurrentFocus(); return v == null ? null : v.peer; }
      case "hasWindowFocus()Z" -> { return bit(window.win != null && window.win.focused); }
      case "requestWindowFeature(I)Z" -> { return bit(window.requestFeature((int) a[0])); }
      case "setTheme(I)V" -> {
        theme = (int) a[0];
        Themes.set(self, theme);
      }
      case "getThemeResId()I" -> { return theme != 0 ? theme : Themes.style(vm, self); }
      case "getTitle()Ljava/lang/CharSequence;" -> { return title(); }
      case "getTitleColor()I" -> { return 0; }
      case "setTitle(Ljava/lang/CharSequence;)V" -> title(a[0]);
      case "setTitle(I)V" -> vm.call(activity, "setTitle", "(Ljava/lang/CharSequence;)V", vm.resources.text((int) a[0]));
      case "setTitleColor(I)V" -> window.setTitleColor((int) a[0]);
      case "setTaskDescription(Landroid/app/ActivityManager$TaskDescription;)V" -> taskDescription = (Obj) a[0];
      case "setFinishOnTouchOutside(Z)V" -> outsideFinishes = (int) a[0] != 0;
      case "onWindowAttributesChanged(" + SETTINGS + ")V", "onContentChanged()V", "onWindowFocusChanged(Z)V", "onAttachedToWindow()V",
           "onDetachedFromWindow()V", "onPointerCaptureChanged(Z)V" -> {}
      case "onCreateView(Ljava/lang/String;" + CONTEXT + "Landroid/util/AttributeSet;)" + VIEW -> { return null; }
      case "onCreateView(" + VIEW + "Ljava/lang/String;" + CONTEXT + "Landroid/util/AttributeSet;)" + VIEW -> {
        if ("fragment".equals(a[1])) return vm.call(lifecycle.manager(), "inflate", "(" + VIEW + CONTEXT + "Landroid/util/AttributeSet;)" + VIEW, a[0], a[2], a[3]);
        return vm.call(activity, "onCreateView", "(Ljava/lang/String;" + CONTEXT + "Landroid/util/AttributeSet;)" + VIEW, a[1], a[2], a[3]);
      }

      // Input
      case "dispatchTouchEvent" + Widget.MOTION -> {
        if (((Motion) ((Obj) a[0]).data).masked() == 0) vm.call(activity, "onUserInteraction", "()V");
        if (window.superDispatchTouchEvent((Motion) ((Obj) a[0]).data)) return 1;
        return vm.call(activity, "onTouchEvent", Widget.MOTION, a);
      }
      case "dispatchGenericMotionEvent" + Widget.MOTION -> {
        vm.call(activity, "onUserInteraction", "()V");
        if (window.superDispatchGenericMotionEvent((Motion) ((Obj) a[0]).data)) return 1;
        return vm.call(activity, "onGenericMotionEvent", Widget.MOTION, a);
      }
      case "dispatchTrackballEvent" + Widget.MOTION, "onTouchEvent" + Widget.MOTION, "onGenericMotionEvent" + Widget.MOTION, "onTrackballEvent" + Widget.MOTION -> { return 0; }
      case "dispatchKeyEvent(" + EVENT + ")Z" -> {
        Keys e = (Keys) ((Obj) a[0]).data;
        vm.call(activity, "onUserInteraction", "()V");
        if (window.superDispatchKeyEvent(e)) return 1;
        return bit(e.dispatch(activity, window.win == null || window.decor == null ? null : window.decor.getKeyDispatcherState(), activity));
      }
      case "dispatchKeyShortcutEvent(" + EVENT + ")Z" -> {
        vm.call(activity, "onUserInteraction", "()V");
        Keys e = (Keys) ((Obj) a[0]).data;
        return window.superDispatchKeyShortcutEvent(e) ? 1 : vm.call(activity, "onKeyShortcut", "(I" + EVENT + ")Z", e.code, e.peer);
      }
      case "onKeyShortcut(I" + EVENT + ")Z", "onKeyLongPress(I" + EVENT + ")Z", "onKeyMultiple(II" + EVENT + ")Z" -> { return 0; }
      case "onKeyDown(I" + EVENT + ")Z" -> {
        if ((int) a[0] == 4) { ((Keys) ((Obj) a[1]).data).startTracking(); return 1; }
        if ((int) a[0] == 82 && window.bar != null) { window.bar.toggleOverflow(); return 1; }
        return keyMode == 0 ? 0 : bit(window.performPanelShortcut(0, (int) a[0], (Keys) ((Obj) a[1]).data, 2)); // 2: always close the panel
      }
      case "onKeyUp(I" + EVENT + ")Z" -> {
        Keys e = (Keys) ((Obj) a[1]).data;
        if ((int) a[0] != 4 || e.isCanceled()) return 0;
        vm.call(activity, "onBackPressed", "()V");
        return 1;
      }
      case "dispatchPopulateAccessibilityEvent(Landroid/view/accessibility/AccessibilityEvent;)Z" -> {
        Beans.set((Obj) a[0], "className", self.type.substring(1, self.type.length() - 1).replace('/', '.'));
        Beans.set((Obj) a[0], "packageName", fw.context.pkg);
        return 0;
      }

      // Menus, bars and action modes
      case "onCreatePanelView(I)" + VIEW -> { return null; }
      case "onCreatePanelMenu(I" + MENU + ")Z" -> {
        if ((int) a[0] != 0) return 0;
        int show = (int) vm.call(activity, "onCreateOptionsMenu", "(" + MENU + ")Z", a[1]);
        return show | lifecycle.createMenu(a[1], vm.call(activity, "getMenuInflater", "()Landroid/view/MenuInflater;"));
      }
      case "onPreparePanel(I" + VIEW + MENU + ")Z" -> {
        return (int) a[0] == 0 ? (int) vm.call(activity, "onPrepareOptionsMenu", "(" + MENU + ")Z", a[2]) | lifecycle.prepareMenu(a[2]) : 1;
      }
      case "onMenuOpened(I" + MENU + ")Z", "onPrepareOptionsMenu(" + MENU + ")Z", "onCreateOptionsMenu(" + MENU + ")Z" -> { return 1; }
      case "onOptionsItemSelected(" + ITEM + ")Z", "onContextItemSelected(" + ITEM + ")Z" -> { return 0; }
      case "onMenuItemSelected(I" + ITEM + ")Z" -> {
        if ((int) a[0] == 6) return bit((int) vm.call(activity, "onContextItemSelected", "(" + ITEM + ")Z", a[1]) != 0 || lifecycle.selected(a[1], true));
        if ((int) a[0] != 0) return 0;
        if ((int) vm.call(activity, "onOptionsItemSelected", "(" + ITEM + ")Z", a[1]) != 0 || lifecycle.selected(a[1], false)) return 1;
        return (int) vm.call(a[1], "getItemId", "()I") == 0x0102002c && window.bar != null && parentActivity != null
            ? vm.call(activity, "onNavigateUp", "()Z") : 0;
      }
      case "onPanelClosed(I" + MENU + ")V" -> {
        if ((int) a[0] == 0) {
          lifecycle.menuClosed(a[1]);
          vm.call(activity, "onOptionsMenuClosed", "(" + MENU + ")V", a[1]);
        }
        else if ((int) a[0] == 6) vm.call(activity, "onContextMenuClosed", "(" + MENU + ")V", a[1]);
      }
      case "onOptionsMenuClosed(" + MENU + ")V", "onContextMenuClosed(" + MENU + ")V",
           "onCreateContextMenu(Landroid/view/ContextMenu;" + VIEW + "Landroid/view/ContextMenu$ContextMenuInfo;)V" -> {}
      case "invalidateOptionsMenu()V" -> window.invalidatePanelMenu(0);
      case "openOptionsMenu()V" -> window.openPanel(0, null);
      case "closeOptionsMenu()V" -> window.closePanel(0);
      case "closeContextMenu()V" -> window.closePanel(6);
      case "registerForContextMenu(" + VIEW + ")V" -> ((Widget) view(a[0])).setOnCreateContextMenuListener(activity);
      case "unregisterForContextMenu(" + VIEW + ")V" -> ((Widget) view(a[0])).setOnCreateContextMenuListener(null);
      case "openContextMenu(" + VIEW + ")V" -> vm.call(a[0], "showContextMenu", "()Z");
      case "getMenuInflater()Landroid/view/MenuInflater;" -> { return Menus.Inflater.make(vm, activity); }
      case "getActionBar()Landroid/app/ActionBar;" -> { window.install(); return window.bar == null ? null : window.bar.peer(); }
      case "setActionBar(Landroid/widget/Toolbar;)V" -> {
        window.install();
        if (window.bar != null && window.bar.container != null)
          throw new Vm.Thrown(new IllegalStateException("This Activity already has an action bar supplied by the window decor. Do not request Window.FEATURE_ACTION_BAR and set android:windowActionBar to false in your theme to use a Toolbar instead."));
        window.bar = a[0] == null ? null : Bars.Platform.over(window, (Bars) view(a[0]));
        if (window.bar != null) { window.bar.title(title() == null ? "" : title()); window.bar.invalidate(); }
      }
      case "startActionMode(" + CALLBACK + ")" + MODE -> { return window.getDecorView() instanceof Widget w ? w.startActionMode((Obj) a[0]) : null; }
      case "startActionMode(" + CALLBACK + "I)" + MODE -> { return window.getDecorView() instanceof Widget w ? w.startActionMode((Obj) a[0], (int) a[1]) : null; }
      case "onWindowStartingActionMode(" + CALLBACK + ")" + MODE, "onWindowStartingActionMode(" + CALLBACK + "I)" + MODE -> { return null; }
      case "onActionModeStarted(" + MODE + ")V", "onActionModeFinished(" + MODE + ")V" -> {}

      case "runOnUiThread(Ljava/lang/Runnable;)V" -> fw.loopers.runOnUiThread(a[0]);
      case "getParentActivityIntent()Landroid/content/Intent;" -> {
        return parentActivity == null ? null : Intents.explicit(fw.context.pkg, parentActivity);
      }
      case "attachBaseContext(" + CONTEXT + ")V" -> base = (Obj) a[0];
      case "getBaseContext()" + CONTEXT -> { return base; }
      case "onRetainNonConfigurationInstance()Ljava/lang/Object;" -> { return null; }
      case "getLastNonConfigurationInstance()Ljava/lang/Object;" -> { return retained; }
      case "getFragmentManager()Landroid/app/FragmentManager;" -> { return lifecycle.manager(); }
      case "getIntent()Landroid/content/Intent;" -> { return intent; }
      case "setIntent(Landroid/content/Intent;)V" -> intent = (Obj) a[0];
      case "recreate()V" -> { if (!finishing) { recreate = true; vm.wakeMain(); } }
      case "finish()V" -> finish();
      case "onBackPressed()V" -> { if (!lifecycle.back() && !fw.behind.backed(this)) finish(); }
      case "setResult(I)V", "setResult(ILandroid/content/Intent;)V" -> {
        if (!finishing) {
          result = (int) a[0];
          resultData = a.length == 1 ? null : (Obj) a[1];
        }
      }
      case "onSaveInstanceState(" + BUNDLE + ")V" -> {
        vm.call(a[0], "putBundle", "(Ljava/lang/String;" + BUNDLE + ")V", STATE, window.saveHierarchyState());
        lifecycle.save((Obj) a[0]);
      }
      case "onRestoreInstanceState(" + BUNDLE + ")V" -> {
        if (vm.call(a[0], "getBundle", "(Ljava/lang/String;)" + BUNDLE, STATE) instanceof Obj views) window.restoreHierarchyState(views);
      }
      case "onActivityResult(IILandroid/content/Intent;)V" -> {}
      case "reportFullyDrawn()V" -> {}
      case "isDestroyed()Z" -> { return bit(lifecycle.destroyed); }
      case "isFinishing()Z" -> { return bit(finishing); }
      case "isChangingConfigurations()Z" -> { return bit(recreate); }
      case "onCreate(" + BUNDLE + ")V" -> lifecycle.restore((Obj) a[0]);
      case "onStart()V", "onRestart()V", "onResume()V", "onPause()V",
           "onStop()V", "onDestroy()V", "onNewIntent(Landroid/content/Intent;)V" -> {}
      case "onTitleChanged(Ljava/lang/CharSequence;I)V" -> window.setTitle(a[0]);
      case "onPostCreate(" + BUNDLE + ")V" -> {
        if (title() != null) vm.call(activity, "onTitleChanged", "(Ljava/lang/CharSequence;I)V", title(), 0);
      }
      default -> { return fw.context(owner, method, self, a); }
    }
    return null;
  }
}
