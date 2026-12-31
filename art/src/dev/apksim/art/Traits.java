package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import java.util.List;

/**
 * The lesser parts of android.view.View: properties kept for the app that set them, and calls that only a system
 * service this engine does not run (translation, assist, pointer capture, handwriting, scroll capture) would answer.
 */
abstract class Traits extends View {
  static final String ENDED = "(Landroid/view/WindowInsetsAnimation;)V";
  final Vm vm;
  final boolean guest;
  final Hosts.Overrides over;

  Traits(Vm vm, Obj peer, String type) {
    super(peer, type, null);
    this.vm = vm;
    over = Hosts.Overrides.of(vm, peer);
    guest = Kit.code(peer.type);
  }

  final boolean has(String name, String desc) { return guest && over.has(vm, peer, name, desc); }
  final Object up(String name, String desc, Object... args) { return vm.call(peer, name, desc, args); }
  private Widget self() { return (Widget) this; }

  static Obj enumOf(Vm vm, String type, String name) { return (Obj) vm.framework.graphics.constant(type, name); }
  final Obj blend(Obj mode) {
    if (mode == null) return null;
    String name = String.valueOf(mode.data);
    return enumOf(vm, "Landroid/graphics/PorterDuff$Mode;", name.equals("MODULATE") ? "MULTIPLY" : name.equals("PLUS") ? "ADD" : name);
  }
  /** The BlendMode of a PorterDuff mode. */
  final Obj blended(Obj mode) {
    if (mode == null) return null;
    String name = String.valueOf(mode.data);
    return enumOf(vm, "Landroid/graphics/BlendMode;", name.equals("MULTIPLY") ? "MODULATE" : name.equals("ADD") ? "PLUS" : name);
  }
  Obj getBackgroundTintBlendMode() { return blended(self().backgroundTintMode); }
  Obj getForegroundTintMode() { return self().foregroundTintMode; }
  Obj getForegroundTintBlendMode() { return blended(self().foregroundTintMode); }
  void setForegroundTintBlendMode(Obj v) { self().setForegroundTintMode(blend(v)); }

  // ---------------------------------------------------------------- finding views

  @SuppressWarnings("unchecked") static List<Object> list(Object guest) { return (List<Object>) Interpreter.identity(guest); }
  Object getTouchables() {
    List<Object> out = new java.util.ArrayList<>();
    vm.call(peer, "addTouchables", "(Ljava/util/ArrayList;)V", out);
    return out;
  }
  void addTouchables(Object views) {
    Widget w = self();
    if ((w.clickable || w.longClickable || w.contextClickable) && w.enabled && w.visibility == 0) list(views).add(peer);
    for (View c : children) if (c.visibility == 0) vm.call(c.peer, "addTouchables", "(Ljava/util/ArrayList;)V", views);
  }
  void addKeyboardNavigationClusters(Object views, int direction) {
    if (keyboardCluster && visibility == 0 && self().hasFocusable()) list(views).add(peer);
    for (View c : children) if (c.visibility == 0) vm.call(c.peer, "addKeyboardNavigationClusters", "(Ljava/util/Collection;I)V", views, direction);
  }
  View keyboardNavigationClusterSearch(View from, int direction) { return null; }
  /** Flags: 1 looks in the text, 2 in the content description. */
  void findViewsWithText(Object out, Object wanted, int flags) {
    if (wanted == null || wanted.toString().isEmpty()) return;
    String s = wanted.toString().toLowerCase(java.util.Locale.getDefault());
    boolean text = (flags & 1) != 0 && (Object) this instanceof Text t && t.text.toLowerCase(java.util.Locale.getDefault()).contains(s);
    boolean described = (flags & 2) != 0 && description.toLowerCase(java.util.Locale.getDefault()).contains(s);
    if (text || described) list(out).add(peer);
    for (View c : children) vm.call(c.peer, "findViewsWithText", "(Ljava/util/ArrayList;Ljava/lang/CharSequence;I)V", out, wanted, flags);
  }
  boolean isVisibleToUserForAutofill(int virtual) { return self().isShown(); }

