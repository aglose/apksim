// The canvas: a scroll view with ink under whatever the app puts into it.
//
// The ink is in tiles of 256 pixels at the scale of the zoom, and only where there is some and where it can be seen, so an empty canvas
// needs no memory, scrolling draws only what comes into view, and a finger that moves changes a tile or two. A tile has what is finished,
// and while the finger is down a mask of what the stroke covers so far: ink over it, or for an eraser less of it.
#import "PencilKit_Private.h"
#import "UIKit/controls/Controls_Private.h"
#import <QuartzCore/QuartzCore.h>
#import <UIKit/UIGestureRecognizerSubclass.h>

enum { TILE = 256 };

@interface UIScrollView (ApxCanvas)
- (void)_apxStart;
- (UIView *)_apxZoomed;
- (BOOL)_apxCanZoom;
@end

@interface _ApxInkTile : NSObject {
@public
  int x, y;
  uint8_t *done, *live;  // the ink; the mask of the stroke that is being drawn
  ApxInkMask mask;       // of `live`, with what has been touched
  CALayer *layer;
  BOOL stale;            // its layer does not show what it has
}
@end
@implementation _ApxInkTile
- (void)dealloc {
  free(done);
  free(live);
}
@end

@interface PKCanvasView () <UIEditMenuInteractionDelegate>
- (BOOL)_apxHoldsPoint:(CGPoint)at;  // on the canvas
@end

// Two fingers with their middle in the frame of what the lasso chose scale and turn it; other pairs are the canvas's.
@interface _ApxTurnRecognizer : UIGestureRecognizer {
@public
  UITouch *_one, *_two;
  CGPoint _from[2];
  CGAffineTransform _by;
}
@end
@implementation _ApxTurnRecognizer
- (void)touchesBegan:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
  for (UITouch *t in touches) {
    if (t.type == UITouchTypePencil || _two) { [self ignoreTouch:t forEvent:event]; continue; }
    if (!_one) { _one = t; continue; }
    _two = t;
    _by = CGAffineTransformIdentity;
    _from[0] = [_one locationInView:self.view], _from[1] = [_two locationInView:self.view];
    BOOL held = [(PKCanvasView *)self.view _apxHoldsPoint:CGPointMake((_from[0].x + _from[1].x) / 2, (_from[0].y + _from[1].y) / 2)];
    self.state = held && hypot(_from[1].x - _from[0].x, _from[1].y - _from[0].y) >= 1 ? UIGestureRecognizerStateBegan : UIGestureRecognizerStateFailed;
  }
}
- (void)touchesMoved:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
  if (!_two || !([touches containsObject:_one] || [touches containsObject:_two])) return;
  _by = self._apxTransform;
  self.state = UIGestureRecognizerStateChanged;
}
- (void)touchesEnded:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
  if ([touches containsObject:_one] || [touches containsObject:_two]) self.state = _two ? UIGestureRecognizerStateEnded : UIGestureRecognizerStateFailed;
}
- (void)touchesCancelled:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event { self.state = _two ? UIGestureRecognizerStateCancelled : UIGestureRecognizerStateFailed; }
- (void)reset {
  [super reset];
  _one = _two = nil;
}
// What takes the line between the fingers from where it was to where it is, on the canvas. UNDOCUMENTED: by one gesture at most 20 times larger or smaller.
- (CGAffineTransform)_apxTransform {
  CGPoint a = [_one locationInView:self.view], b = [_two locationInView:self.view], p = _from[0], q = _from[1];
  double x = q.x - p.x, y = q.y - p.y, u = b.x - a.x, v = b.y - a.y, by = x * x + y * y;
  double c = (u * x + v * y) / by, s = (v * x - u * y) / by, scale = hypot(c, s), least = fmin(fmax(scale, 0.05), 20);
  if (scale < 1e-6) c = least, s = 0;
  else c *= least / scale, s *= least / scale;
  double mx = (p.x + q.x) / 2, my = (p.y + q.y) / 2;  // the middle goes with them
  return CGAffineTransformMake(c, s, -s, c, (a.x + b.x) / 2 - c * mx + s * my, (a.y + b.y) / 2 - s * mx - c * my);
}
@end

// One finger or the pencil draws from the moment it touches. A second finger ends that: it scrolls.
@interface _ApxInkRecognizer : UIGestureRecognizer {
@public
  NSMutableArray<UITouch *> *_new;  // not taken yet
  UITouch *_touch;
  BOOL _pencilOnly;
}
@end
@implementation _ApxInkRecognizer
- (void)touchesBegan:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
  for (UITouch *t in touches) {
    BOOL ruler = [t.view isKindOfClass:_ApxRuler.class] && t.type != UITouchTypePencil;  // it is moved
    if (ruler || _pencilOnly && t.type != UITouchTypePencil) {
      [self ignoreTouch:t forEvent:event];
    } else if (!_touch) {
      _touch = t;
      _new = [NSMutableArray arrayWithObject:t];
      self.state = UIGestureRecognizerStateBegan;
    } else {
      self.state = UIGestureRecognizerStateCancelled;
    }
  }
}
- (void)touchesMoved:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
  if (!_touch || ![touches containsObject:_touch]) return;
  self.state = UIGestureRecognizerStateChanged;
}
- (void)touchesEnded:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
  if (_touch && [touches containsObject:_touch]) self.state = UIGestureRecognizerStateEnded;
}
- (void)touchesCancelled:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
  if (_touch && [touches containsObject:_touch]) self.state = UIGestureRecognizerStateCancelled;
}
- (void)reset {
  [super reset];
  _touch = nil;
}
// Two fingers on the canvas are its scrolling and zooming, or turn what the lasso chose, also after the first of them began to draw.
- (BOOL)canPreventGestureRecognizer:(UIGestureRecognizer *)other {
  return other.view != self.view || !([other isKindOfClass:UIPanGestureRecognizer.class] || [other isKindOfClass:UIPinchGestureRecognizer.class] || [other isKindOfClass:_ApxTurnRecognizer.class]);
}
@end

