package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import java.awt.Graphics2D;
import java.awt.Rectangle;
import java.awt.geom.AffineTransform;
import java.util.ArrayList;
import java.util.List;

/**
 * android.view.View. Method names, parameters and callback order are Android's, and DEX calls reach them through
 * {@link Hosts}. Methods starting with v dispatch to the guest's override when the view's class has one.
 * Bounds l, t, r and b are relative to the parent. The inherited left and top are window positions for
 * input, screenshots and nodes, refreshed by {@link #locate}.
 */
class Widget extends Traits implements Hosts.Peer {
  static final String CANVAS = "(Landroid/graphics/Canvas;)V", MOTION = "(Landroid/view/MotionEvent;)Z";
  static final String INSETS = "Landroid/view/WindowInsets;", KEY = "Landroid/view/KeyEvent;";
  public static final int[] EMPTY_STATE_SET = {}, ENABLED_STATE_SET = {0x0101009e}, FOCUSED_STATE_SET = {0x0101009c}, SELECTED_STATE_SET = {0x010100a1},
      PRESSED_STATE_SET = {0x010100a7}, WINDOW_FOCUSED_STATE_SET = {0x0101009d}, ENABLED_FOCUSED_STATE_SET = {0x0101009e, 0x0101009c},
      ENABLED_SELECTED_STATE_SET = {0x0101009e, 0x010100a1}, ENABLED_WINDOW_FOCUSED_STATE_SET = {0x0101009e, 0x0101009d},
      FOCUSED_SELECTED_STATE_SET = {0x0101009c, 0x010100a1}, PRESSED_ENABLED_STATE_SET = {0x010100a7, 0x0101009e}, PRESSED_FOCUSED_STATE_SET = {0x010100a7, 0x0101009c};
  static final int VISIBLE = 0, INVISIBLE = 4, GONE = 8;
  static final int EXACTLY = 1 << 30, AT_MOST = 2 << 30, MODE = 3 << 30;

  Lp lp;
  int l, t, r, b;
  int measuredState;
  private int oldWidthSpec = Integer.MIN_VALUE, oldHeightSpec = Integer.MIN_VALUE;
  boolean forceLayout = true, layoutRequired, laidOut, drawDirty = true, childDirty = true;
  boolean fading; // kept on the screen while a transition hides it
  float tx, ty, tz, scaleXf = 1, scaleYf = 1, rotX, rotY, alphaF = 1, transitionAlpha = 1, pivotXf, pivotYf, elev;
  boolean pivotSet;
  float cameraDistance = 1280;
  private Mark mark;
  boolean clickable, hovered, focused, clipOutline, outlineOff, scrollIndicatorsOn, contextClickable;
  Obj outlineProvider, matrixPeer, clipBounds, layerPaint;
  int layerType, textDirection, textAlign = 1, scrollBarStyle, scrollBarSize = 8, tooltipX;
  int rawLeft, rawTop, rawRight, rawBottom, padStart = Integer.MIN_VALUE, padEnd = Integer.MIN_VALUE;
  int directionSpec = 2, nextLeft = -1, nextRight = -1, nextUp = -1, nextDown = -1, nextForward = -1, clusterNext = -1;
  int accessibilityLive, labelFor = -1, traversalBefore = -1, traversalAfter = -1;
  Object paneTitle, stateDescription, touchDelegate, contextClick, hoverListener, genericMotion, systemUiListener, contextMenu;
  Object scrollListener, keyShortcuts;
  int foregroundGravity = 119;
  Obj backgroundTint, backgroundTintMode, foregroundTint, foregroundTintMode, stateAnimator;
  Obj animator, overlay, observer;
  Animations.View animation;
  java.awt.Shape reveal; // the circle of a createCircularReveal that runs
  Win attachedTo;
  List<Object> unhandledKeys;
  List<Obj> exclusionRects = List.of();
  Object longPress, tapCheck;
  boolean prepressed, longPressed, noInvalidate;
  private int[] drawableState;
  boolean stateDirty = true;
  Object frameContentVelocity;
  boolean hapticFeedback = true, soundEffects = true, filterTouches;

  /** Position and shape changes by animation properties, kept apart so that most views stay small. */
  private record Mark(float tx, float ty, float sx, float sy, float r, float rx, float ry, float px, float py, AffineTransform matrix) {}

  Widget(Vm vm, Obj peer) {
    super(vm, peer, platformType(vm, peer.type));
  }

  static String platformType(Vm vm, String type) {
    while (type != null && !type.startsWith("Landroid/")) type = vm.superType(type);
    return type == null ? Framework.VIEW : type;
  }

  // ---------------------------------------------------------------- construction

  int defaultStyle() { return 0; }
  int defaultStyleRes() { return 0; }

  void init(Obj context) {
    init(context, null, defaultStyle(), defaultStyleRes());
  }
  void init(Obj context, Obj set) { init(context, set, defaultStyle(), defaultStyleRes()); }
  void init(Obj context, Obj set, int attr) { init(context, set, attr, 0); }
  void init(Obj context, Obj set, int attr, int style) {
    if (context == null) throw new Vm.Thrown(new NullPointerException("context"));
    StrictModes.context(vm, context, false, "View");
    this.context = context;
    Contexts.within(vm, context, () -> { styled(set, attr, style); return null; });
  }

  private void styled(Obj set, int attr, int style) {
    Attrs a = new Attrs(vm, (Obj) context, set, attr, style);
    noInvalidate = true;
    styled(a);
    ViewAttributes.apply(this, a);
    if (accessibility == 0 && speaks()) accessibility = 1;
    noInvalidate = false;
  }

  /** Whether something else shows how far this view is scrolled. */
  boolean barHidden() { return false; }

  /** A kind of view that is important for accessibility unless told otherwise. */
  boolean speaks() { return false; }

  /** Read the attributes of this class, after those of its superclass. */
  void styled(Attrs a) {
    id = a.res(A.id, a.i(A.id, -1));
    tag = a.text(A.tag);
    Obj bg = a.drawable(A.background);
    backgroundTint = a.colors(A.backgroundTint);
    if (a.has(A.backgroundTintMode)) backgroundTintMode = tintMode(a.i(A.backgroundTintMode, -1));
    int all = a.px(A.padding, -1), x = a.px(A.paddingHorizontal, -1), y = a.px(A.paddingVertical, -1);
    int left = all >= 0 ? all : x >= 0 ? x : a.px(A.paddingLeft, -1), right = all >= 0 ? all : x >= 0 ? x : a.px(A.paddingRight, -1);
    int top = all >= 0 ? all : y >= 0 ? y : a.px(A.paddingTop, -1), bottom = all >= 0 ? all : y >= 0 ? y : a.px(A.paddingBottom, -1);
    int start = a.px(A.paddingStart, -1), end = a.px(A.paddingEnd, -1);
    if (!vm.framework.relative()) { // such an app has left and right only, and start and end where those are not said
      if (left < 0) left = start;
      if (right < 0) right = end;
      start = end = -1;
    }
    if (bg != null) setBackground(bg);
    if (start >= 0 || end >= 0) { // each wins over padding, paddingHorizontal and the side it falls on
      backgroundPads = false;
      if (start >= 0) padStart = start;
      if (end >= 0) padEnd = end;
      saidLeft = left >= 0 ? left : padLeft;
      saidRight = right >= 0 ? right : padRight;
      padSides(getLayoutDirection(), top >= 0 ? top : padTop, bottom >= 0 ? bottom : padBottom);
    }
    else if (left >= 0 || top >= 0 || right >= 0 || bottom >= 0)
      setPadding(left >= 0 ? left : padLeft, top >= 0 ? top : padTop, right >= 0 ? right : padRight, bottom >= 0 ? bottom : padBottom);
    scrollX = a.px(A.scrollX, 0);
    scrollY = a.px(A.scrollY, 0);
    visibility = a.i(A.visibility, 0) * 4;
    enabled = a.b(A.enabled, enabled);
    Themes.Resolved focus = a.get(A.focusable);
    if (focus != null && focus.value().data() != 16) { focusable = focus.value().data() != 0; focusAuto = false; }
    if (a.b(A.focusableInTouchMode, false)) { focusInTouch = true; focusable = true; focusAuto = false; }
    clickable = a.b(A.clickable, clickable);
    longClickable = a.b(A.longClickable, longClickable);
    contextClickable = a.b(A.contextClickable, false);
    fitsSystemWindows = a.b(A.fitsSystemWindows, fitsSystemWindows);
    minimumWidth = a.px(A.minWidth, minimumWidth);
    minimumHeight = a.px(A.minHeight, minimumHeight);
    saveEnabled = a.b(A.saveEnabled, true);
    duplicateParentState = a.b(A.duplicateParentState, false);
    keepScreenOn = a.b(A.keepScreenOn, false);
    Object content = a.text(A.contentDescription);
    if (content != null) setContentDescription(content);
    accessibility = a.i(A.importantForAccessibility, 0);
    accessibilityLive = a.i(A.accessibilityLiveRegion, 0);
    paneTitle = a.text(A.accessibilityPaneTitle);
    heading = a.b(A.accessibilityHeading, false);
    labelFor = a.res(A.labelFor, -1);
    transitionName = a.string(A.transitionName);
    tooltip = a.text(A.tooltipText);
    nestedScrolling = a.b(A.nestedScrollingEnabled, nestedScrolling);
    alphaF = a.f(A.alpha, 1);
    tx = a.px(A.translationX, 0);
    ty = a.px(A.translationY, 0);
    tz = a.px(A.translationZ, 0);
    elev = a.f(A.elevation, 0);
    rotation = a.f(A.rotation, 0);
    rotX = a.f(A.rotationX, 0);
    rotY = a.f(A.rotationY, 0);
    scaleXf = a.f(A.scaleX, 1);
    scaleYf = a.f(A.scaleY, 1);
    if (a.has(A.transformPivotX) || a.has(A.transformPivotY)) {
      pivotSet = true;
      pivotXf = a.px(A.transformPivotX, 0);
      pivotYf = a.px(A.transformPivotY, 0);
    }
    nextLeft = a.res(A.nextFocusLeft, -1);
    nextRight = a.res(A.nextFocusRight, -1);
    nextUp = a.res(A.nextFocusUp, -1);
    nextDown = a.res(A.nextFocusDown, -1);
    nextForward = a.res(A.nextFocusForward, -1);
    int bars = a.i(A.scrollbars, 0);
    horizontalBar = (bars & 0x100) != 0;
    verticalBar = (bars & 0x200) != 0;
    int fades = a.i(A.requiresFadingEdge, 0);
    fadeH = (fades & 0x1000) != 0;
    fadeV = (fades & 0x2000) != 0;
    fadingLength = a.px(A.fadingEdgeLength, 24);
    scrollBarStyle = a.i(A.scrollbarStyle, 0);
    scrollBarSize = a.px(A.scrollbarSize, 8);
    overScrollMode = a.i(A.overScrollMode, 1);
    directionSpec = a.i(A.layoutDirection, 2);
    textDirection = a.i(A.textDirection, 0);
    textAlign = a.i(A.textAlignment, 1);
    layerType = a.i(A.layerType, 0);
    clipOutline = a.b(A.clipToOutline, clipOutline);
    keyboardCluster = a.b(A.keyboardNavigationCluster, false);
    if (a.has(A.outlineProvider)) outlineProvider = switch (a.i(A.outlineProvider, 0)) {
      case 1 -> null;
      case 2 -> provider("BOUNDS");
      case 3 -> provider("PADDED_BOUNDS");
      default -> provider("BACKGROUND");
    };
    else outlineProvider = provider("BACKGROUND");
    outlineOff = outlineProvider == null;
    Obj fg = a.drawable(A.foreground);
    if (fg != null) setForeground(fg);
    foregroundTint = a.colors(A.foregroundTint);
    int state = a.res(A.stateListAnimator, 0);
    if (state != 0) setStateListAnimator(vm.framework.animators.stateList(state, context));
    String handler = a.string(A.onClick);
    if (handler != null) setOnClickListener(Listeners.method(vm, this, handler));
  }

  boolean keepScreenOn, heading, focusAuto = true;
  private Obj provider(String name) {
    return (Obj) vm.framework.graphics.constant("Landroid/view/ViewOutlineProvider;", name);
  }

  Obj tintMode(int mode) { return Attrs.mode(vm, mode); }

  // ---------------------------------------------------------------- guest overrides

  static int bit(boolean v) { return v ? 1 : 0; }

  final void vMeasure(int w, int h) { if (has("onMeasure", "(II)V")) up("onMeasure", "(II)V", w, h); else onMeasure(w, h); }
  final void vLayout(boolean changed, int l, int t, int r, int b) {
    if (has("onLayout", "(ZIIII)V")) up("onLayout", "(ZIIII)V", bit(changed), l, t, r, b);
    else onLayout(changed, l, t, r, b);
  }
  final void vRequestLayout() { if (has("requestLayout", "()V")) up("requestLayout", "()V"); else requestLayout(); }
  final void vInvalidate() { if (has("invalidate", "()V")) up("invalidate", "()V"); else invalidate(); }
  /** A drawable of the view changed: Android invalidates its area, so an override of invalidate() may change drawables. */
  private void vInvalidate(Obj d) {
    if (!has("invalidate", "(IIII)V")) { invalidate(); return; }
    int[] at = Rects.get((Obj) vm.call(d, "getBounds", "()Landroid/graphics/Rect;"));
    up("invalidate", "(IIII)V", at[0] + scrollX, at[1] + scrollY, at[2] + scrollX, at[3] + scrollY);
  }
  final boolean vTouch(Motion e) { return has("dispatchTouchEvent", MOTION) ? (int) up("dispatchTouchEvent", MOTION, e.peer) != 0 : dispatchTouchEvent(e); }
  final boolean vOnTouch(Motion e) { return has("onTouchEvent", MOTION) ? (int) up("onTouchEvent", MOTION, e.peer) != 0 : onTouchEvent(e); }
  final boolean vClick() { return has("performClick", "()Z") ? (int) up("performClick", "()Z") != 0 : performClick(); }
  final boolean vShortcut(Keys e) { return has("dispatchKeyShortcutEvent", "(" + KEY + ")Z") ? (int) up("dispatchKeyShortcutEvent", "(" + KEY + ")Z", e.peer) != 0 : dispatchKeyShortcutEvent(e); }
  final boolean vKey(Keys e) { return has("dispatchKeyEvent", "(" + KEY + ")Z") ? (int) up("dispatchKeyEvent", "(" + KEY + ")Z", e.peer) != 0 : dispatchKeyEvent(e); }
  final void vPressed(boolean p) { if (has("setPressed", "(Z)V")) up("setPressed", "(Z)V", bit(p)); else setPressed(p); }
  final void vVisibility(Widget changed, int v) {
    if (has("onVisibilityChanged", "(Landroid/view/View;I)V")) up("onVisibilityChanged", "(Landroid/view/View;I)V", changed.peer, v);
  }
  final int[] vState(int extra) { return has("onCreateDrawableState", "(I)[I") ? (int[]) up("onCreateDrawableState", "(I)[I", extra) : onCreateDrawableState(extra); }
  final void vStateChanged() { if (has("drawableStateChanged", "()V")) up("drawableStateChanged", "()V"); else drawableStateChanged(); }
  final Obj vInsets(Obj insets) {
    String d = "(" + INSETS + ")" + INSETS;
    return has("dispatchApplyWindowInsets", d) ? (Obj) up("dispatchApplyWindowInsets", d, insets) : dispatchApplyWindowInsets(insets);
  }
  final void vComputeScroll() { if (has("computeScroll", "()V")) up("computeScroll", "()V"); else computeScroll(); }

