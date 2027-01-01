// Where a film is seen. Without a decoder for it, it is as large as the film would be, black, and says why there is nothing in it.
#import "../../QuartzCore/QuartzCore_Private.h"
#import "../../CoreGraphics/CGPrivate.h"
#import "Film.h"
#import "AVSampleBufferRenderer.h"
#import "Subtitles.h"

AVLayerVideoGravity const AVLayerVideoGravityResize = @"AVLayerVideoGravityResize", AVLayerVideoGravityResizeAspect = @"AVLayerVideoGravityResizeAspect",
                          AVLayerVideoGravityResizeAspectFill = @"AVLayerVideoGravityResizeAspectFill";

CGRect AVMakeRectWithAspectRatioInsideRect(CGSize ratio, CGRect r) {
  if (ratio.width <= 0 || ratio.height <= 0) return CGRectMake(CGRectGetMidX(r), CGRectGetMidY(r), 0, 0);
  double scale = MIN(r.size.width / ratio.width, r.size.height / ratio.height);
  double w = ratio.width * scale, h = ratio.height * scale;
  return CGRectMake(r.origin.x + (r.size.width - w) / 2, r.origin.y + (r.size.height - h) / 2, w, h);
}

CGRect ApxVideoRect(CGSize film, CGRect b, AVLayerVideoGravity gravity) {
  if ([gravity isEqual:AVLayerVideoGravityResize]) return b;
  if (![gravity isEqual:AVLayerVideoGravityResizeAspectFill]) return AVMakeRectWithAspectRatioInsideRect(film, b);
  if (film.width <= 0 || film.height <= 0) return CGRectZero;
  double k = MAX(b.size.width / film.width, b.size.height / film.height), w = film.width * k, h = film.height * k;
  return CGRectMake(CGRectGetMidX(b) - w / 2, CGRectGetMidY(b) - h / 2, w, h);
}