@implementation PKCanvasView {
  PKDrawing *_drawing;
  PKTool *_tool;
  _ApxInkRecognizer *_recognizer;
  UIView *_ink, *_page;
  NSMutableDictionary<NSNumber *, _ApxInkTile *> *_tiles;
  uint8_t *_work;  // a mask of a tile, empty
  double _pixels;  // for each point of the drawing, that the tiles are made for
  BOOL _dark, _telling;
  // What the finger does.
  PKTool *_using;
  NSMutableData *_points;
  NSUInteger _curved;  // so many points of the stroke are in the tiles' masks
  uint32_t _seed;
  double _began;
  NSDate *_date;
  PKDrawing *_before;
  _ApxRuler *_ruler;
  int _side;  // of the ruler, that the stroke is on
  // The lasso. What is chosen are places in the drawing's strokes; while they are moved the tiles are without them and a picture has them.
  NSIndexSet *_chosen;
  CAShapeLayer *_loop;
  UIImageView *_lifted;
  UIEditMenuInteraction *_menu;
}
@dynamic delegate;

- (void)_apxStart {
  [super _apxStart];
  _drawing = [PKDrawing new];
  _tool = [[PKInkingTool alloc] initWithInkType:PKInkTypePen color:UIColor.blackColor];
  _tiles = [NSMutableDictionary dictionary];
  _maximumSupportedContentVersion = PKContentVersionLatest;
  _ink = [[UIView alloc] initWithFrame:CGRectZero];
  _ink.userInteractionEnabled = NO;
  [self insertSubview:_ink atIndex:0];
  _page = [[UIView alloc] initWithFrame:CGRectZero];  // carries the zoom
  _recognizer = [[_ApxInkRecognizer alloc] initWithTarget:self action:@selector(_apxInk:)];
  [self addGestureRecognizer:_recognizer];
  [self addGestureRecognizer:[[_ApxTurnRecognizer alloc] initWithTarget:self action:@selector(_apxTurn:)]];
  self.multipleTouchEnabled = YES;
  [self _apxFingers];
}
- (void)dealloc { free(_work); }
- (BOOL)canBecomeFirstResponder { return YES; }

// ---- Who draws ----
- (UIGestureRecognizer *)drawingGestureRecognizer { return _recognizer; }
- (void)_apxFingers {
  BOOL fingers = _drawingPolicy != PKCanvasViewDrawingPolicyPencilOnly;  // UNDOCUMENTED: a finger draws by default where there is no pencil
  _recognizer->_pencilOnly = !fingers;
  self.panGestureRecognizer.minimumNumberOfTouches = fingers && _recognizer.enabled ? 2 : 1;
}
- (void)setDrawingPolicy:(PKCanvasViewDrawingPolicy)policy {
  _drawingPolicy = policy;
  [self _apxFingers];
}
- (BOOL)allowsFingerDrawing { return _drawingPolicy != PKCanvasViewDrawingPolicyPencilOnly; }
- (void)setAllowsFingerDrawing:(BOOL)allows {
  self.drawingPolicy = allows ? PKCanvasViewDrawingPolicyAnyInput : PKCanvasViewDrawingPolicyPencilOnly;
}
- (BOOL)isDrawingEnabled { return _recognizer.enabled; }
- (void)setDrawingEnabled:(BOOL)on {
  _recognizer.enabled = on;
  [self _apxFingers];
}
- (void)setRulerActive:(BOOL)active {
  _rulerActive = active;
  if (active && !_ruler) _ruler = [[_ApxRuler alloc] initWithFrame:CGRectZero];
  if (active && !_ruler.superview) [self addSubview:_ruler];
  if (!active) [_ruler removeFromSuperview];
  [self setNeedsLayout];
}
- (PKTool *)tool { return _tool; }
- (void)setTool:(PKTool *)tool {
  _tool = tool;
  if (![tool isKindOfClass:PKLassoTool.class]) [self _apxChoose:nil];
}
- (void)toolPickerSelectedToolDidChange:(PKToolPicker *)picker { self.tool = picker.selectedTool; }
- (void)toolPickerIsRulerActiveDidChange:(PKToolPicker *)picker { self.rulerActive = picker.rulerActive; }