  // ---------------------------------------------------------------- measure

  static int size(int spec) { return spec & ~MODE; }
  static int mode(int spec) { return spec & MODE; }
  static int spec(int size, int mode) { return size & ~MODE | mode; }

  static int getDefaultSize(int size, int spec) { return mode(spec) == 0 ? size : size(spec); }
  static int combineMeasuredStates(int a, int b) { return a | b; }
  static int resolveSize(int size, int spec) { return resolveSizeAndState(size, spec, 0) & 0xffffff; }
  static int resolveSizeAndState(int size, int spec, int childState) {
    int limit = size(spec);
    int out = switch (mode(spec)) {
      case AT_MOST -> limit < size ? limit | 0x1000000 : size;
      case EXACTLY -> limit;
      default -> size;
    };
    return out | childState & 0xff000000;
  }

  void measure(int w, int h) {
    boolean force = forceLayout;
    boolean same = w == oldWidthSpec && h == oldHeightSpec;
    boolean exact = mode(w) == EXACTLY && mode(h) == EXACTLY;
    boolean fits = measuredWidth == size(w) && measuredHeight == size(h);
    if (!force && (same || exact && fits)) return;
    layoutRequired = true;
    measured = false;
    vMeasure(w, h);
    if (!measured) throw new Vm.Thrown(new IllegalStateException("View with id " + id + ": " + peer.type
        + "#onMeasure() did not set the measured dimension by calling setMeasuredDimension()"));
    oldWidthSpec = w;
    oldHeightSpec = h;
  }

  final void vMeasureTo(int w, int h) { measure(w, h); } // View.measure is final
  private boolean measured;
  void onMeasure(int w, int h) {
    setMeasuredDimension(getDefaultSize(suggestedWidth(), w), getDefaultSize(suggestedHeight(), h));
  }
  void setMeasuredDimension(int w, int h) {
    measured = true;
    measuredWidth = w & 0xffffff;
    measuredHeight = h & 0xffffff;
    measuredState = w & 0xff000000 | (h & 0xff000000) >>> 16;
  }
  final int suggestedWidth() {
    return has("getSuggestedMinimumWidth", "()I") ? (int) up("getSuggestedMinimumWidth", "()I") : getSuggestedMinimumWidth();
  }
  final int suggestedHeight() {
    return has("getSuggestedMinimumHeight", "()I") ? (int) up("getSuggestedMinimumHeight", "()I") : getSuggestedMinimumHeight();
  }
  int getSuggestedMinimumWidth() { return Math.max(minimumWidth, backgroundDrawable == null ? 0 : Drawing.minimum(vm, backgroundDrawable, true)); }
  int getSuggestedMinimumHeight() { return Math.max(minimumHeight, backgroundDrawable == null ? 0 : Drawing.minimum(vm, backgroundDrawable, false)); }
  int getMeasuredWidth() { return measuredWidth; }
  int getMeasuredHeight() { return measuredHeight; }
  int getMeasuredWidthAndState() { return measuredWidth | measuredState & 0xff000000; }
  int getMeasuredHeightAndState() { return measuredHeight | (measuredState & 0xff00) << 16; }
  int getMeasuredState() { return measuredState & 0xff000000 | measuredState & 0xff00; }
  int getMinimumWidth() { return minimumWidth; }
  int getMinimumHeight() { return minimumHeight; }
  void setMinimumWidth(int v) { minimumWidth = v; vRequestLayout(); }
  void setMinimumHeight(int v) { minimumHeight = v; vRequestLayout(); }
  int getBaseline() { return -1; }
  final int vBaseline() { return has("getBaseline", "()I") ? (int) up("getBaseline", "()I") : getBaseline(); }

  void requestLayout() {
    forceLayout = true;
    layoutRequested = true;
    drawDirty = true;
    if (parent instanceof Widget p) { if (!p.forceLayout) p.vRequestLayout(); }
    else if (attachedTo != null) attachedTo.requestLayout();
    vm.framework.invalidate();
  }
  void forceLayout() { forceLayout = layoutRequested = true; }
  boolean isLayoutRequested() { return forceLayout; }

  // ---------------------------------------------------------------- layout

  void layout(int l, int t, int r, int b) {
    boolean changed = setFrame(l, t, r, b);
    int ol = lastL, ot = lastT, or = lastR, ob = lastB;
    if (changed || layoutRequired) {
      vLayout(changed, l, t, r, b);
      layoutRequired = false;
      if (layoutListeners != null) for (LayoutListener listener : List.copyOf(layoutListeners))
        listener.vm().call(listener.peer(), "onLayoutChange", "(Landroid/view/View;IIIIIIII)V", peer, l, t, r, b, ol, ot, or, ob);
    }
    forceLayout = layoutRequested = false;
    laidOut = true;
  }
  final void vLayoutTo(int l, int t, int r, int b) {
    if (has("layout", "(IIII)V")) up("layout", "(IIII)V", l, t, r, b);
    else layout(l, t, r, b);
  }
  private int lastL, lastT, lastR, lastB;

  boolean setFrame(int l, int t, int r, int b) {
    lastL = this.l;
    lastT = this.t;
    lastR = this.r;
    lastB = this.b;
    if (l == this.l && t == this.t && r == this.r && b == this.b) return false;
    int ow = width, oh = height;
    this.l = l;
    this.t = t;
    this.r = r;
    this.b = b;
    width = r - l;
    height = b - t;
    drawDirty = true;
    if (width != ow || height != oh) sizeChange(width, height, ow, oh);
    if (backgroundDrawable != null) boundsDirty = true;
    return true;
  }
  boolean boundsDirty = true;

  void sizeChange(int w, int h, int ow, int oh) {
    if (has("onSizeChanged", "(IIII)V")) up("onSizeChanged", "(IIII)V", w, h, ow, oh);
    else onSizeChanged(w, h, ow, oh);
    outlineDirty = true;
  }
  void onSizeChanged(int w, int h, int ow, int oh) {}
  void onLayout(boolean changed, int l, int t, int r, int b) {}

  int getLeft() { return l; }
  int getTop() { return t; }
  int getRight() { return r; }
  int getBottom() { return b; }
  int getWidth() { return width; }
  int getHeight() { return height; }
  void setLeft(int v) { if (v != l) { setFrame(v, t, r, b); invalidate(); } }
  void setTop(int v) { if (v != t) { setFrame(l, v, r, b); invalidate(); } }
  void setRight(int v) { if (v != r) { setFrame(l, t, v, b); invalidate(); } }
  void setBottom(int v) { if (v != b) { setFrame(l, t, r, v); invalidate(); } }
  /** Move the edges without laying the content out. */
  final void edges(int l, int t, int r, int b) { setFrame(l, t, r, b); }
  void setLeftTopRightBottom(int l, int t, int r, int b) { if (setFrame(l, t, r, b)) invalidate(); }
  void offsetTopAndBottom(int d) { t += d; b += d; if (d != 0) invalidate(); }
  void offsetLeftAndRight(int d) { l += d; r += d; if (d != 0) invalidate(); }
  boolean isLaidOut() { return laidOut; }
  boolean isInLayout() { return attachedWin() != null && attachedWin().inLayout; }
  void addOnLayoutChangeListener(Object o) {
    if (layoutListeners == null) layoutListeners = new ArrayList<>();
    LayoutListener listener = new LayoutListener(vm, o);
    if (!layoutListeners.contains(listener)) layoutListeners.add(listener);
  }
  void removeOnLayoutChangeListener(Object o) { if (layoutListeners != null) layoutListeners.removeIf(x -> x.peer() == o); }

  /** Refresh window positions of this subtree after layout, scrolling or movement. */
  void locate(double x, double y) {
    left = (int) Math.round(x);
    top = (int) Math.round(y);
    for (int i = 0; i < children.size(); i++) {
      View c = children.get(i);
      if (c instanceof Widget w) {
        double cx = x + w.l + w.tx - scrollX, cy = y + w.t + w.ty - scrollY;
        if (w.scaleXf != 1 || w.scaleYf != 1) {
          cx += w.pivotX() * (1 - w.scaleXf);
          cy += w.pivotY() * (1 - w.scaleYf);
        }
        w.locate(cx, cy);
      }
    }
  }

  // ---------------------------------------------------------------- transform

  float pivotX() { return pivotSet ? pivotXf : width / 2f; }
  float pivotY() { return pivotSet ? pivotYf : height / 2f; }
  boolean moved() { return tx != 0 || ty != 0 || scaleXf != 1 || scaleYf != 1 || rotation != 0 || rotX != 0 || rotY != 0; }

  /** The view's own transform about its pivot, with its layout position left out. */
  AffineTransform matrix() {
    float px = pivotX(), py = pivotY();
    Mark m = mark;
    if (m == null || m.tx != tx || m.ty != ty || m.sx != scaleXf || m.sy != scaleYf || m.r != rotation || m.rx != rotX || m.ry != rotY || m.px != px || m.py != py) {
      AffineTransform at = new AffineTransform();
      at.translate(px + tx, py + ty);
      at.rotate(Math.toRadians(rotation));
      at.scale(scaleXf * Math.cos(Math.toRadians(rotY)), scaleYf * Math.cos(Math.toRadians(rotX)));
      at.translate(-px, -py);
      mark = m = new Mark(tx, ty, scaleXf, scaleYf, rotation, rotX, rotY, px, py, at);
    }
    return m.matrix;
  }
  Obj getMatrix() {
    Obj out = vm.construct("Landroid/graphics/Matrix;");
    ((AffineTransform) out.data).setTransform(matrix());
    return out;
  }
  private void moved(boolean changed) {
    if (!changed) return;
    if (parent instanceof Widget p) p.childDirty();
    vm.framework.invalidate();
    tellParents(this);
  }
  float getX() { return l + tx; }
  float getY() { return t + ty; }
  float getZ() { return elev + tz; }
  void setX(float v) { setTranslationX(v - l); }
  void setY(float v) { setTranslationY(v - t); }
  void setZ(float v) { setTranslationZ(v - elev); }
  float getTranslationX() { return tx; }
  float getTranslationY() { return ty; }
  float getTranslationZ() { return tz; }
  void setTranslationX(float v) { boolean c = tx != v; tx = v; moved(c); }
  void setTranslationY(float v) { boolean c = ty != v; ty = v; moved(c); }
  void setTranslationZ(float v) { boolean c = tz != v; tz = v; moved(c); }
  float getScaleX() { return scaleXf; }
  float getScaleY() { return scaleYf; }
  void setScaleX(float v) { boolean c = scaleXf != v; scaleXf = v; moved(c); }
  void setScaleY(float v) { boolean c = scaleYf != v; scaleYf = v; moved(c); }
  float getRotation() { return rotation; }
  float getRotationX() { return rotX; }
  float getRotationY() { return rotY; }
  void setRotation(float v) { boolean c = rotation != v; rotation = v; moved(c); }
  void setRotationX(float v) { boolean c = rotX != v; rotX = v; moved(c); }
  void setRotationY(float v) { boolean c = rotY != v; rotY = v; moved(c); }
  float getPivotX() { return pivotX(); }
  float getPivotY() { return pivotY(); }
  void setPivotX(float v) { if (pivotSet && pivotXf == v) return; if (!pivotSet) pivotYf = height / 2f; pivotSet = true; pivotXf = v; moved(true); }
  void setPivotY(float v) { if (pivotSet && pivotYf == v) return; if (!pivotSet) pivotXf = width / 2f; pivotSet = true; pivotYf = v; moved(true); }
  boolean isPivotSet() { return pivotSet; }
  void resetPivot() { boolean c = pivotSet; pivotSet = false; moved(c); }
  float getAlpha() { return alphaF; }
  void setAlpha(float v) { boolean c = alphaF != v; alphaF = v; moved(c); }
  void setTransitionAlpha(float v) { boolean c = transitionAlpha != v; transitionAlpha = v; moved(c); }
  float getTransitionAlpha() { return transitionAlpha; }
  void setElevation(float v) { boolean c = elev != v; elev = v; moved(c); }
  float getElevation() { return elev; }
  void setCameraDistance(float v) { cameraDistance = v; }
  float getCameraDistance() { return cameraDistance; }
  boolean hasIdentityMatrix() { return !moved(); }
  void setAnimationMatrix(Obj m) { if (m != null) throw new UnsupportedOperationException("Landroid/view/View;.setAnimationMatrix"); }

