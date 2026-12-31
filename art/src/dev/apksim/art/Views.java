package dev.apksim.art;

import dev.apksim.art.Vm.Obj;

/** Host-side construction of platform views, and which host class backs each platform type. */
final class Views {
  private Views() {}

  static <T extends Widget> T make(Vm vm, String type, Obj context, Class<T> as) {
    Obj peer = vm.allocate(type);
    vm.call(peer, "<init>", "(Landroid/content/Context;)V", context);
    return as.cast(peer.data);
  }
  static <T extends Widget> T make(Vm vm, String type, Obj context, int attr, int style, Class<T> as) {
    Obj peer = vm.allocate(type);
    vm.call(peer, "<init>", "(Landroid/content/Context;Landroid/util/AttributeSet;II)V", context, null, attr, style);
    return as.cast(peer.data);
  }
  static Lp.Frame frame(Vm vm, int w, int h) { return frame(vm, w, h, -1); }
  static Lp.Frame frame(Vm vm, int w, int h, int gravity) {
    Lp.Frame lp = Lp.make(vm, "Landroid/widget/FrameLayout$LayoutParams;", Lp.Frame.class);
    lp.width = w;
    lp.height = h;
    lp.gravity = gravity;
    return lp;
  }
  static Lp.Linear linear(Vm vm, int w, int h, float weight) {
    Lp.Linear lp = Lp.make(vm, "Landroid/widget/LinearLayout$LayoutParams;", Lp.Linear.class);
    lp.width = w;
    lp.height = h;
    lp.weight = weight;
    return lp;
  }