// ---- The drawing ----
- (PKDrawing *)drawing { return _drawing; }
- (void)setDrawing:(PKDrawing *)drawing {
  if ([drawing isEqual:_drawing]) return;
  [self _apxCancel];
  [self _apxShow:drawing];
}
- (void)_apxShow:(PKDrawing *)drawing {
  // Only the tiles under strokes that came or went are drawn again.
  NSSet *old = [NSSet setWithArray:_drawing.strokes], *new = [NSSet setWithArray:drawing.strokes];
  NSArray *before = _drawing.strokes, *after = drawing.strokes;
  NSUInteger same = 0;
  while (same < before.count && same < after.count && before[same] == after[same]) same++;
  [self _apxChoose:nil];
  _drawing = drawing;
  for (NSUInteger i = same; i < before.count; i++) {
    if (![new containsObject:before[i]]) [self _apxForget:[before[i] renderBounds]];
  }
  for (NSUInteger i = same; i < after.count; i++) {
    if (![old containsObject:after[i]]) [self _apxForget:[after[i] renderBounds]];
  }
  [self setNeedsLayout];
  [self _apxChanged];
}
- (void)_apxChanged {  // UNDOCUMENTED: also when it is the app that sets another drawing
  id<PKCanvasViewDelegate> d = self.delegate;
  if ([d respondsToSelector:@selector(canvasViewDrawingDidChange:)]) [d canvasViewDrawingDidChange:self];
}
- (void)_apxUndoTo:(PKDrawing *)drawing {
  [self _apxRemember:_drawing];
  [self _apxShow:drawing];
}
- (void)_apxRemember:(PKDrawing *)before { [[self.undoManager prepareWithInvocationTarget:self] _apxUndoTo:before]; }

// ---- Tiles ----
- (UIView *)_apxZoomed {
  if ([self.delegate respondsToSelector:@selector(viewForZoomingInScrollView:)]) return [super _apxZoomed];
  double zoom = _page.transform.a;
  CGSize s = self.contentSize;
  if (s.width <= 0 || s.height <= 0) s = self.bounds.size;
  _page.bounds = CGRectMake(0, 0, s.width / zoom, s.height / zoom);
  _page.center = CGPointMake(s.width / 2, s.height / 2);
  return _page;
}
- (BOOL)_apxCanZoom { return YES; }

- (CGAffineTransform)_apxToPixels { return CGAffineTransformMakeScale(_pixels, _pixels); }
- (NSNumber *)_apxKey:(int)x :(int)y { return @((int64_t)x << 32 | (uint32_t)y); }
- (void)_apxForget:(CGRect)area {
  if (CGRectIsNull(area) || !_pixels) return;
  CGRect r = CGRectInset(CGRectApplyAffineTransform(area, self._apxToPixels), -3, -3);
  for (NSNumber *key in _tiles.allKeys) {
    _ApxInkTile *t = _tiles[key];
    if (!CGRectIntersectsRect(r, CGRectMake(t->x * TILE, t->y * TILE, TILE, TILE))) continue;
    [t->layer removeFromSuperlayer];
    [_tiles removeObjectForKey:key];
  }
}
- (void)_apxForgetAll {
  for (_ApxInkTile *t in _tiles.allValues) [t->layer removeFromSuperlayer];
  [_tiles removeAllObjects];
}
- (_ApxInkTile *)_apxTile:(int)x :(int)y {
  NSNumber *key = [self _apxKey:x:y];
  _ApxInkTile *t = _tiles[key];
  if (t) return t;
  t = [_ApxInkTile new];
  t->x = x;
  t->y = y;
  t->mask = (ApxInkMask){.x = x * TILE, .y = y * TILE, .w = TILE, .h = TILE};
  _tiles[key] = t;
  CGRect own = CGRectMake(x * TILE - 2, y * TILE - 2, TILE + 4, TILE + 4);
  if (!_work) _work = calloc(TILE, TILE);
  ApxInkMask m = t->mask;
  m.a = _work;
  NSUInteger i = 0;
  for (PKStroke *s in _drawing.strokes) {
    if ([_chosen containsIndex:i++] && _lifted) continue;
    if (!CGRectIntersectsRect(own, CGRectApplyAffineTransform(s.renderBounds, self._apxToPixels))) continue;
    if (!t->done) t->done = calloc(TILE * TILE, 4);
    apx_stroke_over(s, t->done, &m, self._apxToPixels, _dark);
  }
  t->stale = t->done != NULL;
  return t;
}
- (void)_apxFill:(_ApxInkTile *)t {
  if (!t->stale) return;
  t->stale = NO;
  uint8_t *pixels = t->done;
  static uint8_t shown[TILE * TILE * 4];
  if (t->live && t->mask.x1 > t->mask.x0) {
    if (pixels) memcpy(shown, pixels, sizeof shown);
    else memset(shown, 0, sizeof shown);
    pixels = shown;
    if ([_using isKindOfClass:PKInkingTool.class]) {
      double rgba[4];
      apx_ink_color(((PKInkingTool *)_using).ink, _dark, rgba);
      apx_ink_over(shown, &t->mask, rgba);
    } else {
      apx_ink_away(shown, &t->mask);
    }
  }
  if (!pixels) return;
  if (!t->layer) {
    double side = TILE / self._apxScreen;
    t->layer = [CALayer layer];
    t->layer.frame = CGRectMake(t->x * side, t->y * side, side, side);
    t->layer.contentsScale = self._apxScreen;
    [_ink.layer addSublayer:t->layer];
  }
  CGImageRef image = apx_ink_image(pixels, TILE, TILE);
  t->layer.contents = (__bridge_transfer id)image;
}
- (double)_apxScreen { return self.window.screen.scale ?: UIScreen.mainScreen.scale; }
- (void)layoutSubviews {
  [super layoutSubviews];
  [self _apxLayTiles];
  if (_ruler.superview) {
    CGRect b = self.bounds;
    [_ruler _apxFit:b.size];
    _ruler.center = CGPointMake(b.origin.x + _ruler.middle.x, b.origin.y + _ruler.middle.y);
  }
}
- (void)_apxLayTiles {
  double zoom = self.zoomScale, screen = self._apxScreen;
  BOOL dark = self.traitCollection.userInterfaceStyle == UIUserInterfaceStyleDark;
  if (!(zoom > 0)) zoom = 1;
  if (_pixels != zoom * screen || dark != _dark) {
    [self _apxCancel];
    [self _apxForgetAll];
    _pixels = zoom * screen;
    _dark = dark;
    if (_chosen) [self _apxFrame];
  }
  CGRect b = self.bounds;
  if (CGRectIsEmpty(b) || !self.window) return;
  int x0 = floor(CGRectGetMinX(b) * screen / TILE), x1 = floor((CGRectGetMaxX(b) * screen - 1) / TILE);
  int y0 = floor(CGRectGetMinY(b) * screen / TILE), y1 = floor((CGRectGetMaxY(b) * screen - 1) / TILE);
  [CATransaction begin];
  [CATransaction setDisableActions:YES];
  for (NSNumber *key in _tiles.allKeys) {
    _ApxInkTile *t = _tiles[key];
    if (t->x >= x0 - 1 && t->x <= x1 + 1 && t->y >= y0 - 1 && t->y <= y1 + 1) continue;
    [t->layer removeFromSuperlayer];
    [_tiles removeObjectForKey:key];
  }
  BOOL drew = NO;
  for (int y = y0; y <= y1; y++) {
    for (int x = x0; x <= x1; x++) {
      _ApxInkTile *t = [self _apxTile:x:y];
      drew |= t->stale;
      [self _apxFill:t];
    }
  }
  [CATransaction commit];
  if (!drew || _telling) return;
  _telling = YES;
  dispatch_async(dispatch_get_main_queue(), ^{
    self->_telling = NO;
    id<PKCanvasViewDelegate> d = self.delegate;
    if ([d respondsToSelector:@selector(canvasViewDidFinishRendering:)]) [d canvasViewDidFinishRendering:self];
  });
}
- (void)traitCollectionDidChange:(UITraitCollection *)before {
  [super traitCollectionDidChange:before];
  [self setNeedsLayout];
}