  /** From this view's coordinates to its window's. */
  AffineTransform global() {
    AffineTransform out = parent instanceof Widget p ? p.global() : parent == null ? new AffineTransform()
        : AffineTransform.getTranslateInstance(parent.left, parent.top);
    if (parent != null && parent instanceof Widget) out.translate(-parent.scrollX, -parent.scrollY);
    out.translate(l, t);
    if (moved()) out.concatenate(matrix());
    return out;
  }
  void transformMatrixToGlobal(Obj m) {
    AffineTransform out = global();
    Win win = attachedWin();
    if (win != null) out.preConcatenate(AffineTransform.getTranslateInstance(win.x, win.y));
    out.concatenate((AffineTransform) m.data);
    ((AffineTransform) m.data).setTransform(out);
  }
  void transformMatrixToLocal(Obj m) {
    try {
      AffineTransform in = global().createInverse();
      Win win = attachedWin();
      if (win != null) in.translate(-win.x, -win.y);
      ((AffineTransform) m.data).concatenate(in);
    } catch (java.awt.geom.NoninvertibleTransformException e) { /* a view scaled to nothing keeps the matrix */ }
  }
  void getLocationInWindow(int[] out) {
    double[] p = {0, 0};
    global().transform(p, 0, p, 0, 1);
    out[0] = (int) Math.round(p[0]);
    out[1] = (int) Math.round(p[1]);
  }
  void getLocationOnScreen(int[] out) {
    getLocationInWindow(out);
    Win win = attachedWin();
    if (win != null) { out[0] += win.x; out[1] += win.y; }
  }
  void getLocationInSurface(int[] out) { getLocationInWindow(out); }
  boolean getGlobalVisibleRect(Obj rect) { return getGlobalVisibleRect(rect, null); }
  boolean getGlobalVisibleRect(Obj rect, Obj offset) {
    Rectangle area = shown();
    if (area == null) return false;
    Rects.set(rect, area.x, area.y, area.x + area.width, area.y + area.height);
    if (offset != null) {
      int[] at = new int[2];
      getLocationInWindow(at);
      vm.call(offset, "set", "(II)V", at[0], at[1]);
    }
    return true;
  }
  boolean getLocalVisibleRect(Obj rect) {
    Rectangle area = shown();
    if (area == null) return false;
    int[] at = new int[2];
    getLocationInWindow(at);
    Rects.set(rect, area.x - at[0], area.y - at[1], area.x - at[0] + area.width, area.y - at[1] + area.height);
    return true;
  }
  void getWindowVisibleDisplayFrame(Obj rect) {
    Framework f = vm.framework;
    Rects.set(rect, 0, !f.profile.systemBars() ? 0 : Insets.STATUS, f.width, f.height - Math.max(f.imeInset(), !f.profile.systemBars() ? 0 : Insets.NAVIGATION));
  }
  /** The part of this view inside every ancestor, in window coordinates, or null. */
  final Rectangle shown() {
    if (width <= 0 || height <= 0 || attachedWin() == null) return null;
    Rectangle area = global().createTransformedShape(new Rectangle(0, 0, width, height)).getBounds();
    for (View p = parent; p != null; p = p.parent) {
      Rectangle bounds = p instanceof Widget w ? w.global().createTransformedShape(new Rectangle(0, 0, w.width, w.height)).getBounds()
          : new Rectangle(p.left, p.top, p.width, p.height);
      if (p instanceof Widget w && w instanceof Group g && !g.clipChildren && g.parent != null) continue;
      area = area.intersection(bounds);
    }
    return area.isEmpty() ? null : area;
  }
  void getDrawingRect(Obj rect) { Rects.set(rect, scrollX, scrollY, scrollX + width, scrollY + height); }
  void getHitRect(Obj rect) {
    if (!moved() || !attached) { Rects.set(rect, l, t, r, b); return; }
    Rectangle area = matrix().createTransformedShape(new Rectangle(0, 0, width, height)).getBounds();
    Rects.set(rect, l + area.x, t + area.y, l + area.x + area.width, t + area.y + area.height);
  }
  void getFocusedRect(Obj rect) { getDrawingRect(rect); }

  // ---------------------------------------------------------------- tree and attachment

  final Win attachedWin() {
    View v = this;
    while (v.parent != null) v = v.parent;
    return v instanceof Widget w ? w.attachedTo : null;
  }
  Obj getContext() { return (Obj) context; }
  Object getResources() { return vm.call(context, "getResources", "()Landroid/content/res/Resources;"); }
  Obj getParent() { return parent != null ? parent.peer : attachedTo != null ? attachedTo.rootPeer() : null; }
  Obj getParentForAccessibility() { return parent == null ? null : parent.peer; }
  View getRootView() { View v = this; while (v.parent != null) v = v.parent; return v; }
  int getId() { return id; }
  void setId(int v) { id = v; }
  long getUniqueDrawingId() { return System.identityHashCode(this); }
  View findViewById(int id) { return find(id); }
  View requireViewById(int id) {
    View v = find(id);
    if (v == null) throw new Vm.Thrown(new IllegalArgumentException("ID does not reference a View inside this View"));
    return v;
  }
  View findViewWithTag(Object tag) { return tagged(tag); }
  Object getTag() { return tag; }
  void setTag(Object v) { tag = v; }
  Object getTag(int key) { return tags == null ? null : tags.get(key); }
  void setTag(int key, Object v) {
    if (key >>> 24 < 2) throw new Vm.Thrown(new IllegalArgumentException("The key must be an application-specific resource id."));
    tag(key, v);
  }
  Lp getLayoutParams() { return lp; }
  void setLayoutParams(Lp v) {
    if (v == null) throw new Vm.Thrown(new NullPointerException("Layout parameters cannot be null"));
    lp = v;
    layoutParams = v.peer;
    v.resolve(getLayoutDirection());
    if (parent instanceof Group g) g.onSetLayoutParams(this, v);
    vRequestLayout();
  }

  /** Attach or detach this subtree. Android tells a view before its children on the way in, and after on the way out. */
  void attach(boolean on) {
    if (attached == on) return;
    if (on) {
      attached = true;
      windowAttachCount++;
      if (observer != null) attachedWin().observe(observer);
      observer = null;
      sendWaiting();
      if (has("onAttachedToWindow", "()V")) up("onAttachedToWindow", "()V"); else onAttachedToWindow();
      if (attachListeners != null) for (Object x : List.copyOf(attachListeners)) vm.call(x, "onViewAttachedToWindow", "(Landroid/view/View;)V", peer);
      if (!attached) return;
      Win win = attachedWin();
      if (win != null && win.visible) {
        windowVisibility(0);
        if (isShown()) aggregated(true);
      }
      vVisibility(this, visibility);
      vRefresh();
      for (View c : List.copyOf(children)) ((Widget) c).attach(true);
      if (overlay != null) ((Overlay) overlay.data).attach(true);
    } else {
      if (overlay != null) ((Overlay) overlay.data).attach(false);
      for (View c : List.copyOf(children)) ((Widget) c).attach(false);
      if (focused) { Win win = attachedWin(); if (win != null) win.unfocus(this); }
      windowVisibility(8);
      vPressed(false);
      if (animator != null) ((Animations.Property) animator.data).cancel();
      if (has("onDetachedFromWindow", "()V")) up("onDetachedFromWindow", "()V"); else onDetachedFromWindow();
      if (attachListeners != null) for (Object x : List.copyOf(attachListeners)) vm.call(x, "onViewDetachedFromWindow", "(Landroid/view/View;)V", peer);
      attached = false;
      MovieFrames movie = vm.framework.windows.movie;
      if (movie != null) movie.forget(this);
      vm.framework.windows.content.forget(this);
      laidOut = false;
      forceLayout = true;
    }
  }
  void onAttachedToWindow() {}
  void onDetachedFromWindow() {}
  final void windowVisibility(int v) {
    if (has("onWindowVisibilityChanged", "(I)V")) up("onWindowVisibilityChanged", "(I)V", v);
    else onWindowVisibilityChanged(v);
  }
  void dispatchWindowVisibilityChanged(int v) {
    windowVisibility(v);
    for (View c : List.copyOf(children)) if (c instanceof Widget w) w.dispatchWindowVisibilityChanged(v);
  }
  void onWindowVisibilityChanged(int v) {}
  int getWindowVisibility() { Win win = attachedWin(); return win != null && win.visible ? 0 : 8; }
  boolean isAttachedToWindow() { return attached; }
  void addOnAttachStateChangeListener(Object o) {
    if (attachListeners == null) attachListeners = new ArrayList<>();
    attachListeners.add(o);
  }
  void removeOnAttachStateChangeListener(Object o) { if (attachListeners != null) attachListeners.removeIf(x -> x == o); }
  Obj getWindowToken() { Win win = attachedWin(); return win == null ? null : win.token(); }
  Obj getApplicationWindowToken() { Win win = attachedWin(); return win == null ? null : win.applicationToken(); }
  Obj getWindowId() { Win win = attachedWin(); return win == null ? null : win.token(); }
  Obj getDisplay() { return attached ? (Obj) vm.framework.context.instance(Configs.DISPLAY) : null; }
  Obj getViewTreeObserver() {
    Win win = attachedWin();
    if (win != null) return win.observer();
    if (observer == null) observer = Observers.make(vm);
    return observer;
  }
  Obj getHandler() { return attached ? vm.framework.windows.handler() : null; }
  private record Waiting(Object task, long delay) {}
  private List<Waiting> waiting; // posted before the view is in a window: sent once it is, so that it finds the view laid out
  boolean post(Object task) { return postDelayed(task, 0); }
  boolean postDelayed(Object task, long delay) {
    delay = Math.max(0, delay);
    if (attached) return (int) vm.framework.loopers.post(peer, Vm.ref(task), delay) != 0;
    java.util.Objects.requireNonNull(task);
    synchronized (this) { (waiting == null ? waiting = new ArrayList<>() : waiting).add(new Waiting(Vm.ref(task), delay)); }
    return true;
  }
  boolean awaitsLayout() { Win win = attachedWin(); return win != null && win.layoutRequested && !win.inLayout; }
  private void sendWaiting() {
    List<Waiting> all;
    synchronized (this) { all = waiting; waiting = null; }
    if (all != null) for (Waiting w : all) vm.framework.loopers.post(peer, w.task, w.delay);
  }
  void postOnAnimation(Object task) { postDelayed(task, attached ? 16 : 0); }
  void postOnAnimationDelayed(Object task, long delay) { postDelayed(task, (attached ? 16 : 0) + Math.max(0, delay)); }
  boolean removeCallbacks(Object task) {
    if (task == null) return true;
    synchronized (this) { if (waiting != null) waiting.removeIf(w -> w.task == Vm.ref(task)); }
    vm.framework.loopers.remove(peer, task);
    return true;
  }
  void onFinishInflate() {}
  boolean isInEditMode() { return false; }
  boolean isHardwareAccelerated() { return attached; }
  void saveAttributeDataForStyleable(Obj c, int[] s, Obj a, Obj t, int x, int y) {} // recorded only with debug_view_attributes set
  int getSourceLayoutResId() { return sourceLayout; }
  int getExplicitStyle(int attr) { return 0; }
  boolean isShown() {
    for (View v = this; v != null; v = v.parent) if (v.visibility != 0) return false;
    return attachedWin() != null;
  }

  // ---------------------------------------------------------------- visibility and state

  int getVisibility() { return visibility; }
  void setVisibility(int v) {
    if (attachedTo != null) attachedTo.rootVisibilitySet();
    applyVisibility(v);
  }
  @Hosts.Internal final void applyVisibility(int v) {
    if (v == visibility) return;
    int old = visibility;
    visibility = v;
    if (v == GONE || old == GONE) {
      vRequestLayout();
      if (parent instanceof Widget p) p.forceLayout = true;
    }
    if (parent instanceof Group g) g.childVisibility(this, old, v);
    if (v != 0 && hasFocus()) clearFocus();
    if (v == 0 && attached) forceLayout |= width == 0 && height == 0;
    dispatchVisibilityChanged(this, v);
    if (attached && getWindowVisibility() == 0 && !(parent instanceof Widget p && !p.isShown())) dispatchVisibilityAggregated(v == 0);
    drawDirty = true;
    if (parent instanceof Widget p) p.childDirty();
    vm.framework.invalidate();
    if (v == 0) tellParents(this);
  }
  void setTransitionVisibility(int v) {
    if (attachedTo != null) attachedTo.rootVisibilitySet();
    visibility = v;
    vm.framework.invalidate();
  }
  void dispatchVisibilityChanged(Widget changed, int v) {
    vVisibility(changed, v);
    for (View c : List.copyOf(children)) if (c instanceof Widget w) w.dispatchVisibilityChanged(changed, v);
  }
  void onVisibilityChanged(View changed, int v) {}
  /** Whether the user can see the view, counting its parents and its window. Drawables animate only then. */
  void onVisibilityAggregated(boolean v) {
    for (Obj d : new Obj[] {backgroundDrawable, foregroundDrawable}) shown(d, v);
  }
  final void shown(Obj d, boolean v) { if (d != null && Drawing.visible(vm, d) != v) vm.call(d, "setVisible", "(ZZ)Z", bit(v), 0); }
  private void aggregated(boolean v) { if (has("onVisibilityAggregated", "(Z)V")) up("onVisibilityAggregated", "(Z)V", bit(v)); else onVisibilityAggregated(v); }
  final void dispatchVisibilityAggregated(boolean v) {
    boolean on = visibility == 0;
    if (on || !v) aggregated(v);
    for (View c : List.copyOf(children)) if (c instanceof Widget w) w.dispatchVisibilityAggregated(on && v);
  }
  /** A layout has given the view its place. */
  final boolean placed() { return laidOut || width != 0 || height != 0; }
  boolean isEnabled() { return enabled; }
  void setEnabled(boolean v) {
    if (v == enabled) return;
    enabled = v;
    if (!v) vPressed(false);
    if (!v && focused) clearFocus();
    vRefresh();
    invalidate();
  }
  final void vRefresh() { if (has("refreshDrawableState", "()V")) up("refreshDrawableState", "()V"); else refreshDrawableState(); }
  final void vChildState(View child) {
    if (has("childDrawableStateChanged", "(Landroid/view/View;)V")) up("childDrawableStateChanged", "(Landroid/view/View;)V", child.peer);
    else if (this instanceof Group g) g.childDrawableStateChanged(child);
  }
  void refreshDrawableState() {
    stateDirty = true;
    vStateChanged();
    if (parent instanceof Widget p) p.vChildState(this);
    if (this instanceof Group && !children.isEmpty())
      for (View c : List.copyOf(children)) if (c instanceof Widget w && w.duplicateParentState) w.vRefresh();
  }
  int[] getDrawableState() {
    if (stateDirty || drawableState == null) {
      drawableState = vState(0);
      stateDirty = false;
    }
    return drawableState;
  }
  int[] onCreateDrawableState(int extra) {
    if (duplicateParentState && parent instanceof Widget p) return p.vState(extra);
    int[] out = new int[8 + extra];
    int n = 0;
    if (focused) out[n++] = 0x0101009c;
    if (attached && hasWindowFocus()) out[n++] = 0x0101009d;
    if (enabled) out[n++] = 0x0101009e;
    if (selected) out[n++] = 0x010100a1;
    if (pressed) out[n++] = 0x010100a7;
    if (activated) out[n++] = 0x010102fe;
    if (attached) out[n++] = 0x0101031b; // the window draws with the graphics processor
    if (hovered) out[n++] = 0x01010367;
    if (extra == 0) return java.util.Arrays.copyOf(out, n);
    return java.util.Arrays.copyOf(out, n + extra);
  }
  static int[] mergeDrawableStates(int[] base, int[] more) {
    int n = base.length;
    while (n > 0 && base[n - 1] == 0) n--;
    System.arraycopy(more, 0, base, n, more.length);
    return base;
  }
  void drawableStateChanged() {
    int[] state = getDrawableState();
    if (backgroundDrawable != null && Drawing.state(vm, backgroundDrawable, state)) invalidate();
    if (foregroundDrawable != null && Drawing.state(vm, foregroundDrawable, state)) invalidate();
    if (stateAnimator != null) vm.framework.animators.select(stateAnimator, state);
  }
  void drawableHotspotChanged(float x, float y) {
    if (backgroundDrawable != null) vm.call(backgroundDrawable, "setHotspot", "(FF)V", Float.floatToIntBits(x), Float.floatToIntBits(y));
    if (foregroundDrawable != null) vm.call(foregroundDrawable, "setHotspot", "(FF)V", Float.floatToIntBits(x), Float.floatToIntBits(y));
  }
  void dispatchDrawableHotspotChanged(float x, float y) {}
  void jumpDrawablesToCurrentState() {
    if (backgroundDrawable != null) vm.call(backgroundDrawable, "jumpToCurrentState", "()V");
    if (foregroundDrawable != null) vm.call(foregroundDrawable, "jumpToCurrentState", "()V");
    if (stateAnimator != null) vm.framework.animators.jump(stateAnimator);
  }
  boolean isPressed() { return pressed; }
  void setPressed(boolean v) {
    if (pressed == v) return;
    pressed = v;
    vRefresh();
    if (has("dispatchSetPressed", "(Z)V")) up("dispatchSetPressed", "(Z)V", bit(v)); else dispatchSetPressed(v);
  }
  void dispatchSetPressed(boolean v) {}
  boolean isSelected() { return selected; }
  void setSelected(boolean v) {
    if (selected == v) return;
    selected = v;
    if (!v) vPressed(false);
    invalidate();
    vRefresh();
    dispatchSetSelected(v);
    if (v) happened(4);
  }
  final void vSelected(boolean v) { if (has("setSelected", "(Z)V")) up("setSelected", "(Z)V", bit(v)); else setSelected(v); }
  void dispatchSetSelected(boolean v) {}
  boolean isActivated() { return activated; }
  void setActivated(boolean v) {
    if (activated == v) return;
    activated = v;
    invalidate();
    vRefresh();
    dispatchSetActivated(v);
  }
  void dispatchSetActivated(boolean v) {}
  final void vActivated(boolean v) { if (has("setActivated", "(Z)V")) up("setActivated", "(Z)V", bit(v)); else setActivated(v); }
  boolean isHovered() { return hovered; }
  void setHovered(boolean v) {
    if (hovered == v) return;
    hovered = v;
    vRefresh();
    if (has("onHoverChanged", "(Z)V")) up("onHoverChanged", "(Z)V", bit(v)); else onHoverChanged(v);
  }
  void onHoverChanged(boolean v) {}
  final boolean vHover(Motion e) { return has("dispatchHoverEvent", MOTION) ? (int) up("dispatchHoverEvent", MOTION, e.peer) != 0 : dispatchHoverEvent(e); }
  boolean dispatchHoverEvent(Motion e) {
    if (hoverListener != null && enabled && (int) vm.call(hoverListener, "onHover", "(Landroid/view/View;Landroid/view/MotionEvent;)Z", peer, e.peer) != 0) return true;
    return has("onHoverEvent", MOTION) ? (int) up("onHoverEvent", MOTION, e.peer) != 0 : onHoverEvent(e);
  }
  boolean onHoverEvent(Motion e) {
    if (!enabled || !clickable && !longClickable && !contextClickable) return false;
    if (e.masked() == 9 || e.masked() == 10) vm.call(peer, "setHovered", "(Z)V", bit(e.masked() == 9));
    return true;
  }
  boolean isDirty() { return drawDirty; }
  void setDuplicateParentStateEnabled(boolean v) { duplicateParentState = v; }
  boolean isDuplicateParentStateEnabled() { return duplicateParentState; }
  boolean getKeepScreenOn() { return keepScreenOn; }
  void setKeepScreenOn(boolean v) { keepScreenOn = v; }
  boolean isOpaque() { return backgroundDrawable != null && (int) vm.call(backgroundDrawable, "getOpacity", "()I") == -1; }