@implementation AVPlayerLayer {
  AVPlayer *_player;
  AVLayerVideoGravity _gravity;
  NSString *_film;  // "H.264 1280x720" of the item that is ready, or nil
  CGSize _size;
  NSArray<ApxCue *> *_cues;  // the subtitles that it showed when it was looked at last
  unsigned _cuesRender;      // how often the screen was drawn when they came
  BOOL _cuesNew;
}
static NSHashTable<AVPlayerLayer *> *gShown;  // those with a player; the main thread's
+ (AVPlayerLayer *)playerLayerWithPlayer:(AVPlayer *)player {
  AVPlayerLayer *l = [self layer];
  l.player = player;
  return l;
}
- (instancetype)initWithLayer:(id)layer {
  if ((self = [super initWithLayer:layer]) && [layer isKindOfClass:AVPlayerLayer.class]) {
    AVPlayerLayer *o = layer;
    _player = o->_player;
    _gravity = o->_gravity;
    _film = o->_film;
    _size = o->_size;
    _readyForDisplay = o->_readyForDisplay;
  }
  return self;
}
- (AVPlayer *)player { return _player; }
- (void)setPlayer:(AVPlayer *)player {
  if (player == _player) return;
  [_player _apxLayer:self added:NO];
  _player = player;
  [player _apxLayer:self added:YES];
  ApxOnMainNow(^{
    if (!gShown) gShown = [NSHashTable weakObjectsHashTable];
    if (self->_player) [gShown addObject:self];
    else [gShown removeObject:self];
    [self _apxPlayerChanged];
  });
}
- (AVLayerVideoGravity)videoGravity { return _gravity ?: AVLayerVideoGravityResizeAspect; }
- (void)setVideoGravity:(AVLayerVideoGravity)gravity {
  id<CAAction> action = ApxLayerWillChange(self, @"videoGravity");
  _gravity = [gravity copy];
  ApxLayerDidChange(self, @"videoGravity", action);
}
- (void)_apxPlayerChanged {
  AVPlayerItem *item = _player._apxSeen;
  NSString *film = item._apxReady ? item.asset._apxPictureName : nil;
  ApxFilmScreen *screen = film ? item._apxScreen : nil;
  CGSize size = film ? item.presentationSize : _size;  // the name does not say how a film is turned
  if ((film != _film && ![film isEqual:_film]) || !CGSizeEqualToSize(size, _size)) {
    id<CAAction> action = ApxLayerWillChange(self, @"contents");
    _film = film;
    _size = size;
    ApxLayerDidChange(self, @"contents", action);
  }
  // When the first picture is there. YES also when none will ever come (and not while a server is asked again): an app shows what waits for this,
  // and takes its spinner away.
  BOOL ready = film && (!screen || [screen pictureAt:item._apxPlace patience:0] || (screen.failed && !screen.retries));
  if (_readyForDisplay != ready) {
    SET_KEY(self, "readyForDisplay", _readyForDisplay = ready);
    [self _apxMoved];
  }
}
- (void)_apxMoved {
  if (!_film) return;
  ApxLayerDidChange(self, nil, nil);  // no property of the layer: another picture is no reason for an animation
}
static ApxFilmScreen *seen(AVPlayerLayer *l) {  // what it shows, if somebody may see it
  AVPlayerItem *item = l->_player._apxSeen;
  ApxFilmScreen *screen = item ? item->_screen : nil;
  if (!l->_film || !screen || item._apxCovered || !ApxLayerRoot(l)->_isRoot) return nil;
  for (CALayer *up = l; up; up = up->_superlayer) if (up->_v.hidden) return nil;
  return screen;
}
static BOOL says(AVPlayerLayer *l, AVPlayerItem *item, unsigned render) {  // other subtitles, which were not drawn so far
  NSArray *cues = item._apxTexts;
  if (cues != l->_cues) {
    l->_cues = cues;
    l->_cuesRender = render;
    l->_cuesNew = YES;
  }
  return l->_cuesNew && (l->_cuesNew = l->_cuesRender == render);
}
// For QuartzCore's clock: 0, nothing plays where somebody could see it; 1, something does; 2, and there is a new picture of it. A film is as
// endless as an animation that repeats: nobody waits for it. One that has failed may go on at the next key picture, or when it is read again.
int ApxFilmsState(unsigned render) {
  int state = ApxSampleLayersState(render);
  for (AVPlayerLayer *l in gShown.allObjects) {
    ApxFilmScreen *screen = seen(l);
    AVPlayerItem *item = l->_player._apxSeen;
    if (screen && (item._apxRuns || screen.retries) && ![screen rests:item._apxPlace]) state = MAX(state, [screen turns:item._apxPlace render:render] ? 2 : 1);
    if (screen && item._apxRuns && says(l, item, render)) state = 2;
  }
  return state;
}
BOOL ApxFilmsLate(void) {  // a picture of the screen would not have the pictures of now
  for (AVPlayerLayer *l in gShown.allObjects) if ([seen(l) late:l->_player._apxSeen._apxPlace]) return YES;
  return ApxSampleLayersLate();
}
BOOL ApxFilmsWork(void) {  // a film that stands still waits for its picture
  for (AVPlayerLayer *l in gShown.allObjects) {
    AVPlayerItem *item = l->_player._apxSeen;
    if (!item._apxRuns && (seen(l).works || (seen(l) && item._apxTextsWork))) return YES;
  }
  return ApxSampleLayersWork();
}
- (CGRect)videoRect { return _film ? ApxVideoRect(_size, self.bounds, self.videoGravity) : CGRectZero; }
- (BOOL)_apxHasOwnContent { return _film != nil; }
- (void)_apxDrawContentInCairo:(cairo_t *)cr alpha:(double)alpha {
  cairo_save(cr);
  [self _apxDrawFilmInCairo:cr alpha:alpha];
  cairo_restore(cr);
  AVPlayerItem *item = _player._apxSeen;
  CGRect film = self.videoRect, part = CGRectIntersection(film, self.bounds);
  if (!_film || CGRectIsEmpty(part) || item._apxCovered) return;
  NSArray *cues = item._apxTexts;
  if (!cues) return;
  CGContextRef ctx = ApxCGContextCreateWithCairo(cr, self.contentsScale);
  UIGraphicsPushContext(ctx);
  ApxCuesDraw(cues, film, part, alpha);
  UIGraphicsPopContext();
  CGContextRelease(ctx);
}
- (void)_apxDrawFilmInCairo:(cairo_t *)cr alpha:(double)alpha {
  CGRect b = self.bounds, whole = self.videoRect, r = CGRectIntersection(whole, b);
  if (!_film || CGRectIsEmpty(r)) return;
  double x1, y1, x2, y2;
  cairo_clip_extents(cr, &x1, &y1, &x2, &y2);
  if (!CGRectIntersectsRect(r, CGRectMake(x1, y1, x2 - x1, y2 - y1))) return;  // nobody sees it, and it is not decoded for that
  AVPlayerItem *item = _player._apxSeen;
  ApxFilmScreen *screen = item._apxScreen;
  if (item._apxCovered) return;
  // A film whose loader needs the main thread, which is this one, must not be waited for.
  ApxFilmPicture *p = [screen pictureAt:item._apxPlace patience:item.asset._apxNeedsMain ? 0 : apx_render_patience()];
  if (screen && !p && (!screen.failed || screen.retries)) return;
  cairo_rectangle(cr, r.origin.x, r.origin.y, r.size.width, r.size.height);
  cairo_clip(cr);
  CGSize own = item._apxOwnSize;
  CGAffineTransform turn = item._apxTurn;
  CGRect turned = CGRectApplyAffineTransform((CGRect){CGPointZero, own}, turn);
  if (p && turned.size.width > 0 && turned.size.height > 0) {
    double kx = whole.size.width / turned.size.width, ky = whole.size.height / turned.size.height, dx = 1, zero = 0, dy = 0, dy1 = 1;
    cairo_user_to_device_distance(cr, &dx, &zero);
    cairo_user_to_device_distance(cr, &dy, &dy1);
    double k = MAX(kx, ky) * MAX(hypot(dx, zero), hypot(dy, dy1));
    CGSize room = CGSizeMake(own.width * k, own.height * k);
    void *surface = [p surfaceFor:room];
    [screen drawn:p room:room];
    if (!surface) return;
    cairo_translate(cr, whole.origin.x, whole.origin.y);
    cairo_scale(cr, kx, ky);
    cairo_translate(cr, -turned.origin.x, -turned.origin.y);
    ApxFilmPaint(cr, surface, own, turn, alpha);
    return;
  }
  cairo_set_source_rgba(cr, 0, 0, 0, alpha);
  cairo_paint(cr);
  NSString *text = [screen ? @"Cannot be decoded: " : @"No video decoder: " stringByAppendingString:_film];
  NSDictionary *how = @{NSFontAttributeName : [UIFont systemFontOfSize:11], NSForegroundColorAttributeName : [UIColor colorWithWhite:0.6 alpha:alpha]};
  CGSize size = [text sizeWithAttributes:how];
  CGContextRef ctx = ApxCGContextCreateWithCairo(cr, self.contentsScale);
  UIGraphicsPushContext(ctx);
  // Below the middle, where controls usually have their large button.
  [text drawAtPoint:CGPointMake(round(CGRectGetMidX(r) - size.width / 2), round(CGRectGetMidY(r) + MIN(r.size.height / 4, 60) - size.height / 2)) withAttributes:how];
  UIGraphicsPopContext();
  CGContextRelease(ctx);
}
@end