// ---- What the finger does ----
- (void)_apxLine:(const ApxPoint *)p count:(NSUInteger)n from:(double)u to:(double)v look:(const ApxInkLook *)look {
  double r = 0;
  CGRect all = CGRectNull;
  for (NSUInteger i = u > 1 ? (NSUInteger)u - 1 : 0; i < n && i <= v + 1; i++) {
    r = fmax(r, fmax(p[i].w, p[i].h) / 2);
    all = CGRectUnion(all, CGRectMake(p[i].x, p[i].y, 0.01, 0.01));
  }
  all = CGRectInset(CGRectApplyAffineTransform(CGRectInset(all, -r, -r), self._apxToPixels), -2, -2);
  [CATransaction begin];
  [CATransaction setDisableActions:YES];
  for (int y = floor(CGRectGetMinY(all) / TILE); y <= floor(CGRectGetMaxY(all) / TILE); y++) {
    for (int x = floor(CGRectGetMinX(all) / TILE); x <= floor(CGRectGetMaxX(all) / TILE); x++) {
      _ApxInkTile *t = _tiles[[self _apxKey:x:y]];  // one that cannot be seen is not there
      if (!t) continue;
      if (!t->live) t->live = calloc(TILE, TILE);
      t->mask.a = t->live;
      apx_ink_curve(&t->mask, p, n, u, v, self._apxToPixels, look);
      t->stale = YES;
      [self _apxFill:t];
    }
  }
  [CATransaction commit];
}
- (void)_apxClean {
  [self _apxDrop];
  if (!_chosen) _loop.path = NULL;
  for (_ApxInkTile *t in _tiles.allValues) {
    if (!t->live) continue;
    free(t->live);
    t->live = NULL;
    t->mask.a = NULL;
    t->mask.x0 = t->mask.x1 = t->mask.y0 = t->mask.y1 = 0;
    t->stale = YES;
    if (t->done || !t->layer) continue;
    [t->layer removeFromSuperlayer];
    t->layer = nil;
  }
  _using = nil;
  _points = nil;
  _before = nil;
  [self setNeedsLayout];
}
- (void)_apxCancel {
  if (!_using) return;
  PKDrawing *before = _before;
  [self _apxClean];
  if (before != _drawing) [self _apxShow:before];
  id<PKCanvasViewDelegate> d = self.delegate;
  if ([d respondsToSelector:@selector(canvasViewDidEndUsingTool:)]) [d canvasViewDidEndUsingTool:self];
}
- (void)_apxTake:(UITouch *)touch {
  CGPoint at = [touch preciseLocationInView:self];
  double zoom = _pixels / self._apxScreen;
  if (_rulerActive && _ruler && [_using isKindOfClass:PKInkingTool.class])
    at = [_ruler _apxGuide:at width:((PKInkingTool *)_using).width * zoom side:&_side];
  ApxPoint p = {.x = at.x / zoom, .y = at.y / zoom, .time = touch.timestamp - _began, .force = 1, .altitude = M_PI_2, .opacity = 1, .second = 1};
  if (touch.type == UITouchTypePencil) p.force = touch.force, p.azimuth = [touch azimuthAngleInView:self], p.altitude = touch.altitudeAngle;
  if ([_using isKindOfClass:PKInkingTool.class]) {
    PKInkingTool *t = (PKInkingTool *)_using;
    double w = t.width;
    if (touch.type == UITouchTypePencil && ![t.inkType isEqual:PKInkTypeMonoline]) w *= 0.6 + 0.4 * fmin(2, p.force);
    p.w = p.h = w;
    if ([t.inkType isEqual:PKInkTypeMarker]) p.h = w * 0.6;
    if ([t.inkType isEqual:PKInkTypeFountainPen] || [t.inkType isEqual:PKInkTypeReed]) p.h = w * 0.3, p.azimuth = t.azimuth;
  } else if ([_using isKindOfClass:PKEraserTool.class]) {
    p.w = p.h = ((PKEraserTool *)_using).width;
    if (((PKEraserTool *)_using).eraserType == PKEraserTypeBitmap) p.w = p.h = p.w / zoom;  // as wide on the screen at any zoom: UNDOCUMENTED
  }
  NSUInteger n = _points.length / sizeof p;
  const ApxPoint *last = n ? (const ApxPoint *)_points.bytes + n - 1 : NULL;
  if (last && hypot(last->x - p.x, last->y - p.y) * _pixels < 1) return;
  [_points appendBytes:&p length:sizeof p];
}
// The curve up to the last point but one does not change any more.
- (void)_apxProgress {
  const ApxPoint *p = _points.bytes;
  NSUInteger n = _points.length / sizeof(ApxPoint);
  if (!n) return;
  if ([_using isKindOfClass:PKLassoTool.class]) {
    [self _apxLoopTo:p count:n];
    return;
  }
  if ([_using isKindOfClass:PKEraserTool.class] && ((PKEraserTool *)_using).eraserType == PKEraserTypeVector) {
    NSUInteger from = _curved ? _curved - 1 : 0, count = n - from;
    CGPoint *line = malloc(count * sizeof *line);
    for (NSUInteger i = 0; i < count; i++) line[i] = CGPointMake(p[from + i].x, p[from + i].y);
    NSMutableArray *left = [NSMutableArray array];
    for (PKStroke *s in _drawing.strokes) {
      if (![s _apxTouches:line count:count radius:p[0].w / 2]) [left addObject:s];
    }
    free(line);
    _curved = n;
    if (left.count < _drawing.strokes.count) [self _apxShow:[[PKDrawing alloc] initWithStrokes:left]];
    return;
  }
  ApxInkLook look = {0};
  if ([_using isKindOfClass:PKInkingTool.class]) look = apx_ink_look(((PKInkingTool *)_using).inkType, _seed, self._apxToPixels);
  if (n == 1) {
    [self _apxLine:p count:1 from:0 to:0 look:&look];
  } else if (n >= 3 && _curved < n - 2) {
    [self _apxLine:p count:n from:_curved to:n - 2 look:&look];
    _curved = n - 2;
  }
}
- (void)_apxInk:(_ApxInkRecognizer *)r {
  id<PKCanvasViewDelegate> d = self.delegate;
  if (r.state == UIGestureRecognizerStateBegan) {
    [self _apxCancel];
    if (_pixels != self.zoomScale * self._apxScreen) [self _apxLayTiles];  // zoomed, and not laid out since
    _using = _tool;
    _points = [NSMutableData data];
    _curved = 0;
    _side = 0;
    _seed = arc4random();
    _date = [NSDate date];
    _before = _drawing;
    _began = r->_touch.timestamp;
    if ([d respondsToSelector:@selector(canvasViewDidBeginUsingTool:)]) [d canvasViewDidBeginUsingTool:self];
  }
  if (!_using) return;
  if (r.state == UIGestureRecognizerStateCancelled || r.state == UIGestureRecognizerStateFailed) {
    [self _apxCancel];
    return;
  }
  if (r->_touch) [self _apxTake:r->_touch];
  [self _apxProgress];
  if (r.state == UIGestureRecognizerStateEnded) [self _apxFinish];
}
- (void)_apxFinish {
  PKTool *tool = _using;
  PKDrawing *before = _before, *now = _drawing;
  NSData *points = [_points copy];
  id<PKCanvasViewDelegate> d = self.delegate;
  if (!points.length) {
  } else if ([tool isKindOfClass:PKLassoTool.class]) {
    [self _apxLassoed:points];
    if ([d respondsToSelector:@selector(canvasViewDidEndUsingTool:)]) [d canvasViewDidEndUsingTool:self];
    return;
  } else if ([tool isKindOfClass:PKInkingTool.class]) {
    PKStrokePath *path = [[PKStrokePath alloc] _initApx:points date:_date];
    now = [_drawing drawingByAppendingStrokes:@[ [[PKStroke alloc] initWithInk:((PKInkingTool *)tool).ink strokePath:path
                                                                    transform:CGAffineTransformIdentity mask:nil randomSeed:_seed] ]];
  } else if (((PKEraserTool *)tool).eraserType != PKEraserTypeVector) {
    now = [self _apxWithout:points];
  }
  [self _apxClean];
  if (now != _drawing) [self _apxShow:now];
  if (now != before) [self _apxRemember:before];
  if ([d respondsToSelector:@selector(canvasViewDidEndUsingTool:)]) [d canvasViewDidEndUsingTool:self];
}
// Every stroke under the eraser is masked: by what the mask had, without the way of the eraser.
- (PKDrawing *)_apxWithout:(NSData *)points {
  const ApxPoint *p = points.bytes;
  NSUInteger n = points.length / sizeof *p;
  double r = p[0].w / 2;
  NSMutableData *line = [NSMutableData dataWithLength:n * sizeof(CGPoint)];
  CGPoint *l = line.mutableBytes;
  CGMutablePathRef way = CGPathCreateMutable();
  for (NSUInteger i = 0; i < n; i++) {
    l[i] = CGPointMake(p[i].x, p[i].y);
    if (!i) {
      CGPathMoveToPoint(way, NULL, p[0].x, p[0].y);
      if (n == 1) CGPathAddLineToPoint(way, NULL, p[0].x + 0.01, p[0].y);
      continue;
    }
    ApxPoint half = apx_point_at(p, n, i - 0.5);
    CGPathAddLineToPoint(way, NULL, half.x, half.y);
    CGPoint at = i + 1 < n ? CGPointMake((p[i - 1].x + 4 * p[i].x + p[i + 1].x) / 6, (p[i - 1].y + 4 * p[i].y + p[i + 1].y) / 6) : l[i];
    CGPathAddLineToPoint(way, NULL, at.x, at.y);
  }
  CGPathRef area = CGPathCreateCopyByStrokingPath(way, NULL, 2 * r, kCGLineCapRound, kCGLineJoinRound, 1);
  CGPathRelease(way);
  NSMutableArray *left = [NSMutableArray array];
  BOOL changed = NO;
  for (PKStroke *s in _drawing.strokes) {
    if (![s _apxTouches:l count:n radius:r]) {
      [left addObject:s];
      continue;
    }
    changed = YES;
    CGAffineTransform back = CGAffineTransformInvert(s.transform);
    CGPathRef own = CGPathCreateCopyByTransformingPath(area, &back);
    UIBezierPath *mask = s.mask ?: [UIBezierPath bezierPathWithRect:CGRectInset(CGRectApplyAffineTransform(s.renderBounds, back), -4, -4)];
    CGPathRef rest = CGPathCreateCopyBySubtractingPath(mask.CGPath, own, mask.usesEvenOddFillRule);
    PKStroke *masked = [s _apxMasked:[UIBezierPath bezierPathWithCGPath:rest]];
    CGPathRelease(own);
    CGPathRelease(rest);
    if (masked._apxShows) [left addObject:masked];
  }
  CGPathRelease(area);
  return changed ? [[PKDrawing alloc] initWithStrokes:left] : _drawing;
}
// ---- The lasso ----
// UNDOCUMENTED, so ours: a loop chooses the strokes that lie in it by half or more, a frame shows them, a finger in the frame moves them, two
// scale and turn them, and a tap in it opens the menu. A tap elsewhere lets them go, or offers to paste.
- (CGRect)_apxChosenBounds {
  CGRect all = CGRectNull;
  for (PKStroke *s in [_drawing.strokes objectsAtIndexes:_chosen ?: NSIndexSet.indexSet]) all = CGRectUnion(all, s.renderBounds);
  return all;
}
- (void)_apxDash:(CGPathRef)path {
  if (!_loop) {
    _loop = [CAShapeLayer layer];
    _loop.fillColor = NULL;
    _loop.lineWidth = 1.5;
    _loop.lineDashPattern = @[ @6, @4 ];
    [self.layer insertSublayer:_loop above:_ink.layer];
  }
  _loop.strokeColor = [UIColor.systemBlueColor resolvedColorWithTraitCollection:self.traitCollection].CGColor;
  [CATransaction begin];
  [CATransaction setDisableActions:YES];
  _loop.path = path;
  [CATransaction commit];
}
- (CGRect)_apxFrameRect {  // on the canvas
  double zoom = _pixels / self._apxScreen;
  return CGRectInset(CGRectApplyAffineTransform(self._apxChosenBounds, CGAffineTransformMakeScale(zoom, zoom)), -8, -8);
}
- (void)_apxFrame { [self _apxDash:[UIBezierPath bezierPathWithRoundedRect:self._apxFrameRect cornerRadius:6].CGPath]; }
- (void)_apxChoose:(NSIndexSet *)chosen {
  if (!chosen.count && !_chosen) return;
  [self _apxDrop];
  _chosen = chosen.count ? [chosen copy] : nil;
  if (_chosen) [self _apxFrame];
  else _loop.path = NULL, [_menu dismissMenu];
}
- (void)_apxLift {
  CGRect area = self._apxFrameRect;
  double zoom = _pixels / self._apxScreen, scale = _pixels, most = 1 << 24, pixels = area.size.width * area.size.height * self._apxScreen * self._apxScreen;
  if (pixels > most) scale *= sqrt(most / pixels);
  __block UIImage *image;
  CGRect part = CGRectApplyAffineTransform(area, CGAffineTransformMakeScale(1 / zoom, 1 / zoom));
  PKDrawing *chosen = [[PKDrawing alloc] initWithStrokes:[_drawing.strokes objectsAtIndexes:_chosen]];
  [self.traitCollection performAsCurrentTraitCollection:^{ image = [chosen imageFromRect:part scale:scale]; }];
  _lifted = [[UIImageView alloc] initWithFrame:area];
  _lifted.image = image;
  [self insertSubview:_lifted aboveSubview:_ink];
  [self _apxForget:self._apxChosenBounds];
  [self setNeedsLayout];
}
- (void)_apxDrop {
  if (!_lifted) return;
  [_lifted removeFromSuperview];
  _lifted = nil;
  [self _apxForget:self._apxChosenBounds];
  [self setNeedsLayout];
  [CATransaction begin];
  [CATransaction setDisableActions:YES];
  _loop.affineTransform = CGAffineTransformIdentity;
  [CATransaction commit];
}
- (BOOL)_apxHoldsPoint:(CGPoint)at { return _chosen && CGRectContainsPoint(self._apxFrameRect, at); }
- (BOOL)_apxHeld:(ApxPoint)p {
  double zoom = _pixels / self._apxScreen;
  return [self _apxHoldsPoint:CGPointMake(p.x * zoom, p.y * zoom)];
}
// The frame and the picture of what was chosen, by a transform of the canvas.
- (void)_apxCarry:(CGAffineTransform)to {
  if (!_lifted) [self _apxLift];
  [CATransaction begin];
  [CATransaction setDisableActions:YES];
  _loop.affineTransform = to;
  [CATransaction commit];
  CGPoint middle = _lifted.center, at = CGPointApplyAffineTransform(middle, to);  // a view is turned about its middle
  to.tx = at.x - middle.x, to.ty = at.y - middle.y;
  _lifted.transform = to;
}
- (void)_apxTurn:(_ApxTurnRecognizer *)r {
  if (!_chosen) return;
  if (r.state == UIGestureRecognizerStateBegan || r.state == UIGestureRecognizerStateChanged) return [self _apxCarry:r->_by];
  CGAffineTransform to = r->_by;
  BOOL done = r.state == UIGestureRecognizerStateEnded && _lifted;
  [self _apxDrop];
  if (!done) return;
  double zoom = _pixels / self._apxScreen;
  to.tx /= zoom, to.ty /= zoom;
  [self _apxPlace:to];
}
- (void)_apxLoopTo:(const ApxPoint *)p count:(NSUInteger)n {
  double zoom = _pixels / self._apxScreen;
  if ([self _apxHeld:p[0]]) {
    CGAffineTransform to = CGAffineTransformMakeTranslation((p[n - 1].x - p[0].x) * zoom, (p[n - 1].y - p[0].y) * zoom);
    if (n > 1) [self _apxCarry:to];
    return;
  }
  [self _apxChoose:nil];
  UIBezierPath *line = [UIBezierPath bezierPath];
  for (NSUInteger i = 0; i < n; i++) {
    CGPoint at = CGPointMake(p[i].x * zoom, p[i].y * zoom);
    if (i) [line addLineToPoint:at];
    else [line moveToPoint:at];
  }
  [self _apxDash:line.CGPath];
}
- (void)_apxLassoed:(NSData *)points {
  const ApxPoint *p = points.bytes;
  NSUInteger n = points.length / sizeof *p;
  double zoom = _pixels / self._apxScreen;
  BOOL held = [self _apxHeld:p[0]], tap = YES;
  for (NSUInteger i = 1; i < n; i++) tap &= hypot(p[i].x - p[0].x, p[i].y - p[0].y) * zoom < 6;
  [self _apxClean];
  if (tap) {
    if (!held) [self _apxChoose:nil];
    if (!_menu) [self addInteraction:_menu = [[UIEditMenuInteraction alloc] initWithDelegate:self]];
    CGPoint at = CGPointMake(p[0].x * zoom, p[0].y * zoom);
    if (held || [self canPerformAction:@selector(paste:) withSender:nil])
      [_menu presentEditMenuWithConfiguration:[UIEditMenuConfiguration configurationWithIdentifier:nil sourcePoint:at]];
  } else if (held) {
    [self _apxPlace:CGAffineTransformMakeTranslation(p[n - 1].x - p[0].x, p[n - 1].y - p[0].y)];
  } else {
    CGPoint *loop = malloc(n * sizeof *loop);
    for (NSUInteger i = 0; i < n; i++) loop[i] = CGPointMake(p[i].x, p[i].y);
    NSIndexSet *in = [_drawing.strokes indexesOfObjectsPassingTest:^BOOL(PKStroke *s, NSUInteger i, BOOL *stop) { return [s _apxWithin:loop count:n]; }];
    free(loop);
    [self _apxChoose:in];
  }
}
// Another drawing of the lasso's making, with what is chosen in it.
- (void)_apxMake:(NSArray<PKStroke *> *)strokes chosen:(NSIndexSet *)chosen {
  [self _apxCancel];
  [self _apxRemember:_drawing];
  [self _apxShow:[[PKDrawing alloc] initWithStrokes:strokes]];
  [self _apxChoose:chosen];
}
- (NSArray<PKStroke *> *)_apxChosenBy:(CGAffineTransform)by {
  return [[[PKDrawing alloc] initWithStrokes:[_drawing.strokes objectsAtIndexes:_chosen]] drawingByApplyingTransform:by].strokes;
}
- (void)_apxPlace:(CGAffineTransform)by {
  NSMutableArray *all = [_drawing.strokes mutableCopy];
  [all replaceObjectsAtIndexes:_chosen withObjects:[self _apxChosenBy:by]];
  [self _apxMake:all chosen:_chosen];
}
- (void)_apxAdd:(NSArray<PKStroke *> *)strokes {
  [self _apxMake:[_drawing.strokes arrayByAddingObjectsFromArray:strokes]
          chosen:[NSIndexSet indexSetWithIndexesInRange:NSMakeRange(_drawing.strokes.count, strokes.count)]];
}
- (void)delete:(id)sender {
  if (!_chosen) return;
  NSMutableArray *left = [_drawing.strokes mutableCopy];
  [left removeObjectsAtIndexes:_chosen];
  [self _apxMake:left chosen:nil];
}
- (void)duplicate:(id)sender {
  double by = 20 / (_pixels / self._apxScreen);
  if (_chosen) [self _apxAdd:[self _apxChosenBy:CGAffineTransformMakeTranslation(by, by)]];
}
- (void)copy:(id)sender {
  if (!_chosen) return;
  PKDrawing *some = [[PKDrawing alloc] initWithStrokes:[_drawing.strokes objectsAtIndexes:_chosen]];
  [UIPasteboard.generalPasteboard setData:some.dataRepresentation forPasteboardType:(__bridge NSString *)PKAppleDrawingTypeIdentifier];
}
- (void)cut:(id)sender {
  [self copy:sender];
  [self delete:sender];
}
- (void)paste:(id)sender {
  NSData *data = [UIPasteboard.generalPasteboard dataForPasteboardType:(__bridge NSString *)PKAppleDrawingTypeIdentifier];
  PKDrawing *some = data ? [[PKDrawing alloc] initWithData:data error:NULL] : nil;
  if (!some.strokes.count || !_pixels) return;
  double zoom = _pixels / self._apxScreen;
  CGRect b = self.bounds, own = some.bounds;  // into the middle of what is seen
  some = [some drawingByApplyingTransform:CGAffineTransformMakeTranslation(CGRectGetMidX(b) / zoom - CGRectGetMidX(own), CGRectGetMidY(b) / zoom - CGRectGetMidY(own))];
  [self _apxAdd:some.strokes];
}
- (void)selectAll:(id)sender { [self _apxChoose:[NSIndexSet indexSetWithIndexesInRange:NSMakeRange(0, _drawing.strokes.count)]]; }
- (BOOL)canPerformAction:(SEL)action withSender:(id)sender {
  if (action == @selector(cut:) || action == @selector(copy:) || action == @selector(delete:) || action == @selector(duplicate:)) return _chosen != nil;
  BOOL lasso = [_tool isKindOfClass:PKLassoTool.class];
  if (action == @selector(selectAll:)) return lasso && _drawing.strokes.count;
  if (action == @selector(paste:)) return lasso && [UIPasteboard.generalPasteboard containsPasteboardTypes:@[ (__bridge NSString *)PKAppleDrawingTypeIdentifier ]];
  return [super canPerformAction:action withSender:sender];
}
- (UIMenu *)editMenuInteraction:(UIEditMenuInteraction *)i menuForConfiguration:(UIEditMenuConfiguration *)c suggestedActions:(NSArray<UIMenuElement *> *)suggested {
  NSMutableArray *all = [NSMutableArray array];
  __weak PKCanvasView *me = self;
  for (NSArray<NSString *> *each in @[ @[ @"Cut", @"cut:" ], @[ @"Copy", @"copy:" ], @[ @"Paste", @"paste:" ], @[ @"Delete", @"delete:" ], @[ @"Duplicate", @"duplicate:" ] ]) {
    SEL what = NSSelectorFromString(each[1]);
    if (![self canPerformAction:what withSender:nil]) continue;
    [all addObject:[UIAction actionWithTitle:apx_kit_string(each[0]) image:nil identifier:nil handler:^(UIAction *a) {
      PKCanvasView *canvas = me;
      if (canvas) ((void (*)(id, SEL, id))[canvas methodForSelector:what])(canvas, what, nil);
    }]];
  }
  return [UIMenu menuWithChildren:all];
}
- (CGRect)editMenuInteraction:(UIEditMenuInteraction *)i targetRectForConfiguration:(UIEditMenuConfiguration *)c {
  return _chosen ? CGRectIntersection(self._apxFrameRect, self.bounds) : (CGRect){c.sourcePoint, {1, 1}};
}
@end