  // ---------------------------------------------------------------- padding, direction, scroll

  int getPaddingLeft() { return padLeft; }
  int getPaddingTop() { return padTop; }
  int getPaddingRight() { return padRight; }
  int getPaddingBottom() { return padBottom; }
  int getPaddingStart() { return rtl() ? padRight : padLeft; }
  int getPaddingEnd() { return rtl() ? padLeft : padRight; }
  boolean isPaddingRelative() { return padStart != Integer.MIN_VALUE || padEnd != Integer.MIN_VALUE; }
  /** What the left and right have when the start or the end that falls there was not said. */
  private int saidLeft, saidRight;
  private void padSides(int dir, int t, int b) {
    int l = dir == 1 ? padEnd : padStart, r = dir == 1 ? padStart : padEnd;
    pad(l == Integer.MIN_VALUE ? saidLeft : l, t, r == Integer.MIN_VALUE ? saidRight : r, b);
  }
  /** Paddings that the background asked for, and may ask for differently in the other direction. */
  private boolean backgroundPads;
  void setPadding(int l, int t, int r, int b) { backgroundPads = false; padStart = padEnd = Integer.MIN_VALUE; pad(l, t, r, b); }
  private void pad(int l, int t, int r, int b) {
    if (l == padLeft && t == padTop && r == padRight && b == padBottom) return;
    padLeft = l;
    padTop = t;
    padRight = r;
    padBottom = b;
    vRequestLayout();
    invalidate();
  }
  void setPaddingRelative(int s, int t, int e, int b) {
    backgroundPads = false;
    padStart = s;
    padEnd = e;
    pad(rtl() ? e : s, t, rtl() ? s : e, b);
  }
  final boolean rtl() { return getLayoutDirection() == 1; }
  int getLayoutDirection() {
    if (!vm.framework.relative()) return 0;
    return switch (directionSpec) {
      case 0, 1 -> directionSpec;
      case 3 -> vm.framework.rtl() ? 1 : 0;
      default -> parent instanceof Widget p ? p.getLayoutDirection() : attachedTo != null || parent == null && attached ? vm.framework.rtl() ? 1 : 0 : 0;
    };
  }
  int getRawLayoutDirection() { return directionSpec; }
  void setLayoutDirection(int v) {
    if (directionSpec == v) return;
    directionSpec = v;
    resolveRtl();
    vRequestLayout();
  }
  /** Apply the direction to relative padding and margins, here and below. */
  void resolveRtl() {
    int dir = getLayoutDirection();
    if (isPaddingRelative()) padSides(dir, padTop, padBottom);
    if (lp != null) lp.resolve(dir);
    if (dir != lastDirection) {
      lastDirection = dir;
      if (backgroundDrawable != null) {
        vm.call(backgroundDrawable, "setLayoutDirection", "(I)Z", dir);
        int[] pad = backgroundPads ? Drawing.padding(vm, backgroundDrawable) : null;
        if (pad != null) pad(pad[0], pad[1], pad[2], pad[3]);
      }
      if (has("onRtlPropertiesChanged", "(I)V")) up("onRtlPropertiesChanged", "(I)V", dir); else onRtlPropertiesChanged(dir);
    }
    for (int i = 0; i < children.size(); i++) if (children.get(i) instanceof Widget w && w.directionSpec == 2) w.resolveRtl();
  }
  private int lastDirection = -1;
  void onRtlPropertiesChanged(int dir) {}
  boolean isLayoutDirectionInherited() { return directionSpec == 2; }
  boolean isLayoutDirectionResolved() { return true; }
  boolean canResolveLayoutDirection() { return true; }
  boolean canResolveTextDirection() { return true; }
  boolean canResolveTextAlignment() { return true; }
  int getTextDirection() { return textDirection == 0 ? 1 : textDirection; }
  int getRawTextDirection() { return textDirection; }
  void setTextDirection(int v) { if (textDirection != v) { textDirection = v; vRequestLayout(); invalidate(); } }
  int getTextAlignment() { return textAlign == 0 ? parent instanceof Widget p ? p.getTextAlignment() : 1 : textAlign; }
  int getRawTextAlignment() { return textAlign; }
  void setTextAlignment(int v) { if (textAlign != v) { textAlign = v; vRequestLayout(); invalidate(); } }

  int getScrollX() { return scrollX; }
  int getScrollY() { return scrollY; }
  void setScrollX(int v) { vScrollTo(v, scrollY); }
  void setScrollY(int v) { vScrollTo(scrollX, v); }
  void scrollBy(int x, int y) { vScrollTo(scrollX + x, scrollY + y); }
  final void vScrollTo(int x, int y) { if (has("scrollTo", "(II)V")) up("scrollTo", "(II)V", x, y); else scrollTo(x, y); }
  void scrollTo(int x, int y) {
    if (x == scrollX && y == scrollY) return;
    int ox = scrollX, oy = scrollY;
    scrollX = x;
    scrollY = y;
    if (has("onScrollChanged", "(IIII)V")) up("onScrollChanged", "(IIII)V", x, y, ox, oy); else onScrollChanged(x, y, ox, oy);
    awakenScrollBars();
    invalidate();
  }
  void onScrollChanged(int x, int y, int ox, int oy) {
    if (scrollListener != null) vm.call(scrollListener, "onScrollChange", "(Landroid/view/View;IIII)V", peer, x, y, ox, oy);
    Win win = attachedWin();
    if (win != null) win.scrolled = true;
  }
  void setOnScrollChangeListener(Object o) { scrollListener = o; }
  void computeScroll() {}
  int computeHorizontalScrollExtent() { return width; }
  int computeHorizontalScrollOffset() { return scrollX; }
  int computeHorizontalScrollRange() { return width; }
  int computeVerticalScrollExtent() { return height; }
  int computeVerticalScrollOffset() { return scrollY; }
  int computeVerticalScrollRange() { return height; }
  final int extent(String name) {
    return has(name, "()I") ? (int) up(name, "()I") : switch (name) {
      case "computeHorizontalScrollExtent" -> computeHorizontalScrollExtent();
      case "computeHorizontalScrollOffset" -> computeHorizontalScrollOffset();
      case "computeHorizontalScrollRange" -> computeHorizontalScrollRange();
      case "computeVerticalScrollExtent" -> computeVerticalScrollExtent();
      case "computeVerticalScrollOffset" -> computeVerticalScrollOffset();
      default -> computeVerticalScrollRange();
    };
  }
  /** What a kind of view adds to its accessibility node. Returns the standard actions it supports. */
  int accessible(Obj info) { return 0; }
  /** An accessibility action of this kind of view. */
  boolean act(int action, Obj args) { return false; }
  /** The node of a view that scrolls its content. */
  final int scrollable(Obj info) {
    boolean on = canScrollVertically(1) || canScrollHorizontally(1), back = canScrollVertically(-1) || canScrollHorizontally(-1);
    if (!enabled || !on && !back) return 0;
    Beans.set(info, "scrollable", 1);
    return (on ? AccessNodes.SCROLL_FORWARD : 0) | (back ? AccessNodes.SCROLL_BACKWARD : 0);
  }
  final boolean scrolls() { return canScrollVertically(1) || canScrollVertically(-1) || canScrollHorizontally(1) || canScrollHorizontally(-1); }
  boolean canScrollVertically(int direction) { return canScroll("Vertical", direction); }
  boolean canScrollHorizontally(int direction) { return canScroll("Horizontal", direction); }
  private boolean canScroll(String axis, int direction) {
    int offset = extent("compute" + axis + "ScrollOffset");
    int range = extent("compute" + axis + "ScrollRange") - extent("compute" + axis + "ScrollExtent");
    return range != 0 && (direction < 0 ? offset > 0 : offset < range - 1);
  }
  boolean isHorizontalScrollBarEnabled() { return horizontalBar; }
  boolean isVerticalScrollBarEnabled() { return verticalBar; }
  void setHorizontalScrollBarEnabled(boolean v) { horizontalBar = v; }
  void setVerticalScrollBarEnabled(boolean v) { verticalBar = v; }
  int getScrollBarStyle() { return scrollBarStyle; }
  void setScrollBarStyle(int v) { scrollBarStyle = v; }
  int getScrollBarSize() { return scrollBarSize; }
  void setScrollBarSize(int v) { scrollBarSize = v; }
  boolean fadeBars = true;
  int fadeDelay = 300, fadeDuration = 250;
  long barsUntil;
  void setScrollbarFadingEnabled(boolean v) { fadeBars = v; }
  boolean isScrollbarFadingEnabled() { return fadeBars; }
  void setScrollBarFadeDuration(int v) { fadeDuration = v; }
  void setScrollBarDefaultDelayBeforeFade(int v) { fadeDelay = v; }
  int getScrollBarFadeDuration() { return fadeDuration; }
  int getScrollBarDefaultDelayBeforeFade() { return fadeDelay; }
  int getVerticalScrollbarWidth() { return verticalBar ? scrollBarSize : 0; }
  int getHorizontalScrollbarHeight() { return horizontalBar ? scrollBarSize : 0; }
  boolean awakenScrollBars() { return awakenScrollBars(fadeDelay); }
  boolean awakenScrollBars(int delay) { return awakenScrollBars(delay, true); }
  boolean awakenScrollBars(int delay, boolean invalidate) {
    if (!horizontalBar && !verticalBar) return false;
    barsUntil = vm.framework.now() + delay + fadeDuration;
    vm.framework.loopers.postMain(this::vInvalidate, delay + fadeDuration + 1);
    return true;
  }
  void flashScrollBars() { awakenScrollBars(); }
  void setScrollContainer(boolean v) { scrollContainer = v; }
  boolean isScrollContainer() { return scrollContainer; }
  void setOverScrollMode(int v) { overScrollMode = v; }
  int getOverScrollMode() { return overScrollMode; }
  int fadingLength = 24;
  boolean fadeH, fadeV;
  void setFadingEdgeLength(int v) { fadingLength = v; invalidate(); }
  void setVerticalFadingEdgeEnabled(boolean v) { if (fadeV != v) { fadeV = v; invalidate(); } }
  void setHorizontalFadingEdgeEnabled(boolean v) { if (fadeH != v) { fadeH = v; invalidate(); } }
  boolean isVerticalFadingEdgeEnabled() { return fadeV; }
  boolean isHorizontalFadingEdgeEnabled() { return fadeH; }
  int getVerticalFadingEdgeLength() { return fadeV ? fadingLength : 0; }
  int getHorizontalFadingEdgeLength() { return fadeH ? fadingLength : 0; }
  void setScrollIndicators(int v) { setScrollIndicators(v, 0x3f); }
  void setScrollIndicators(int v, int mask) {
    int next = scrollIndicators & ~mask | v & mask;
    if (next == scrollIndicators) return;
    scrollIndicators = next;
    if (next != 0 && indicator == null) indicator = Drawables.vmColor(vm, 0x1f000000 | new Attrs(vm, (Obj) context, null, 0, 0).color(A.colorForeground, 0) & 0xffffff);
    invalidate();
  }
  private Obj indicator;
  /** Lines at the edges behind which there is more: 1 top, 2 bottom, 4 left, 8 right, 16 start, 32 end. */
  private void drawIndicators(GuestCanvas c) {
    int all = scrollIndicators, line = Math.round(Resources.units().dp());
    if ((all & 16) != 0) all |= rtl() ? 8 : 4;
    if ((all & 32) != 0) all |= rtl() ? 4 : 8;
    if ((all & 1) != 0 && canScrollVertically(-1)) indicator(c, 0, 0, width, line);
    if ((all & 2) != 0 && canScrollVertically(1)) indicator(c, 0, height - line, width, height);
    if ((all & 4) != 0 && canScrollHorizontally(-1)) indicator(c, 0, 0, line, height);
    if ((all & 8) != 0 && canScrollHorizontally(1)) indicator(c, width - line, 0, width, height);
  }
  private void indicator(GuestCanvas c, int l, int t, int r, int b) {
    Drawing.bounds(vm, indicator, l, t, r, b);
    Drawing.at(c, scrollX, scrollY, () -> Drawing.draw(vm, indicator, c));
  }
  int getScrollIndicators() { return scrollIndicators; }
  void setNestedScrollingEnabled(boolean v) { nestedScrolling = v; }
  boolean isNestedScrollingEnabled() { return nestedScrolling; }
  boolean overScrollBy(int dx, int dy, int x, int y, int rangeX, int rangeY, int maxX, int maxY, boolean touch) {
    int nx = x + dx, ny = y + dy;
    int mx = overScrollMode == 2 ? 0 : maxX, my = overScrollMode == 2 ? 0 : maxY;
    int cx = Math.max(-mx, Math.min(rangeX + mx, nx)), cy = Math.max(-my, Math.min(rangeY + my, ny));
    if (has("onOverScrolled", "(IIZZ)V")) up("onOverScrolled", "(IIZZ)V", cx, cy, bit(cx != nx), bit(cy != ny));
    else onOverScrolled(cx, cy, cx != nx, cy != ny);
    return cx != nx || cy != ny;
  }
  void onOverScrolled(int x, int y, boolean cx, boolean cy) {}