  static {
    String v = "Landroid/view/", w = "Landroid/widget/";
    Hosts.host(v + "View;", Widget.class);
    Hosts.host(v + "ViewGroup;", Group.class);
    Hosts.host(WinRoot.TYPE, WinRoot.class);
    Hosts.host(KeyTracking.TYPE, KeyTracking.class);
    Hosts.host(v + "ViewGroup$LayoutParams;", Lp.class);
    Hosts.host(v + "ViewGroup$MarginLayoutParams;", Lp.Margin.class);
    Hosts.host(w + "FrameLayout$LayoutParams;", Lp.Frame.class);
    Hosts.host(w + "LinearLayout$LayoutParams;", Lp.Linear.class);
    Hosts.host(w + "RadioGroup$LayoutParams;", Lp.Radio.class);
    Hosts.host(w + "TableLayout$LayoutParams;", Lp.Table.class);
    Hosts.host(w + "TableRow$LayoutParams;", Lp.Row.class);
    Hosts.host(w + "RelativeLayout$LayoutParams;", Lp.Relative.class);
    Hosts.host(w + "AbsListView$LayoutParams;", Lp.ListItem.class);
    Hosts.host(w + "Gallery$LayoutParams;", Lp.class);
    Hosts.host(w + "GridLayout$LayoutParams;", GridBox.Params.class);
    Hosts.host(w + "Toolbar$LayoutParams;", Lp.ToolbarParams.class);
    Hosts.host(w + "ActionMenuView$LayoutParams;", Lp.Linear.class);
    Hosts.host("Landroid/app/ActionBar$LayoutParams;", Lp.Bar.class);
    Hosts.host(v + "WindowManager$LayoutParams;", Lp.Window.class);
    Hosts.host(PhoneWindow.TYPE, PhoneWindow.class);
    Hosts.host(FocusFinders.TYPE, FocusFinders.class);
    Hosts.host(Motion.TYPE, Motion.class);
    Hosts.host(Motion.Velocity.TYPE, Motion.Velocity.class);
    Hosts.host(Keys.TYPE, Keys.class);
    Hosts.host(KeyMap.TYPE, KeyMap.class);
    Hosts.host(Gestures.Detector.TYPE, Gestures.Detector.class);
    Hosts.host(Gestures.Scale.TYPE, Gestures.Scale.class);
    Hosts.host(Gestures.Detector.SIMPLE, Gestures.Simple.class);
    Hosts.host(Gestures.Scale.SIMPLE, Gestures.SimpleScale.class);
    Hosts.host(Received.TYPE, Received.class);
    Hosts.host(Received.BUILDER, Received.Builder.class);
    Hosts.host("Landroid/text/Editable$Factory;", TextMethods.Editables.class);
    Hosts.host("Landroid/text/Spannable$Factory;", TextMethods.Spannables.class);
    Hosts.host(Observers.TYPE, Observers.class);
    Hosts.host(v + "ViewOverlay;", Overlay.class);
    Hosts.host(v + "ViewGroupOverlay;", Overlay.class);
    Hosts.host(w + "FrameLayout;", Box.Frame.class);
    Hosts.host(w + "LinearLayout;", Box.Linear.class);
    Hosts.host(w + "RelativeLayout;", Box.Relative.class);
    Hosts.host(w + "TableLayout;", Box.Table.class);
    Hosts.host(w + "TableRow;", Box.Row.class);
    Hosts.host(w + "AbsoluteLayout;", Box.Absolute.class);
    Hosts.host(w + "GridLayout;", GridBox.class);
    Hosts.host(w + "Space;", Box.Space.class);
    Hosts.host(v + "ViewStub;", Box.Stub.class);
    Hosts.host(w + "ViewAnimator;", Box.Flip.class);
    Hosts.host(w + "ViewSwitcher;", Box.Flip.class);
    Hosts.host(w + "ViewFlipper;", Box.Flip.class);
    Hosts.host(w + "TextSwitcher;", Box.Flip.class);
    Hosts.host(w + "ImageSwitcher;", Box.Flip.class);
    Hosts.host(w + "ScrollView;", Scroll.class);
    Hosts.host(w + "HorizontalScrollView;", Scroll.class);
    Hosts.host(w + "TextView;", Text.class);
    Hosts.host(w + "EditText;", Text.Edit.class);
    Hosts.host(w + "AutoCompleteTextView;", Text.Complete.class);
    Hosts.host(w + "MultiAutoCompleteTextView;", Text.Complete.class);
    Hosts.host(w + "Button;", Text.class);
    Hosts.host(w + "Chronometer;", Text.Chrono.class);
    Hosts.host(w + "TextClock;", Text.Clock.class);
    Hosts.host(w + "CheckedTextView;", Buttons.CheckedText.class);
    Hosts.host(w + "CompoundButton;", Buttons.Compound.class);
    Hosts.host(w + "CheckBox;", Buttons.Compound.class);
    Hosts.host(w + "RadioButton;", Buttons.Radio.class);
    Hosts.host(w + "ToggleButton;", Buttons.Toggle.class);
    Hosts.host(w + "Switch;", Buttons.Switch.class);
    Hosts.host(w + "RadioGroup;", Buttons.RadioBox.class);
    Hosts.host(w + "ImageView;", Image.class);
    Hosts.host(w + "ImageButton;", Image.class);
    Hosts.host(w + "QuickContactBadge;", ContactBadge.class);
    Hosts.host(w + "ProgressBar;", Progress.class);
    Hosts.host(w + "AbsSeekBar;", Progress.Seek.class);
    Hosts.host(w + "SeekBar;", Progress.Seek.class);
    Hosts.host(w + "RatingBar;", Progress.Rating.class);
    Hosts.host(w + "AdapterView;", Lists.Adapted.class);
    Hosts.host(w + "AbsSpinner;", Lists.Spin.class);
    Hosts.host(w + "Spinner;", Lists.Spin.class);
    Hosts.host(w + "AbsListView;", Lists.Rows.class);
    Hosts.host(w + "ListView;", Lists.Rows.class);
    Hosts.host(w + "ExpandableListView;", Lists.Rows.class);
    Hosts.host(w + "GridView;", Lists.Rows.class);
    Hosts.host(w + "Toolbar;", Bars.class);
    Hosts.host(w + "ActionMenuView;", Bars.Actions.class);
    Hosts.host(SurfaceHosts.TYPE, SurfaceHosts.class);
    Hosts.host(SurfaceHosts.PARAMS, SurfaceHosts.Params.class);
    Hosts.host(SurfaceHosts.PACKAGE, SurfaceHosts.Package.class);
    Hosts.host(v + "SurfaceView;", Surfaces.Surface.class);
    Hosts.host(v + "TextureView;", Surfaces.Texture.class);
    Hosts.host("Landroid/opengl/GLSurfaceView;", Surfaces.Surface.class);
    Hosts.host("Landroid/webkit/WebView;", Web.class);
    Hosts.host("Landroid/app/LocalActivityManager;", LocalActivities.class);
    Hosts.host("Landroid/app/Dialog;", Dialogs.class);
    Hosts.host("Landroid/app/AlertDialog;", Dialogs.Alert.class);
    Hosts.host("Landroid/app/AlertDialog$Builder;", Dialogs.Builder.class);
    Hosts.host("Landroid/app/ProgressDialog;", Dialogs.Alert.class);
    Hosts.host("Landroid/widget/Toast;", Popups.Toast.class);
    Hosts.host("Landroid/widget/PopupWindow;", Popups.class);
    Hosts.host(Popups.DECOR, Popups.Holder.class);
    Hosts.host("Landroid/widget/ListPopupWindow;", Popups.Rows.class);
    Hosts.host("Landroid/widget/PopupMenu;", Popups.Menu.class);
    Hosts.host(Menus.MENU, Menus.class);
    Hosts.host(Menus.SUB, Menus.class);
    Hosts.host(Menus.CONTEXT, Menus.class);
    Hosts.host(Menus.ITEM, Menus.Item.class);
    Hosts.host("Landroid/view/MenuInflater;", Menus.Inflater.class);
    Hosts.host("Landroid/app/ActionBar;", Bars.Platform.class);
    Hosts.host("Landroid/view/ActionMode;", ActionModes.class);
    Hosts.host(Layouts.INFLATER, Layouts.class);
    Animators.hosts();
    Drags.hosts();
    Magnifiers.hosts();
    Hosts.host("Landroid/graphics/HardwareRenderer;", SurfaceRenderer.class);
    Hosts.host(SurfaceRenderer.REQUEST, SurfaceRenderer.Request.class);
    PixelCopies.hosts();
    Reveals.hosts();
    Web.hosts();
    TextMethods.hosts();
    Hosts.host(Backs.TYPE, Backs.class);
    Hosts.host(GridBox.SPEC, GridBox.Spec.class);
    Animations.hosts();
    Lists.hosts();
    LayoutTransitions.hosts();
    Scrollers.hosts();
  }
  static void hosts() {}
}