  // ---------------------------------------------------------------- drawing details

  long getDrawingTime() { return attached ? vm.framework.now() : 0; }
  Boolean forcedOverlap;
  boolean getHasOverlappingRendering() {
    if (forcedOverlap != null) return forcedOverlap;
    return has("hasOverlappingRendering", "()Z") ? (int) up("hasOverlappingRendering", "()Z") != 0 : self().hasOverlappingRendering();
  }
  Obj getAnimationMatrix() { return self().matrixPeer; }
  int getDrawingCacheQuality() { return 0; }
  int getDrawingCacheBackgroundColor() { return 0; }
  int getSolidColor() { return 0; }
  boolean isPaddingOffsetRequired() { return false; }
  int getLeftPaddingOffset() { return 0; }
  int getTopPaddingOffset() { return 0; }
  int getRightPaddingOffset() { return 0; }
  int getBottomPaddingOffset() { return 0; }
  boolean onSetAlpha(int alpha) { return false; }
  float getLeftFadingEdgeStrength() { return self().extent("computeHorizontalScrollOffset") > 0 ? 1 : 0; }
  float getTopFadingEdgeStrength() { return self().extent("computeVerticalScrollOffset") > 0 ? 1 : 0; }
  float getRightFadingEdgeStrength() { return below("Horizontal"); }
  float getBottomFadingEdgeStrength() { return below("Vertical"); }
  private float below(String way) {
    Widget w = self();
    return w.extent("compute" + way + "ScrollOffset") + w.extent("compute" + way + "ScrollExtent") < w.extent("compute" + way + "ScrollRange") ? 1 : 0;
  }
  Object barThumbV, barThumbH, barTrackV, barTrackH;
  void setVerticalScrollbarThumbDrawable(Obj d) { barThumbV = d; }
  void setHorizontalScrollbarThumbDrawable(Obj d) { barThumbH = d; }
  void setVerticalScrollbarTrackDrawable(Obj d) { barTrackV = d; }
  void setHorizontalScrollbarTrackDrawable(Obj d) { barTrackH = d; }
  Object getVerticalScrollbarThumbDrawable() { return barThumbV; }
  Object getHorizontalScrollbarThumbDrawable() { return barThumbH; }
  Object getVerticalScrollbarTrackDrawable() { return barTrackV; }
  Object getHorizontalScrollbarTrackDrawable() { return barTrackH; }
  int barSide;
  boolean trackAlwaysV, trackAlwaysH;
  /** Whether the vertical bar is on the left: where the view asks for it, or a right-to-left layout has it. */
  final boolean barLeft(boolean rtl) { return barSide == 0 ? rtl : barSide == 1; }
  void setVerticalScrollbarPosition(int v) { barSide = v; }
  int getVerticalScrollbarPosition() { return barSide; }
  boolean isShowingLayoutBounds() { return false; }
  boolean isTextAlignmentResolved() { return true; }
  boolean isTextDirectionResolved() { return true; }
  int getExplicitStyle() { return 0; }
  int[] getAttributeResolutionStack(int attribute) { return new int[0]; }
  Object getAttributeSourceResourceMap() { return new java.util.HashMap<>(); }
  float contentVelocity;
  float getFrameContentVelocity() { return contentVelocity; }

  // ---------------------------------------------------------------- window