  // ---------------------------------------------------------------- nested scrolling as a child

  Widget nestedParent;
  final Obj nestedParentPeer() { return nestedParent == null ? null : nestedParent.peer; }
  boolean startNestedScroll(int axes) {
    if (nestedParent != null) return true;
    if (!nestedScrolling) return false;
    Widget child = this;
    for (View p = parent; p instanceof Widget w; p = p.parent) {
      if ((int) vm.call(w.peer, "onStartNestedScroll", "(Landroid/view/View;Landroid/view/View;I)Z", child.peer, peer, axes) != 0) {
        nestedParent = w;
        vm.call(w.peer, "onNestedScrollAccepted", "(Landroid/view/View;Landroid/view/View;I)V", child.peer, peer, axes);
        return true;
      }
      child = w;
    }
    return false;
  }
  void stopNestedScroll() {
    if (nestedParent != null) vm.call(nestedParent.peer, "onStopNestedScroll", "(Landroid/view/View;)V", peer);
    nestedParent = null;
  }
  boolean hasNestedScrollingParent() { return nestedParent != null; }
  boolean dispatchNestedPreScroll(int dx, int dy, int[] consumed, int[] offset) {
    if (nestedParent == null || dx == 0 && dy == 0) { if (offset != null) offset[0] = offset[1] = 0; return false; }
    int[] at = new int[2], after = new int[2];
    getLocationInWindow(at);
    if (consumed == null) consumed = new int[2];
    consumed[0] = consumed[1] = 0;
    vm.call(nestedParent.peer, "onNestedPreScroll", "(Landroid/view/View;II[I)V", peer, dx, dy, consumed);
    getLocationInWindow(after);
    if (offset != null) { offset[0] = after[0] - at[0]; offset[1] = after[1] - at[1]; }
    return consumed[0] != 0 || consumed[1] != 0;
  }
  boolean dispatchNestedScroll(int cx, int cy, int ux, int uy, int[] offset) {
    if (nestedParent == null || cx == 0 && cy == 0 && ux == 0 && uy == 0) { if (offset != null) offset[0] = offset[1] = 0; return false; }
    int[] at = new int[2], after = new int[2];
    getLocationInWindow(at);
    vm.call(nestedParent.peer, "onNestedScroll", "(Landroid/view/View;IIII)V", peer, cx, cy, ux, uy);
    getLocationInWindow(after);
    if (offset != null) { offset[0] = after[0] - at[0]; offset[1] = after[1] - at[1]; }
    return true;
  }
  boolean dispatchNestedFling(float vx, float vy, boolean consumed) {
    return nestedParent != null && (int) vm.call(nestedParent.peer, "onNestedFling", "(Landroid/view/View;FFZ)Z", peer,
        Float.floatToIntBits(vx), Float.floatToIntBits(vy), bit(consumed)) != 0;
  }
  boolean dispatchNestedPreFling(float vx, float vy) {
    return nestedParent != null && (int) vm.call(nestedParent.peer, "onNestedPreFling", "(Landroid/view/View;FF)Z", peer,
        Float.floatToIntBits(vx), Float.floatToIntBits(vy)) != 0;
  }

  // ---------------------------------------------------------------- drawing

  void invalidate() {
    if (noInvalidate) return;
    drawDirty = true;
    if (parent instanceof Widget p) p.childDirty();
    else if (attachedTo != null) attachedTo.requestDraw();
    vm.framework.invalidate();
    tellParents(this);
  }
  /** Parents that asked hear that something below them changed: one that draws a child into a bitmap redraws it then. */
  final void tellParents(Widget target) {
    for (Widget child = this; child.parent instanceof Group g; child = g) if (g.hearsDescendants()) {
      g.up("onDescendantInvalidated", Group.DESCENDANT, child.peer, target.peer); // its super call goes on from there
      return;
    }
  }
  final void childDirty() {
    for (View v = this; v instanceof Widget w && !w.childDirty; v = v.parent) {
      w.childDirty = true;
      if (w.attachedTo != null) w.attachedTo.requestDraw();
    }
  }
  void invalidate(int l, int t, int r, int b) { invalidate(); }
  void invalidate(Obj rect) { invalidate(); }
  void postInvalidate() {
    if (vm.threads.isMain()) vInvalidate();
    else vm.framework.loopers.postMain(this::vInvalidate);
  }
  void postInvalidateDelayed(long d) { vm.framework.loopers.postMain(this::vInvalidate, d); }
  void postInvalidateDelayed(long d, int l, int t, int r, int b) { postInvalidateDelayed(d); }
  void postInvalidate(int l, int t, int r, int b) { postInvalidate(); }
  void postInvalidateOnAnimation() { vm.framework.loopers.postMain(this::vInvalidate, 16); }
  void postInvalidateOnAnimation(int l, int t, int r, int b) { postInvalidateOnAnimation(); }
  void invalidateDrawable(Obj d) {
    if (has("verifyDrawable", "(Landroid/graphics/drawable/Drawable;)Z") ? (int) up("verifyDrawable", "(Landroid/graphics/drawable/Drawable;)Z", d) != 0 : verifyDrawable(d))
      vInvalidate(d);
  }
  void scheduleDrawable(Obj d, Object what, long when) {
    if (scheduled == null) scheduled = new java.util.IdentityHashMap<>();
    List<Object> own = scheduled.computeIfAbsent(d, x -> new ArrayList<>());
    own.removeIf(x -> x == what);
    own.add(what);
    vm.framework.loopers.post(peer, what, Math.max(0, when - vm.framework.now()));
  }
  void unscheduleDrawable(Obj d, Object what) { if (scheduled != null && scheduled.get(d) != null) scheduled.get(d).removeIf(x -> x == what); vm.framework.loopers.remove(peer, what); }
  void unscheduleDrawable(Obj d) { List<Object> own = scheduled == null ? null : scheduled.remove(d); if (own != null) for (Object what : own) vm.framework.loopers.remove(peer, what); }
  private java.util.Map<Obj, List<Object>> scheduled;
  boolean verifyDrawable(Obj d) { return d == backgroundDrawable || d == foregroundDrawable; }
  void invalidateOutline() { outlineDirty = true; invalidate(); }
  boolean outlineDirty = true;
  boolean willNotDraw() { return skipDraw; }
  void setWillNotDraw(boolean v) { if (skipDraw != v) { skipDraw = v; invalidate(); } }
  void setWillNotCacheDrawing(boolean v) {}
  boolean willNotCacheDrawing() { return true; }
  int getLayerType() { return layerType; }
  void setLayerType(int type, Obj paint) { layerType = type; layerPaint = type == 0 ? null : paint; invalidate(); }
  void setLayerPaint(Obj paint) { layerPaint = paint; invalidate(); }
  void buildLayer() {}
  boolean hasOverlappingRendering() { return true; }
  boolean overlapping = true;
  void forceHasOverlappingRendering(boolean v) { forcedOverlap = v; overlapping = v; }
  void setDrawingCacheEnabled(boolean v) { cache = v; }
  boolean isDrawingCacheEnabled() { return cache; }
  private int cacheQuality, cacheColor;
  private Obj cached;
  void setDrawingCacheQuality(int v) { cacheQuality = v; }
  int getDrawingCacheQuality() { return cacheQuality; }
  void setDrawingCacheBackgroundColor(int v) { cacheColor = v; }
  int getDrawingCacheBackgroundColor() { return cacheColor; }
  void destroyDrawingCache() { cached = null; }
  void buildDrawingCache() { cached = snapshot(cacheColor); }
  void buildDrawingCache(boolean scale) { buildDrawingCache(); }
  Obj getDrawingCache() { return cache ? snapshot(cacheColor) : cached; }
  Obj getDrawingCache(boolean scale) { return getDrawingCache(); }
  boolean cache;
  final Obj snapshot() { return snapshot(0); }
  private Obj snapshot(int color) {
    if (width <= 0 || height <= 0) return null;
    var image = GuestCanvas.buffer(width, height);
    if (color != 0) { var g = image.createGraphics(); g.setColor(new java.awt.Color(color, true)); g.fillRect(0, 0, width, height); g.dispose(); }
    try (GuestCanvas canvas = new GuestCanvas(GuestCanvas.graphics(image), width, height, null)) {
      canvas.concat(AffineTransform.getTranslateInstance(-scrollX, -scrollY));
      vDraw(canvas.peer);
    }
    return Bitmaps.peer(vm, image);
  }

  /** Ask the parents to leave the rest of a gesture to this view. */
  final void claim(boolean on) {
    if (parent != null) vm.call(parent.peer, "requestDisallowInterceptTouchEvent", "(Z)V", on ? 1 : 0);
  }

  /** How a parent has a view drawn. A group that does not draw itself passes straight to its children, unless it has a background. */
  final void vRender(Obj canvas) {
    if (!skipDraw || backgroundDrawable != null || foregroundDrawable != null) { vDraw(canvas); return; }
    vDispatchDraw(canvas);
    if (overlay != null) ((Overlay) overlay.data).draw(canvas);
  }
  final void vDraw(Obj canvas) { if (has("draw", CANVAS)) up("draw", CANVAS, canvas); else draw(canvas); }

  /** Draw background, content, children and decorations at the view's own origin. */
  void draw(Obj canvas) {
    GuestCanvas c = (GuestCanvas) canvas.data;
    background(c);
    FadingEdges.around(this, c, () -> {
      if (has("onDraw", CANVAS)) c.onDraw(this); else onDraw(canvas);
      if (this instanceof Group || this instanceof Surfaces.Surface || has("dispatchDraw", CANVAS)) vDispatchDraw(canvas);
    });
    if (overlay != null) ((Overlay) overlay.data).draw(canvas);
    if (has("onDrawForeground", CANVAS)) up("onDrawForeground", CANVAS, canvas); else onDrawForeground(canvas);
  }
  final void vDispatchDraw(Obj canvas) { if (has("dispatchDraw", CANVAS)) up("dispatchDraw", CANVAS, canvas); else dispatchDraw(canvas); }

  final void background(GuestCanvas c) {
    if (backgroundDrawable == null) return;
    if (boundsDirty) {
      Drawing.bounds(vm, backgroundDrawable, 0, 0, width, height);
      boundsDirty = false;
    }
    Drawing.at(c, scrollX, scrollY, () -> Drawing.draw(vm, backgroundDrawable, c));
  }
  void onDraw(Obj canvas) {}
  void dispatchDraw(Obj canvas) {}
  void onDrawForeground(Obj canvas) {
    GuestCanvas c = (GuestCanvas) canvas.data;
    if (scrollIndicators != 0) drawIndicators(c);
    if (horizontalBar || verticalBar) Drawing.scrollBars(this, c);
    if (foregroundDrawable != null) {
      if (foregroundGravity == 119) Drawing.bounds(vm, foregroundDrawable, 0, 0, width, height);
      else {
        int w = Drawing.intrinsic(vm, foregroundDrawable, true), h = Drawing.intrinsic(vm, foregroundDrawable, false);
        int[] box = Gravity.apply(foregroundGravity, w, h, 0, 0, width, height, rtl());
        Drawing.bounds(vm, foregroundDrawable, box[0], box[1], box[2], box[3]);
      }
      Drawing.at(c, scrollX, scrollY, () -> Drawing.draw(vm, foregroundDrawable, c));
    }
  }

  /** Called for the root by a screenshot or window. */
  void draw(Graphics2D g, View focus) {
    if (visibility != 0 || width == 0 || height == 0) return;
    try (GuestCanvas c = new GuestCanvas((Graphics2D) g.create(), width, height, focus)) {
      c.concat(AffineTransform.getTranslateInstance(left - l, top - t));
      Drawing.child(this, c);
    }
  }

  Obj getBackground() { return backgroundDrawable; }
  void setBackground(Obj d) { if (has("setBackgroundDrawable", "(Landroid/graphics/drawable/Drawable;)V")) up("setBackgroundDrawable", "(Landroid/graphics/drawable/Drawable;)V", d); else setBackgroundDrawable(d); }
  int backgroundRes;
  void setBackgroundDrawable(Obj d) {
    if (d == backgroundDrawable) return;
    backgroundRes = 0;
    if (backgroundDrawable != null) vm.call(backgroundDrawable, "setCallback", "(Landroid/graphics/drawable/Drawable$Callback;)V", (Object) null);
    backgroundDrawable = d;
    boundsDirty = outlineDirty = true;
    if (d != null) {
      if (attached || lastDirection >= 0) vm.call(d, "setLayoutDirection", "(I)Z", getLayoutDirection());
      int[] pad = Drawing.padding(vm, d);
      if (pad != null) { setPadding(pad[0], pad[1], pad[2], pad[3]); backgroundPads = true; }
      vm.call(d, "setCallback", "(Landroid/graphics/drawable/Drawable$Callback;)V", peer);
      Drawing.state(vm, d, getDrawableState());
      vm.call(d, "setVisible", "(ZZ)Z", bit(visibility == 0), 0);
      tint(d, backgroundTint, backgroundTintMode);
    }
    vRequestLayout();
    invalidate();
  }
  final void tint(Obj d, Obj list, Obj mode) {
    if (d == null) return;
    if (list != null) vm.call(d, "setTintList", "(" + Colors.LIST + ")V", list);
    if (mode != null) vm.call(d, "setTintMode", "(Landroid/graphics/PorterDuff$Mode;)V", mode);
  }
  void setBackgroundColor(int argb) {
    if (backgroundDrawable != null && backgroundDrawable.type.equals("Landroid/graphics/drawable/ColorDrawable;")) {
      Obj d = (Obj) vm.call(backgroundDrawable, "mutate", "()Landroid/graphics/drawable/Drawable;");
      vm.call(d, "setColor", "(I)V", argb); // which invalidates this view if the color is another
    } else setBackground(Drawables.vmColor(vm, argb));
  }
  void setBackgroundResource(int id) {
    if (id != 0 && id == backgroundRes) return;
    setBackground(id == 0 ? null : drawable(id));
    backgroundRes = id;
  }
  final Obj drawable(int id) { return Attrs.drawable(vm, Themes.of(vm, (Obj) context), id); }
  void setBackgroundTintList(Obj v) { backgroundTint = v; retint(backgroundDrawable, v, backgroundTintMode); }
  Obj getBackgroundTintList() { return backgroundTint; }
  void setBackgroundTintMode(Obj v) { backgroundTintMode = v; retint(backgroundDrawable, backgroundTint, v); }
  Obj getBackgroundTintMode() { return backgroundTintMode; }
  void setBackgroundTintBlendMode(Obj v) { setBackgroundTintMode(blend(v)); }
  private void retint(Obj d, Obj list, Obj mode) {
    if (d == null) return;
    vm.call(d, "setTintList", "(" + Colors.LIST + ")V", list);
    if (mode != null) vm.call(d, "setTintMode", "(Landroid/graphics/PorterDuff$Mode;)V", mode);
    invalidate();
  }
  Obj getForeground() { return foregroundDrawable; }
  void setForeground(Obj d) {
    if (d == foregroundDrawable) return;
    if (foregroundDrawable != null) vm.call(foregroundDrawable, "setCallback", "(Landroid/graphics/drawable/Drawable$Callback;)V", (Object) null);
    foregroundDrawable = d;
    if (d != null) {
      vm.call(d, "setCallback", "(Landroid/graphics/drawable/Drawable$Callback;)V", peer);
      Drawing.state(vm, d, getDrawableState());
      tint(d, foregroundTint, foregroundTintMode);
    }
    invalidate();
  }
  int getForegroundGravity() { return foregroundGravity; }
  void setForegroundGravity(int v) { if (foregroundGravity != v) { foregroundGravity = v; invalidate(); } }
  void setForegroundTintList(Obj v) { foregroundTint = v; retint(foregroundDrawable, v, foregroundTintMode); }
  Obj getForegroundTintList() { return foregroundTint; }
  void setForegroundTintMode(Obj v) { foregroundTintMode = v; retint(foregroundDrawable, foregroundTint, v); }
  Obj getOutlineProvider() { return outlineProvider; }
  void setOutlineProvider(Obj v) { outlineProvider = v; outlineOff = v == null; invalidateOutline(); }
  void setClipToOutline(boolean v) { if (clipOutline != v) { clipOutline = v; invalidate(); } }
  boolean getClipToOutline() { return clipOutline; }
  int ambientShadow = 0xff000000, spotShadow = 0xff000000;
  void setOutlineAmbientShadowColor(int v) { if (ambientShadow != v) { ambientShadow = v; invalidate(); } }
  void setOutlineSpotShadowColor(int v) { if (spotShadow != v) { spotShadow = v; invalidate(); } }
  int getOutlineAmbientShadowColor() { return ambientShadow; }
  int getOutlineSpotShadowColor() { return spotShadow; }
  Obj getClipBounds() { return clipBounds; }
  boolean getClipBounds(Obj out) { if (clipBounds == null) return false; vm.call(out, "set", "(Landroid/graphics/Rect;)V", clipBounds); return true; }
  void setClipBounds(Obj rect) {
    if (rect == clipBounds || rect != null && clipBounds != null && (int) vm.call(rect, "equals", "(Ljava/lang/Object;)Z", clipBounds) != 0) return;
    if (rect == null) clipBounds = null;
    else {
      clipBounds = vm.allocate("Landroid/graphics/Rect;");
      vm.call(clipBounds, "<init>", "(Landroid/graphics/Rect;)V", rect);
    }
    invalidate();
  }
  Obj getOverlay() {
    if (overlay == null) overlay = Overlay.make(vm, this);
    return overlay;
  }
  Obj renderEffect;
  void setRenderEffect(Obj v) { if (renderEffect != v) { renderEffect = v; invalidate(); } }
  boolean forceDark = true;
  void setForceDarkAllowed(boolean v) { forceDark = v; }
  boolean isForceDarkAllowed() { return forceDark; }
  void setRequestedFrameRate(float v) { frameContentVelocity = v; }
  float getRequestedFrameRate() { return frameContentVelocity instanceof Float f ? f : 0; }
  void setFrameContentVelocity(float v) { contentVelocity = v; }
  void onStartTemporaryDetach() {}
  void onFinishTemporaryDetach() {}
  void dispatchStartTemporaryDetach() { temporary = true; vm.call(peer, "onStartTemporaryDetach", "()V"); }
  void dispatchFinishTemporaryDetach() { temporary = false; vm.call(peer, "onFinishTemporaryDetach", "()V"); }

  // ---------------------------------------------------------------- animation

  Obj animate() {
    if (animator == null) animator = Animations.Property.make(vm, this);
    return animator;
  }
  void setStateListAnimator(Obj v) {
    if (stateAnimator != null) vm.framework.animators.target(stateAnimator, null);
    stateAnimator = v;
    if (v != null) {
      vm.framework.animators.target(v, this);
      vm.framework.animators.select(v, getDrawableState());
    }
  }
  Obj getStateListAnimator() { return stateAnimator; }
  void startAnimation(Obj a) {
    vm.call(a, "setStartTime", "(J)V", -1L);
    setAnimation(a);
    invalidate();
  }
  void setAnimation(Obj a) {
    if (animation != null && a == null) animation.detach();
    animation = a == null ? null : ((Animations.View) a.data);
    if (animation != null) animation.reset();
    if (animation != null) vm.framework.animators.run(this);
  }
  Obj getAnimation() { return animation == null ? null : animation.peer; }
  void clearAnimation() {
    if (animation == null) return;
    animation.detach();
    animation = null;
    invalidate();
  }
  void onAnimationStart() {}
  void onAnimationEnd() {}

  // ---------------------------------------------------------------- focus

  boolean isFocused() { return focused; }
  boolean hasFocus() {
    for (View v = focusNow(); v != null; v = v.parent) if (v == this) return true;
    return focused;
  }
  View findFocus() { return hasFocus() ? focusNow() : null; }
  /** The focused view of a tree no window shows yet, kept by its top view. */
  View loose;
  private View focusNow() {
    Win win = attachedWin();
    return win != null ? win.focus : top() instanceof Widget w ? w.loose : null;
  }
  private View top() {
    View v = this;
    while (v.parent != null) v = v.parent;
    return v;
  }
  private void looseFocus(Widget next, int direction, Obj rect) {
    if (!(top() instanceof Widget top) || top.loose == next) return;
    View old = top.loose;
    top.loose = next;
    if (old instanceof Widget w) { w.focused = false; w.focusChanged(false, 0, null); }
    if (next == null) return;
    next.focused = true;
    if (next.parent instanceof Widget) vm.call(next.parent.peer, "requestChildFocus", "(Landroid/view/View;Landroid/view/View;)V", next.peer, next.peer);
    next.focusChanged(true, direction, rect);
  }
  /** Views added with a focus of their own bring it to the tree they joined. */
  final void adoptFocus(Widget child) {
    View next = child.loose;
    child.loose = null;
    if (next == null) return;
    Win win = attachedWin();
    View old = focusNow();
    if (old instanceof Widget w) { w.focused = false; w.focusChanged(false, 0, null); }
    if (win != null) win.focus = next; else if (top() instanceof Widget top) top.loose = next;
    vm.call(peer, "requestChildFocus", "(Landroid/view/View;Landroid/view/View;)V", child.peer, next.peer);
    if (win != null) vm.framework.focusChanged(win);
  }
  boolean isFocusable() { return focusable; }
  int getFocusable() { return focusAuto ? 16 : focusable ? 1 : 0; }
  void setFocusable(boolean v) { setFocusable(v ? 1 : 0); }
  void setFocusable(int v) {
    focusAuto = v == 16;
    focusable = v == 16 ? clickable || isLongClickable() || takesFocus() : v == 1;
    if (!focusable) { focusInTouch = false; if (focused) clearFocus(); }
  }
  boolean takesFocus() { return false; }
  boolean isFocusableInTouchMode() { return focusInTouch; }
  void setFocusableInTouchMode(boolean v) { focusInTouch = v; if (v) { focusable = true; focusAuto = false; } }
  boolean isInTouchMode() { return vm.framework.windows.touchMode; }
  final boolean canTakeFocus() {
    return visibility == 0 && focusable && enabled && (!vm.framework.windows.touchMode || focusInTouch);
  }
  boolean hasFocusable() { return visibility == 0 && focusable && enabled; }
  boolean hasExplicitFocusable() { return visibility == 0 && focusable && !focusAuto; }
  boolean requestFocus() { return requestFocus(130); }
  boolean requestFocus(int direction) { return vRequestFocus(direction, null); }
  final boolean vRequestFocus(int direction, Obj rect) {
    String d = "(ILandroid/graphics/Rect;)Z";
    return has("requestFocus", d) ? (int) up("requestFocus", d, direction, rect) != 0 : requestFocus(direction, rect);
  }
  boolean requestFocus(int direction, Obj rect) { return takeFocus(direction, rect); }
  final boolean takeFocus(int direction, Obj rect) {
    if (!canTakeFocus()) return false;
    for (View p = parent; p != null; p = p.parent) if (p instanceof Group g && g.descendantFocusability == 0x60000 || p.visibility != 0) return false;
    if (focused) return true;
    Win win = attachedWin();
    if (win == null) { looseFocus(this, direction, rect); return true; }
    win.focus(this, direction, rect);
    return true;
  }
  boolean requestFocusFromTouch() {
    if (vm.framework.windows.touchMode) vm.framework.windows.touchMode(false);
    return takeFocus(130, null);
  }
  boolean restoreDefaultFocus() { return requestFocus(130); }
  void clearFocus() {
    Win win = attachedWin();
    if (win == null) { if (hasFocus()) looseFocus(null, 0, null); }
    else if (win.focus != null && hasFocus()) win.clearFocus();
  }
  final void focusChanged(boolean gain, int direction, Obj rect) {
    String d = "(ZILandroid/graphics/Rect;)V";
    if (has("onFocusChanged", d)) up("onFocusChanged", d, bit(gain), direction, rect); else onFocusChanged(gain, direction, rect);
  }
  void onFocusChanged(boolean gain, int direction, Obj rect) {
    if (gain) happened(8); else vPressed(false);
    invalidate();
    if (onFocus != null) vm.call(onFocus, "onFocusChange", "(Landroid/view/View;Z)V", peer, bit(gain));
    vRefresh();
  }
  void setOnFocusChangeListener(Object o) { onFocus = o; }
  Object getOnFocusChangeListener() { return onFocus; }
  View focusSearch(int direction) { Win win = attachedWin(); return win == null ? null : win.search(this, direction); }
  Object getFocusables(int direction) { ArrayList<Object> out = new ArrayList<>(); addFocusables(out, direction); return out; }
  @Hosts.Sig("(Ljava/util/ArrayList;I)") void addFocusables(Object list, int direction) { focusables(list, direction, isInTouchMode() ? 1 : 0); }
  @Hosts.Sig("(Ljava/util/ArrayList;II)") void addFocusables(Object list, int direction, int mode) { focusables(list, direction, mode); }
  @SuppressWarnings("unchecked") void focusables(Object list, int direction, int mode) {
    if (visibility == 0 && focusable && enabled && ((mode & 1) == 0 || focusInTouch)) ((List<Object>) Interpreter.identity(list)).add(peer);
  }
  void setNextFocusLeftId(int v) { nextLeft = v; }
  void setNextFocusRightId(int v) { nextRight = v; }
  void setNextFocusUpId(int v) { nextUp = v; }
  void setNextFocusDownId(int v) { nextDown = v; }
  void setNextFocusForwardId(int v) { nextForward = v; }
  int getNextFocusLeftId() { return nextLeft; }
  int getNextFocusRightId() { return nextRight; }
  int getNextFocusUpId() { return nextUp; }
  int getNextFocusDownId() { return nextDown; }
  int getNextFocusForwardId() { return nextForward; }
  void setNextClusterForwardId(int v) { clusterNext = v; }
  boolean defaultFocus, focusHighlight = true, preferKeep;
  void setFocusedByDefault(boolean v) { defaultFocus = v; }
  boolean isFocusedByDefault() { return defaultFocus; }
  void setDefaultFocusHighlightEnabled(boolean v) { focusHighlight = v; }
  boolean getDefaultFocusHighlightEnabled() { return focusHighlight; }
  void setKeyboardNavigationCluster(boolean v) { keyboardCluster = v; }
  boolean isKeyboardNavigationCluster() { return keyboardCluster; }
  boolean requestRectangleOnScreen(Obj rect) { return requestRectangleOnScreen(rect, false); }
  boolean requestRectangleOnScreen(Obj rect, boolean immediate) {
    boolean scrolled = false;
    Widget child = this;
    Obj area = vm.allocate("Landroid/graphics/Rect;");
    vm.call(area, "<init>", "(Landroid/graphics/Rect;)V", rect);
    for (View p = parent; p instanceof Widget w; p = p.parent) {
      scrolled |= (int) vm.call(w.peer, "requestChildRectangleOnScreen", "(Landroid/view/View;Landroid/graphics/Rect;Z)Z", child.peer, area, bit(immediate)) != 0;
      vm.call(area, "offset", "(II)V", child.l - child.scrollX, child.t - child.scrollY);
      child = w;
    }
    return scrolled;
  }
  boolean hasWindowFocus() { Win win = attachedWin(); return win != null && win.focused; }
  void onWindowFocusChanged(boolean v) { if (!v) { cancelLongPress(); vPressed(false); } vRefresh(); }
  void dispatchWindowFocusChanged(boolean v) {
    if (has("onWindowFocusChanged", "(Z)V")) up("onWindowFocusChanged", "(Z)V", bit(v)); else onWindowFocusChanged(v);
    for (View c : List.copyOf(children)) if (c instanceof Widget w) w.vWindowFocus(v);
  }
  final void vWindowFocus(boolean v) {
    if (has("dispatchWindowFocusChanged", "(Z)V")) up("dispatchWindowFocusChanged", "(Z)V", bit(v)); else dispatchWindowFocusChanged(v);
  }