  int windowAttachCount;
  int transients;
  int getWindowAttachCount() { return windowAttachCount; }
  void setHasTransientState(boolean v) {
    if (!v && transients == 0) return; // Android logs an unbalanced call and keeps the count at zero
    transients += v ? 1 : -1;
    if (transients == (v ? 1 : 0) && parent != null) vm.call(parent.peer, "childHasTransientStateChanged", "(Landroid/view/View;Z)V", peer, v ? 1 : 0);
  }
  boolean hasTransientState() {
    if (transients > 0) return true;
    for (View c : children) if ((int) vm.call(c.peer, "hasTransientState", "()Z") != 0) return true;
    return false;
  }
  boolean temporary;
  boolean isTemporarilyDetached() { return temporary; }
  Obj getContextMenuInfo() { return null; }
  boolean performContextClick(float x, float y) { return self().performContextClick(); }
  Obj getRootSurfaceControl() {
    Win win = attached ? self().attachedWin() : null;
    return win == null ? null : win.rootPeer();
  }
  void onScreenStateChanged(int v) {}
  void dispatchDisplayHint(int v) { vm.call(peer, "onDisplayHint", "(I)V", v); }
  void onDisplayHint(int v) {}
  void dispatchSystemUiVisibilityChanged(int v) {
    if (self().systemUiListener != null) vm.call(self().systemUiListener, "onSystemUiVisibilityChange", "(I)V", v);
    for (View c : children) vm.call(c.peer, "dispatchSystemUiVisibilityChanged", "(I)V", v);
  }
  void dispatchWindowSystemUiVisiblityChanged(int v) { vm.call(peer, "onWindowSystemUiVisibilityChanged", "(I)V", v); }
  void onWindowSystemUiVisibilityChanged(int v) {}
  // The keyboard and the bars change in one step here, so no animation of theirs runs. An app or a library may
  // still send one through its views, and it reaches their callbacks as on a phone.
  private boolean animates() { return insetsAnimation != null; }
  void dispatchWindowInsetsAnimationPrepare(Obj a) {
    if (animates()) vm.call(insetsAnimation, "onPrepare", ENDED, a);
    for (View c : children) vm.call(c.peer, "dispatchWindowInsetsAnimationPrepare", ENDED, a);
  }
  Obj dispatchWindowInsetsAnimationStart(Obj a, Obj bounds) {
    String b = "Landroid/view/WindowInsetsAnimation$Bounds;", d = "(Landroid/view/WindowInsetsAnimation;" + b + ")" + b;
    if (animates()) bounds = (Obj) vm.call(insetsAnimation, "onStart", d, a, bounds);
    for (View c : children) vm.call(c.peer, "dispatchWindowInsetsAnimationStart", d, a, bounds);
    return bounds;
  }
  Obj dispatchWindowInsetsAnimationProgress(Obj insets, Object running) {
    String i = "Landroid/view/WindowInsets;", d = "(" + i + "Ljava/util/List;)" + i;
    if (animates()) insets = (Obj) vm.call(insetsAnimation, "onProgress", d, insets, running);
    for (View c : children) vm.call(c.peer, "dispatchWindowInsetsAnimationProgress", d, insets, running);
    return insets;
  }
  void dispatchWindowInsetsAnimationEnd(Obj a) {
    if (animates()) vm.call(insetsAnimation, "onEnd", ENDED, a);
    for (View c : children) vm.call(c.peer, "dispatchWindowInsetsAnimationEnd", ENDED, a);
  }

  // ---------------------------------------------------------------- pointers

  private Object captureListener;
  void setOnCapturedPointerListener(Object o) { captureListener = o; }
  void requestPointerCapture(int mode) { self().requestPointerCapture(); }
  boolean dispatchCapturedPointerEvent(Motion e) {
    if (captureListener != null && (int) vm.call(captureListener, "onCapturedPointer", "(Landroid/view/View;Landroid/view/MotionEvent;)Z", peer, e.peer) != 0) return true;
    return (int) vm.call(peer, "onCapturedPointerEvent", "(Landroid/view/MotionEvent;)Z", e.peer) != 0;
  }
  boolean onCapturedPointerEvent(Motion e) { return false; }
  void dispatchPointerCaptureChanged(boolean v) { vm.call(peer, "onPointerCaptureChange", "(Z)V", v ? 1 : 0); }
  void onPointerCaptureChange(boolean v) {}
  boolean dispatchGenericFocusedEvent(Motion e) { return false; }
  boolean dispatchGenericPointerEvent(Motion e) { return false; }
  boolean dispatchTrackballEvent(Motion e) { return (int) vm.call(peer, "onTrackballEvent", "(Landroid/view/MotionEvent;)Z", e.peer) != 0; }
  boolean dispatchUnhandledMove(View focused, int direction) { return false; }
  boolean requestRectangleOnScreen(Obj r, boolean now, int source) { return self().requestRectangleOnScreen(r, now); }