  // ---------------------------------------------------------------- touch

  boolean clickable() { return clickable || onTouch != null || isLongClickable() || click != null; }
  boolean isClickable() { return clickable; }
  void setClickable(boolean v) { clickable = v; if (focusAuto) focusable = v || isLongClickable() || takesFocus(); }
  boolean isLongClickable() { return longClickable; }
  void setLongClickable(boolean v) { longClickable = v; }
  boolean isContextClickable() { return contextClickable; }
  void setContextClickable(boolean v) { contextClickable = v; }
  private boolean clicksDisabled;
  void setAllowClickWhenDisabled(boolean v) { clicksDisabled = v; }
  void setOnClickListener(Object o) { if (!clickable) setClickable(true); click = o; }
  boolean hasOnClickListeners() { return click != null; }
  boolean hasOnLongClickListeners() { return longClick != null; }
  void setOnLongClickListener(Object o) { if (!longClickable) setLongClickable(true); longClick = o; }
  void setOnContextClickListener(Object o) { contextClickable = true; contextClick = o; }
  void setOnTouchListener(Object o) { onTouch = o; }
  void setOnHoverListener(Object o) { hoverListener = o; }
  void setOnGenericMotionListener(Object o) { genericMotion = o; }
  void setOnKeyListener(Object o) { onKey = o; }
  void setOnDragListener(Object o) { dragListener = o; }
  void setOnCreateContextMenuListener(Object o) { longClickable = true; contextMenu = o; }
  void setOnSystemUiVisibilityChangeListener(Object o) { systemUiListener = o; }
  void playSoundEffect(int v) {} // no guest audio device
  boolean performHapticFeedback(int v) { return performHapticFeedback(v, 0); }
  boolean performHapticFeedback(int v, int flags) {
    return attached && (hapticFeedback || (flags & 1) != 0) && Vibrations.haptic(vm, v);
  }
  void setHapticFeedbackEnabled(boolean v) { hapticFeedback = v; }
  boolean isHapticFeedbackEnabled() { return hapticFeedback; }
  void setSoundEffectsEnabled(boolean v) { soundEffects = v; }
  boolean isSoundEffectsEnabled() { return soundEffects; }
  void setFilterTouchesWhenObscured(boolean v) { filterTouches = v; }
  boolean getFilterTouchesWhenObscured() { return filterTouches; }
  boolean callOnClick() { return listener(); }
  private boolean listener() {
    if (click == null) return false;
    if (click instanceof Runnable run) run.run();
    else vm.call(click, "onClick", "(Landroid/view/View;)V", peer);
    return true;
  }
  boolean performClick() { boolean heard = listener(); happened(1); return heard; }
  boolean performLongClick() {
    happened(2);
    Object listener = longClick;
    boolean handled = listener != null && (int) vm.call(listener, "onLongClick", "(Landroid/view/View;)Z", peer) != 0;
    if (!handled && !defaultLongClick()) return false;
    if (!handled || !vm.hasMethod(listener, "onLongClickUseDefaultHapticFeedback", "(Landroid/view/View;)Z")
        || (int) vm.call(listener, "onLongClickUseDefaultHapticFeedback", "(Landroid/view/View;)Z", peer) != 0) {
      if (has("performHapticFeedback", "(I)Z")) up("performHapticFeedback", "(I)Z", 0); // LONG_PRESS
      else performHapticFeedback(0);
    }
    return true;
  }
  boolean defaultLongClick() {
    if (showContextMenu()) return true;
    return tooltip != null && Tooltips.show(this);
  }
  boolean performLongClick(float x, float y) { return vLongClick(); }
  final boolean vLongClick() { return has("performLongClick", "()Z") ? (int) up("performLongClick", "()Z") != 0 : performLongClick(); }
  boolean performContextClick() { return contextClick != null && (int) vm.call(contextClick, "onContextClick", "(Landroid/view/View;)Z", peer) != 0; }
  boolean showContextMenu() { return Menus.context(this); }
  boolean showContextMenu(float x, float y) { return showContextMenu(); }

  boolean dispatchTouchEvent(Motion e) {
    if (e.masked() == 0) stopNestedScroll();
    boolean handled = false;
    if (onTouch != null && enabled) handled = (int) vm.call(onTouch, "onTouch", "(Landroid/view/View;Landroid/view/MotionEvent;)Z", peer, e.peer) != 0;
    if (!handled) handled = vOnTouch(e);
    int action = e.masked();
    if (action == 1 || action == 3 || action == 0 && !handled) stopNestedScroll();
    return handled;
  }

  final boolean pointIn(float x, float y, float slop) { return x >= -slop && y >= -slop && x < width + slop && y < height + slop; }

  boolean onTouchEvent(Motion e) {
    boolean can = clickable || longClickable || contextClickable;
    if (!enabled && !clicksDisabled) { if (e.masked() == 1 && pressed) vPressed(false); return can; }
    if (touchDelegate != null && (int) vm.call(touchDelegate, "onTouchEvent", MOTION, e.peer) != 0) return true;
    if (!can && tooltip == null) return false;
    switch (e.masked()) {
      case 0 -> {
        longPressed = false;
        boolean scrolling = false;
        for (View p = parent; p instanceof Group g; p = p.parent)
          if (g.vDelayPress()) { scrolling = true; break; }
        if (scrolling) {
          prepressed = true;
          float x = e.x(), y = e.y();
          Object check = tapCheck = new Object();
          vm.framework.loopers.postMain(() -> {
            if (tapCheck != check) return;
            prepressed = false;
            press(x, y);
            checkLongPress(Scrollers.Config.getLongPressTimeout() - Scrollers.Config.getTapTimeout());
          }, Scrollers.Config.getTapTimeout());
        } else {
          press(e.x(), e.y());
          checkLongPress(Scrollers.Config.getLongPressTimeout());
        }
      }
      case 1 -> {
        if (pressed || prepressed) {
          boolean took = false;
          if (focusable && focusInTouch && !focused) took = requestFocus(130);
          if (prepressed) press(e.x(), e.y());
          if (!longPressed) {
            longPress = null;
            // The click runs after the pressed state had its turn, as on a device.
            if (!took && clickable) vm.framework.loopers.postMain(() -> { if (attached || click != null) vClick(); });
          }
          boolean brief = prepressed;
          vm.framework.loopers.postMain(() -> vPressed(false), brief ? Scrollers.Config.getPressedStateDuration() : 0);
          tapCheck = null;
          prepressed = false;
        }
      }
      case 3 -> {
        vPressed(false);
        tapCheck = longPress = null;
        prepressed = longPressed = false;
      }
      case 2 -> {
        vHotspot(e.x(), e.y());
        if (!pointIn(e.x(), e.y(), 16)) {
          tapCheck = longPress = null;
          prepressed = false;
          if (pressed) vPressed(false);
        }
      }
      default -> {}
    }
    return true;
  }
  private void press(float x, float y) { vHotspot(x, y); vPressed(true); }
  final void vHotspot(float x, float y) {
    if (has("drawableHotspotChanged", "(FF)V")) up("drawableHotspotChanged", "(FF)V", Float.floatToIntBits(x), Float.floatToIntBits(y));
    else drawableHotspotChanged(x, y);
  }
  private void checkLongPress(int delay) {
    if (!longClickable && tooltip == null) return;
    Object check = longPress = new Object();
    vm.framework.loopers.postMain(() -> {
      if (longPress != check || !pressed) return;
      if (vLongClick()) longPressed = true;
    }, delay);
  }
  void cancelLongPress() { longPress = null; tapCheck = null; }
  void cancelPendingInputEvents() { cancelLongPress(); }
  void onCancelPendingInputEvents() { cancelLongPress(); }
  void setTouchDelegate(Object v) { touchDelegate = v; }
  Object getTouchDelegate() { return touchDelegate; }
  /** Hovering goes to dispatchHoverEvent, the wheel to what is under the pointer, and a joystick to the focus. */
  boolean dispatchGenericMotionEvent(Motion e) {
    if ((e.source & 2) != 0) {
      if (e.masked() == 7 || e.masked() == 9 || e.masked() == 10) { if (vHover(e)) return true; }
      else if (has("dispatchGenericPointerEvent", MOTION) ? (int) up("dispatchGenericPointerEvent", MOTION, e.peer) != 0 : dispatchGenericPointerEvent(e)) return true;
    } else if (dispatchGenericFocusedEvent(e)) return true;
    if (genericMotion != null && enabled && (int) vm.call(genericMotion, "onGenericMotion", "(Landroid/view/View;Landroid/view/MotionEvent;)Z", peer, e.peer) != 0) return true;
    return has("onGenericMotionEvent", MOTION) ? (int) up("onGenericMotionEvent", MOTION, e.peer) != 0 : onGenericMotionEvent(e);
  }
  final boolean vGeneric(Motion e) { return has("dispatchGenericMotionEvent", MOTION) ? (int) up("dispatchGenericMotionEvent", MOTION, e.peer) != 0 : dispatchGenericMotionEvent(e); }
  boolean onGenericMotionEvent(Motion e) { return false; }
  boolean onTrackballEvent(Motion e) { return false; }
  boolean onFilterTouchEventForSecurity(Motion e) { return true; }
  void requestUnbufferedDispatch(Motion e) {}
  void requestUnbufferedDispatch(int source) {}
  boolean dispatchDragEvent(Drags.Event e) { boolean in = e.drag.inside(this, e); return (e.action == Drags.STARTED || !in) && e.drag.at(this, e) || in; }
  final boolean dragHandler(Obj e) {
    if (enabled && dragListener != null && (int) vm.call(dragListener, "onDrag", "(Landroid/view/View;Landroid/view/DragEvent;)Z", peer, e) != 0) return true;
    return has("onDragEvent", "(Landroid/view/DragEvent;)Z") ? (int) up("onDragEvent", "(Landroid/view/DragEvent;)Z", e) != 0 : onDragEvent((Drags.Event) e.data);
  }
  boolean onDragEvent(Drags.Event e) { return false; }
  void setPointerIcon(Obj v) { pointerIcon = v; }
  Obj getPointerIcon() { return pointerIcon; }
  Obj onResolvePointerIcon(Motion e, int index) { return pointerIcon; }
  boolean pointerCapture;
  void requestPointerCapture() { pointerCapture = true; }
  void releasePointerCapture() { pointerCapture = false; }
  boolean hasPointerCapture() { return pointerCapture; }
  void setSystemGestureExclusionRects(Object rects) {
    exclusionRects = new ArrayList<>();
    for (Object o : (List<?>) Interpreter.identity(rects)) exclusionRects.add((Obj) o);
  }
  Object getSystemGestureExclusionRects() { return exclusionRects; }
  // ---------------------------------------------------------------- keys

  boolean dispatchKeyEvent(Keys e) {
    if (onKey != null && enabled && (int) vm.call(onKey, "onKey", "(Landroid/view/View;I" + KEY + ")Z", peer, e.code, e.peer) != 0) return true;
    return e.dispatch(peer, getKeyDispatcherState(), peer);
  }
  static boolean confirm(int code) { return code == 23 || code == 66 || code == 62 || code == 160; }
  boolean onKeyDown(int code, Keys e) {
    if (!confirm(code)) return false;
    if (!enabled) return true;
    if (e.repeat == 0 && (clickable || longClickable)) {
      vPressed(true);
      if (longClickable) checkLongPress(Scrollers.Config.getLongPressTimeout());
      return true;
    }
    return false;
  }
  boolean onKeyUp(int code, Keys e) {
    if (!confirm(code)) return false;
    if (!enabled) return true;
    if (clickable && pressed) {
      vPressed(false);
      if (!longPressed) { longPress = null; return vClick(); }
      longPressed = false;
    }
    return false;
  }
  boolean onKeyLongPress(int code, Keys e) { return false; }
  boolean onKeyMultiple(int code, int n, Keys e) { return false; }
  boolean onKeyShortcut(int code, Keys e) { return false; }
  boolean dispatchKeyShortcutEvent(Keys e) { return (int) vm.call(peer, "onKeyShortcut", "(I" + KEY + ")Z", e.code, e.peer) != 0; }
  boolean onKeyPreIme(int code, Keys e) { return false; }
  boolean dispatchKeyEventPreIme(Keys e) {
    String d = "(I" + KEY + ")Z";
    return has("onKeyPreIme", d) ? (int) up("onKeyPreIme", d, e.code, e.peer) != 0 : onKeyPreIme(e.code, e);
  }
  void addOnUnhandledKeyEventListener(Object o) { if (unhandledKeys == null) unhandledKeys = new ArrayList<>(); unhandledKeys.add(o); }
  void removeOnUnhandledKeyEventListener(Object o) { if (unhandledKeys != null) unhandledKeys.remove(o); }
  boolean onCheckIsTextEditor() { return false; }
  Object onCreateInputConnection(Obj info) { return null; }
  boolean checkInputConnectionProxy(View v) { return false; }

  // ---------------------------------------------------------------- insets and system bars