  // ---------------------------------------------------------------- content from the clipboard, the keyboard or a drag

  private Object receiver, receiverTypes;
  void setOnReceiveContentListener(Object[] types, Object o) {
    if (o != null && (types == null || types.length == 0)) throw new Vm.Thrown(new IllegalArgumentException("When the listener is set, MIME types must also be set"));
    receiver = o;
    receiverTypes = types;
  }
  Object getReceiveContentMimeTypes() { return receiverTypes; }
  Obj performReceiveContent(Obj content) {
    String c = "Landroid/view/ContentInfo;";
    if (receiver != null) {
      Obj left = (Obj) vm.call(receiver, "onReceiveContent", "(Landroid/view/View;" + c + ")" + c, peer, content);
      if (left == null) return null;
      content = left;
    }
    return (Obj) vm.call(peer, "onReceiveContent", "(" + c + ")" + c, content);
  }
  Obj onReceiveContent(Obj content) { return content; }

  // ---------------------------------------------------------------- kept for services that are not here

  private Object translationCallback, translationResponse, scrollCapture, delegator, credential, credentialCallback, handwritingFrom, handwritingTo;
  private Object keepClear = List.of(), supplemental;
  private int scrollCaptureHint, delegateFlags;
  private boolean isCredential, handwritingDelegate, preferClear, reveal = true;
  void setViewTranslationCallback(Object o) { translationCallback = o; }
  void clearViewTranslationCallback() { translationCallback = null; }
  Object getViewTranslationCallback() { return translationCallback; }
  Object getViewTranslationResponse() { return translationResponse; }
  void onViewTranslationResponse(Obj response) { translationResponse = response; }
  void onVirtualViewTranslationResponses(Obj responses) {}
  void onCreateViewTranslationRequest(int[] formats, Object to) {}
  void onCreateVirtualViewTranslationRequests(long[] ids, int[] formats, Object to) {}
  void dispatchCreateViewTranslationRequest(Object ids, int[] formats, Obj capability, Object requests) {}
  void setScrollCaptureCallback(Object o) { scrollCapture = o; }
  void setScrollCaptureHint(int v) { scrollCaptureHint = v; }
  int getScrollCaptureHint() { return scrollCaptureHint; }
  void dispatchScrollCaptureSearch(Obj visible, Obj offset, Object targets) {}
  void onScrollCaptureSearch(Obj visible, Obj offset, Object targets) {}
  void setPendingCredentialRequest(Object request, Object callback) { credential = request; credentialCallback = callback; }
  void clearPendingCredentialRequest() { credential = credentialCallback = null; }
  Object getPendingCredentialRequest() { return credential; }
  Object getPendingCredentialCallback() { return credentialCallback; }
  void setIsCredential(boolean v) { isCredential = v; }
  boolean isCredential() { return isCredential; }
  void setAllowedHandwritingDelegatePackage(String v) { handwritingTo = v; }
  Object getAllowedHandwritingDelegatePackageName() { return handwritingTo; }
  void setAllowedHandwritingDelegatorPackage(String v) { handwritingFrom = v; }
  Object getAllowedHandwritingDelegatorPackageName() { return handwritingFrom; }
  void setHandwritingDelegatorCallback(Object o) { delegator = o; }
  Object getHandwritingDelegatorCallback() { return delegator; }
  void setHandwritingDelegateFlags(int v) { delegateFlags = v; }
  int getHandwritingDelegateFlags() { return delegateFlags; }
  void setIsHandwritingDelegate(boolean v) { handwritingDelegate = v; }
  boolean isHandwritingDelegate() { return handwritingDelegate; }
  private float[] handwriting = {20, 80, 20, 80}; // 10dp and 40dp of the phone
  void setHandwritingBoundsOffsets(float l, float t, float r, float b) { handwriting = new float[]{l, t, r, b}; }
  float getHandwritingBoundsOffsetLeft() { return handwriting[0]; }
  float getHandwritingBoundsOffsetTop() { return handwriting[1]; }
  float getHandwritingBoundsOffsetRight() { return handwriting[2]; }
  float getHandwritingBoundsOffsetBottom() { return handwriting[3]; }
  // Only picture-in-picture and other floating windows of the system avoid these areas.
  void setPreferKeepClear(boolean v) { preferClear = v; }
  boolean isPreferKeepClear() { return preferClear; }
  void setPreferKeepClearRects(Object v) { keepClear = v; }
  Object getPreferKeepClearRects() { return keepClear; }
  void setRevealOnFocusHint(boolean v) { reveal = v; }
  boolean getRevealOnFocusHint() { return reveal; }
  void setSupplementalDescription(Object v) { supplemental = v; ((Widget) this).matters(v); }
  Object getSupplementalDescription() { return supplemental; }
  boolean isAccessibilityDataSensitive() { return self().sensitive; }
  boolean isContentSensitive() { return self().sensitivity == 1; }
  boolean isImportantForContentCapture() { return false; } // no content capture service
  boolean dispatchNestedPrePerformAccessibilityAction(int action, Obj args) {
    for (View p = parent; p instanceof Group g; p = p.parent)
      if ((int) vm.call(g.peer, "onNestedPrePerformAccessibilityAction", "(Landroid/view/View;ILandroid/os/Bundle;)Z", peer, action, args) != 0) return true;
    return false;
  }
  void dispatchProvideStructure(Obj s) { vm.call(peer, "onProvideStructure", "(Landroid/view/ViewStructure;)V", s); }
  void dispatchProvideAutofillStructure(Obj s, int flags) { vm.call(peer, "onProvideAutofillStructure", "(Landroid/view/ViewStructure;I)V", s, flags); }
  void onProvideVirtualStructure(Obj s) {}
  void onProvideAutofillVirtualStructure(Obj s, int flags) {}
  void onProvideContentCaptureStructure(Obj s, int flags) {}