  void requestApplyInsets() { Win win = attachedWin(); if (win != null) win.insetsDirty = true; vm.framework.invalidate(); }
  void requestFitSystemWindows() { requestApplyInsets(); }
  void setOnApplyWindowInsetsListener(Object o) { insetsListener = o; }
  void setWindowInsetsAnimationCallback(Object o) { insetsAnimation = o; }
  Obj dispatchApplyWindowInsets(Obj insets) {
    String own = "(" + INSETS + ")" + INSETS;
    if (insetsListener != null) return (Obj) vm.call(insetsListener, "onApplyWindowInsets", "(Landroid/view/View;" + INSETS + ")" + INSETS, peer, insets);
    return has("onApplyWindowInsets", own) ? (Obj) up("onApplyWindowInsets", own, insets) : onApplyWindowInsets(insets);
  }
  Obj onApplyWindowInsets(Obj insets) {
    if (!fitsSystemWindows || optionalFits) return insets;
    if (has("fitSystemWindows", "(Landroid/graphics/Rect;)Z")) {
      int[] bars = Insets.system(insets);
      Obj rect = Rects.make(vm, bars[0], bars[1], bars[2], bars[3]);
      return (int) up("fitSystemWindows", "(Landroid/graphics/Rect;)Z", rect) != 0 ? Insets.consumed(vm, insets) : insets;
    }
    int[] bars = Insets.system(insets);
    if (bars[0] == 0 && bars[1] == 0 && bars[2] == 0 && bars[3] == 0) return insets;
    setPadding(bars[0], bars[1], bars[2], bars[3]);
    return Insets.consumed(vm, insets);
  }
  boolean fitSystemWindows(Obj rect) {
    if (!fitsSystemWindows) return false;
    int[] r = Rects.get(rect);
    setPadding(r[0], r[1], r[2], r[3]);
    return true;
  }
  private boolean optionalFits;
  /** The window's decor makes room for the bars, or nobody does: a root of AppCompat's then stays unpadded. */
  void makeOptionalFitsSystemWindows() { optionalFits = true; }
  boolean computeFitSystemWindows(Obj insets, Obj out) {
    int[] r = Rects.get(insets);
    Rects.set(out, optionalFits ? 0 : r[0], optionalFits ? 0 : r[1], optionalFits ? 0 : r[2], optionalFits ? 0 : r[3]);
    if (!optionalFits) Rects.set(insets, 0, 0, 0, 0);
    return !optionalFits;
  }
  Obj computeSystemWindowInsets(Obj insets, Obj out) {
    if (optionalFits) { Rects.set(out, 0, 0, 0, 0); return insets; }
    int[] bars = Insets.system(insets);
    Rects.set(out, bars[0], bars[1], bars[2], bars[3]);
    return Insets.consumed(vm, insets);
  }
  void setFitsSystemWindows(boolean v) { fitsSystemWindows = v; }
  boolean getFitsSystemWindows() { return fitsSystemWindows; }
  Obj getRootWindowInsets() { Win win = attachedWin(); return win == null ? null : win.insets(); }
  Obj getWindowInsetsController() { Win win = attachedWin(); return win == null ? null : win.controller(); }
  /** The flags of this view and everything shown in it, as the window sees them. */
  final int systemUi() {
    int flags = systemUi;
    for (View c : children) if (c instanceof Widget w && w.visibility == 0) flags |= w.systemUi();
    return flags;
  }
  int getSystemUiVisibility() { return systemUi; }
  void setSystemUiVisibility(int v) {
    if (v == systemUi) return;
    systemUi = v;
    Win win = attachedWin();
    if (win != null) win.systemUi();
  }
  int getWindowSystemUiVisibility() { return systemUi; }

  // ---------------------------------------------------------------- state

  boolean isSaveEnabled() { return saveEnabled; }
  void setSaveEnabled(boolean v) { saveEnabled = v; }
  boolean isSaveFromParentEnabled() { return saveFromParent; }
  void setSaveFromParentEnabled(boolean v) { saveFromParent = v; }
  static final String ARRAY = "(Landroid/util/SparseArray;)V";
  void saveHierarchyState(Obj c) { vSave(c); }
  void restoreHierarchyState(Obj c) { vRestore(c); }
  final void vSave(Obj c) { if (has("dispatchSaveInstanceState", ARRAY)) up("dispatchSaveInstanceState", ARRAY, c); else dispatchSaveInstanceState(c); }
  final void vRestore(Obj c) { if (has("dispatchRestoreInstanceState", ARRAY)) up("dispatchRestoreInstanceState", ARRAY, c); else dispatchRestoreInstanceState(c); }
  void dispatchSaveInstanceState(Obj c) { saveSelf(c); }
  void dispatchRestoreInstanceState(Obj c) { restoreSelf(c); }
  void dispatchFreezeSelfOnly(Obj c) { saveSelf(c); }
  void dispatchThawSelfOnly(Obj c) { restoreSelf(c); }
  final void saveSelf(Obj c) {
    if (id == -1 || !saveEnabled) return;
    Object state = vm.call(peer, "onSaveInstanceState", "()Landroid/os/Parcelable;");
    if (state != null) vm.call(c, "put", "(ILjava/lang/Object;)V", id, state);
  }
  final void restoreSelf(Obj c) {
    if (id == -1) return;
    Object state = vm.call(c, "get", "(I)Ljava/lang/Object;", id);
    if (state != null) vm.call(peer, "onRestoreInstanceState", "(Landroid/os/Parcelable;)V", state);
  }
  Obj onSaveInstanceState() { return vm.framework.context.instance(Framework.ABS_STATE); }
  void onRestoreInstanceState(Obj state) {
    if (state != null && state.data instanceof Saved && !(this instanceof Text || this instanceof Scroll || this instanceof Lists.Adapted || this instanceof Bars))
      throw new Vm.Thrown(new IllegalArgumentException("Wrong state class, expecting View State but received " + state.type
          + " instead. This usually happens when two views of different type have the same id."));
  }
  /** State of a platform widget. Values stay in this process, as saved state does across a recreation. */
  record Saved(Object... values) {}
  final Obj saved(Object... values) {
    Obj out = vm.allocate("Landroid/view/View$BaseSavedState;");
    out.data = new Saved(values);
    return out;
  }

  // ---------------------------------------------------------------- descriptions and accessibility

  Object getContentDescription() { return descriptionValue; }
  Object descriptionValue;
  void setContentDescription(Object v) { descriptionValue = v; description = v == null ? "" : v.toString(); matters(v); }
  /** What describes a view makes it one a screen reader stops at. */
  final void matters(Object v) { if (accessibility == 0 && v != null && !v.toString().isEmpty()) accessibility = 1; }
  Object getTooltipText() { return tooltip; }
  void setTooltipText(Object v) { tooltip = v == null || v.toString().isEmpty() ? null : v; }
  String getTransitionName() { return transitionName; }
  void setTransitionName(String v) { transitionName = v; }
  int getImportantForAccessibility() { return accessibility; }
  void setImportantForAccessibility(int v) { accessibility = v; }
  boolean isImportantForAccessibility() {
    if (accessibility == 2 || accessibility == 4) return false;
    for (View v = parent; v != null; v = v.parent) if (v.accessibility == 4) return false;
    return accessibility == 1 || clickable || isLongClickable() || focusable || contextClick != null || screenReaderFocusable
        || touchDelegate != null || onKey != null || onTouch != null || genericMotion != null || hoverListener != null || dragListener != null
        || accessibilityDelegate != null || accessibilityLive != 0 || paneTitle != null || heading
        || vm.call(peer, "getAccessibilityNodeProvider", "()" + AccessNodes.PROVIDER) != null;
  }
  /** Whether it is read before another view of its group: higher up, or on the same line and nearer its start. */
  final boolean before(Widget o) {
    if (b <= o.t) return true;
    if (t >= o.b) return false;
    return rtl() ? r != o.r && r > o.r : l != o.l ? l < o.l : t != o.t && t < o.t;
  }
  final boolean included() { return attached && isImportantForAccessibility(); }
  Object getAccessibilityDelegate() { return accessibilityDelegate; }
  void setAccessibilityDelegate(Object v) { accessibilityDelegate = v; }
  int getAccessibilityLiveRegion() { return accessibilityLive; }
  void setAccessibilityLiveRegion(int v) { accessibilityLive = v; }
  Object getAccessibilityPaneTitle() { return paneTitle; }
  void setAccessibilityPaneTitle(Object v) { paneTitle = v; if (v != null && accessibility == 0) accessibility = 1; }
  boolean isAccessibilityHeading() { return heading; }
  void setAccessibilityHeading(boolean v) { heading = v; }
  boolean screenReaderFocusable, sensitive;
  boolean isScreenReaderFocusable() { return screenReaderFocusable; }
  void setScreenReaderFocusable(boolean v) { screenReaderFocusable = v; }
  Object getStateDescription() { return stateDescription; }
  void setStateDescription(Object v) { stateDescription = v; matters(v); }
  int getLabelFor() { return labelFor; }
  void setLabelFor(int v) { labelFor = v; }
  void setAccessibilityTraversalBefore(int v) { traversalBefore = v; }
  void setAccessibilityTraversalAfter(int v) { traversalAfter = v; }
  int getAccessibilityTraversalBefore() { return traversalBefore; }
  int getAccessibilityTraversalAfter() { return traversalAfter; }
  void setAccessibilityDataSensitive(int v) { sensitive = v == 1; }
  boolean isAccessibilityFocused() { return false; } // no accessibility service is connected
  int getAccessibilityViewId() { return System.identityHashCode(this) & 0x7fffffff; }
  Object getAccessibilityNodeProvider() {
    return accessibilityDelegate == null ? null : vm.call(accessibilityDelegate, "getAccessibilityNodeProvider",
        "(Landroid/view/View;)Landroid/view/accessibility/AccessibilityNodeProvider;", peer);
  }
  Object getAccessibilityClassName() { return Framework.VIEW.substring(1, Framework.VIEW.length() - 1).replace('/', '.'); }
  // Build a service event only when a test has requested UiAutomation.
  void sendAccessibilityEvent(int type) {
    UiAutomation.publish(this, type);
    if (accessibilityDelegate != null) vm.call(accessibilityDelegate, "sendAccessibilityEvent", "(Landroid/view/View;I)V", peer, type);
  }
  /** Something happened that a screen reader would hear of: 1 a click, 2 a long click, 4 a selection, 8 focus, 0x2000 a moved cursor. */
  final void happened(int type) { if (has("sendAccessibilityEvent", "(I)V")) up("sendAccessibilityEvent", "(I)V", type); else sendAccessibilityEvent(type); }
  void sendAccessibilityEventUnchecked(Obj e) { UiAutomation.publish(vm, e); if (accessibilityDelegate != null) AccessViews.ask(this, "sendAccessibilityEventUnchecked", "Landroid/view/accessibility/AccessibilityEvent;", "V", e); }
  void announceForAccessibility(Object v) {} // spoken by a screen reader only
  boolean dispatchPopulateAccessibilityEvent(Obj e) { return false; }
  void onPopulateAccessibilityEvent(Obj e) {}
  void onInitializeAccessibilityEvent(Obj e) {
    if (accessibilityDelegate == null) Nodes.event(this, e);
    else AccessViews.ask(this, "onInitializeAccessibilityEvent", "Landroid/view/accessibility/AccessibilityEvent;", "V", e);
  }
  void onInitializeAccessibilityNodeInfo(Obj info) {
    if (accessibilityDelegate == null) Nodes.fill(this, info);
    else AccessViews.ask(this, "onInitializeAccessibilityNodeInfo", AccessNodes.INFO, "V", info);
  }
  Obj createAccessibilityNodeInfo() { return Nodes.create(this); }
  boolean performAccessibilityAction(int action, Obj args) {
    if (accessibilityDelegate == null) return Nodes.perform(this, action, args);
    return (int) AccessViews.ask(this, "performAccessibilityAction", "ILandroid/os/Bundle;", "Z", action, args) != 0;
  }
  void addExtraDataToAccessibilityNodeInfo(Obj info, String key, Obj args) { if (accessibilityDelegate != null) AccessViews.ask(this, "addExtraDataToAccessibilityNodeInfo", "Landroid/view/accessibility/AccessibilityNodeInfo;Ljava/lang/String;Landroid/os/Bundle;", "V", info, key, args); }
  void addChildrenForAccessibility(Object list) {} // a group's
  void notifySubtreeAccessibilityStateChanged(View child, View source, int type) {}
  void notifyViewAccessibilityStateChangedIfNeeded(int type) {}
  int getImportantForAutofill() { return autofill; }
  void setImportantForAutofill(int v) { autofill = v; }
  boolean isImportantForAutofill() { return autofill != 2 && autofill != 8; }
  Obj autofillHints;
  Object hints;
  void setAutofillHints(Object[] v) { hints = v; }
  Object getAutofillHints() { return hints; }
  /** An autofill value's own kind, or 0 for one that says nothing. */
  static int kind(Obj value) { return value == null ? 0 : (int) Beans.value(value, "kind", "I"); }
  final Obj fills(int kind, Object v) { return Beans.make(vm, Autofills.VALUE, "kind", kind, new String[] {"", "text", "toggle", "list", "date"}[kind] + "Value", v); }
  int getAutofillType() { return 0; }
  Obj getAutofillValue() { return null; }
  void autofill(Obj value) {}
  Obj getAutofillId() {
    if (autofillId == null) autofillId = vm.allocate("Landroid/view/autofill/AutofillId;");
    return autofillId;
  }
  void setAutofillId(Obj v) { autofillId = v; }
  void setAutoHandwritingEnabled(boolean v) { autoHandwriting = v; }
  boolean isAutoHandwritingEnabled() { return autoHandwriting; }
  int contentCapture;
  void setImportantForContentCapture(int v) { contentCapture = v; }
  int getImportantForContentCapture() { return contentCapture; }
  Obj getContentCaptureSession() { return null; }
  void setContentCaptureSession(Obj v) {}
  int sensitivity;
  void setContentSensitivity(int v) { sensitivity = v; }
  int getContentSensitivity() { return sensitivity; }
  Obj startActionMode(Obj callback) { return startActionMode(callback, 0); }
  Obj startActionMode(Obj callback, int type) { return ActionModes.start(this, callback, type); }
  Obj findOnBackInvokedDispatcher() { Win win = attachedWin(); return win == null ? null : win.backDispatcher(); }
  void onConfigurationChanged(Obj c) {}
  private static final String CONFIGURED = "(Landroid/content/res/Configuration;)V";
  final void vConfigured(Obj c) { if (has("dispatchConfigurationChanged", CONFIGURED)) up("dispatchConfigurationChanged", CONFIGURED, c); else dispatchConfigurationChanged(c); }
  void dispatchConfigurationChanged(Obj c) {
    if (has("onConfigurationChanged", CONFIGURED)) up("onConfigurationChanged", CONFIGURED, c); else onConfigurationChanged(c);
    for (View v : List.copyOf(children)) if (v instanceof Widget w) w.vConfigured(c);
  }
  void bringToFront() { if (parent instanceof Group g) g.bringChildToFront(this); }
  void onProvideStructure(Obj s) {}
  /** The window follows a pressed key for all of its views. */
  Obj getKeyDispatcherState() { Win win = attachedWin(); return win == null ? null : win.keys().peer(); }
  int getNextClusterForwardId() { return clusterNext; }
  void onProvideAutofillStructure(Obj s, int flags) {}
  void onCreateContextMenu(Obj menu) {}
  void createContextMenu(Obj menu) { Menus.fillContext(this, menu); }
  boolean gatherTransparentRegion(Obj region) { return true; }
  boolean startDrag(Obj data, Obj shadow, Object local, int flags) { return startDragAndDrop(data, shadow, local, flags); }
  boolean startDragAndDrop(Obj data, Obj shadow, Object local, int flags) {
    return Drags.start(this, data, shadow, local, flags);
  }
  void cancelDragAndDrop() { Drags d = vm.framework.windows.drag; if (d != null && d.from(this)) d.end(false); }
  void updateDragShadow(Obj shadow) { Drags d = vm.framework.windows.drag; if (d != null && d.from(this)) d.shadow(shadow); }
  static int generateViewId(Vm vm) { return vm.framework.nextViewId(); }
  static View inflate(Vm vm, Obj context, int id, View root) {
    Obj out = ((Layouts) Layouts.from(vm, context).data).inflate(id, root == null ? null : root.peer, root != null);
    return (View) out.data;
  }
}