  /** As Android prints a view: class, address, visibility and state flags, position and id. */
  @Override public String toString() {
    Widget w = self();
    String name = vm.binaryName(peer.type);
    String flags = (visibility == 0 ? "V" : visibility == 4 ? "I" : "G") + (w.focusable ? "F" : ".") + (enabled ? "E" : ".")
        + (w.skipDraw ? "." : "D") + (w.horizontalBar ? "H" : ".") + (w.verticalBar ? "V" : ".") + (w.clickable ? "C" : ".") + (w.longClickable ? "L" : ".")
        + (w.contextClickable ? "X" : ".") + " " + "." + (w.focused ? "F" : ".") + (selected ? "S" : ".") + (w.isPressed() ? "P" : ".") + (w.hovered ? "H" : ".")
        + (activated ? "A" : ".") + (w.forceLayout ? "I" : ".") + (w.drawDirty ? "D" : ".");
    String entry = id > 0 && id >>> 24 != 0 ? vm.resources.entryName(id) : null;
    return name + "{" + Integer.toHexString(System.identityHashCode(peer)) + " " + flags + " " + w.l + "," + w.t + "-" + w.r + "," + w.b
        + (id == -1 ? "" : " #" + Integer.toHexString(id) + (entry == null ? "" : " " + (id >>> 24 == 1 ? "android" : "app") + ":id/" + entry)) + "}";
  }
}
