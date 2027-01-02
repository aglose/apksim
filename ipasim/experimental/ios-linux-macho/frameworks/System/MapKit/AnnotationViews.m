// The views of annotations: pictures, pins, markers and the user's dot. A map puts them where they belong (MKMapView.m).
#import "MapKit_Private.h"

NSString *const MKMapViewDefaultAnnotationViewReuseIdentifier = @"MKMapViewDefaultAnnotationViewReuseIdentifier";

static NSString *title_of(id<MKAnnotation> a) { return [a respondsToSelector:@selector(title)] ? a.title : nil; }
static NSString *subtitle_of(id<MKAnnotation> a) { return [a respondsToSelector:@selector(subtitle)] ? a.subtitle : nil; }

@implementation MKAnnotationView
- (instancetype)initWithAnnotation:(id<MKAnnotation>)annotation reuseIdentifier:(NSString *)identifier {
  if ((self = [super initWithFrame:CGRectZero])) {
    _annotation = annotation;
    _reuseIdentifier = [identifier copy];
    _enabled = YES;
    _displayPriority = MKFeatureDisplayPriorityRequired;
    _zPriority = MKAnnotationViewZPriorityDefaultUnselected;
    _selectedZPriority = MKAnnotationViewZPriorityDefaultSelected;
    [self _apxStacked];
  }
  return self;
}
- (void)prepareForReuse {
  self.selected = NO;
  [_apxCallout removeFromSuperview];
  _apxCallout = nil;
  _clusterAnnotationView = nil;
  _dragState = MKAnnotationViewDragStateNone;
}
- (void)prepareForDisplay {}
- (void)setImage:(UIImage *)image {
  _image = image;
  UIImageView *view = (UIImageView *)[self viewWithTag:0x6d6b];
  if (!view) {
    view = [UIImageView new];
    view.tag = 0x6d6b;
    [self insertSubview:view atIndex:0];
  }
  view.image = image;
  self.bounds = view.frame = (CGRect){CGPointZero, image.size};
}
- (void)setSelected:(BOOL)selected { [self setSelected:selected animated:NO]; }
- (void)setSelected:(BOOL)selected animated:(BOOL)animated {
  _selected = selected;
  [self _apxStacked];
}
- (void)_apxStacked { self.layer.zPosition = _selected ? _selectedZPriority : _zPriority; }
#define SAID(Setter, type, ivar, then) - (void)set##Setter:(type)v { ivar = v; then; }
SAID(ZPriority, MKAnnotationViewZPriority, _zPriority, [self _apxStacked])
SAID(SelectedZPriority, MKAnnotationViewZPriority, _selectedZPriority, [self _apxStacked])
SAID(DisplayPriority, MKFeatureDisplayPriority, _displayPriority, [__apxMap _apxViewsChanged])
SAID(CollisionMode, MKAnnotationViewCollisionMode, _collisionMode, [__apxMap _apxViewsChanged])
SAID(CenterOffset, CGPoint, _centerOffset, [__apxMap _apxViewsChanged])
- (void)setClusteringIdentifier:(NSString *)identifier {
  _clusteringIdentifier = [identifier copy];
  [__apxMap _apxViewsChanged];
}
// A view that has its own way to be lifted overrides the second one, and says when it is done by setting the state.
- (void)setDragState:(MKAnnotationViewDragState)state {
  MKAnnotationViewDragState old = _dragState;
  _dragState = state;
  if (old != state) [__apxMap _apxView:self dragged:state from:old];
}
- (void)setDragState:(MKAnnotationViewDragState)state animated:(BOOL)animated { self.dragState = state; }
// The callout's own parts are read while it is open.
- (BOOL)isAccessibilityElement { return !_apxCallout; }
- (NSString *)accessibilityLabel {
  NSString *own = [super accessibilityLabel];
  if (own) return own;
  NSString *title = title_of(_annotation), *subtitle = subtitle_of(_annotation);
  return title.length && subtitle.length ? [NSString stringWithFormat:@"%@, %@", title, subtitle] : title ?: subtitle;
}
@end
// Pins and markers are lifted and put down at once.
#define LIFTED                                                                                                              \
  -(void)setDragState : (MKAnnotationViewDragState)state animated : (BOOL)animated {                                        \
    [super setDragState:state animated:animated];                                                                           \
    if (self.dragState == MKAnnotationViewDragStateStarting) self.dragState = MKAnnotationViewDragStateDragging;            \
    if (self.dragState == MKAnnotationViewDragStateEnding || self.dragState == MKAnnotationViewDragStateCanceling)          \
      self.dragState = MKAnnotationViewDragStateNone;                                                                       \
  }

@implementation MKPinAnnotationView
+ (UIColor *)redPinColor { return UIColor.systemRedColor; }
+ (UIColor *)greenPinColor { return UIColor.systemGreenColor; }
+ (UIColor *)purplePinColor { return UIColor.systemPurpleColor; }
- (instancetype)initWithAnnotation:(id<MKAnnotation>)annotation reuseIdentifier:(NSString *)identifier {
  if ((self = [super initWithAnnotation:annotation reuseIdentifier:identifier])) {
    self.backgroundColor = UIColor.clearColor;
    self.bounds = CGRectMake(0, 0, 20, 36);
    self.centerOffset = CGPointMake(0, -18);
    _pinTintColor = UIColor.systemRedColor;
  }
  return self;
}
- (void)setPinTintColor:(UIColor *)color {
  _pinTintColor = color ?: UIColor.systemRedColor;
  [self setNeedsDisplay];
}
- (void)setPinColor:(MKPinAnnotationColor)color {
  _pinColor = color;
  self.pinTintColor = color == MKPinAnnotationColorGreen ? UIColor.systemGreenColor : color == MKPinAnnotationColorPurple ? UIColor.systemPurpleColor : UIColor.systemRedColor;
}
LIFTED
- (void)drawRect:(CGRect)rect {
  [UIColor.grayColor setFill];
  UIRectFill(CGRectMake(9, 16, 2, 20));
  [_pinTintColor setFill];
  [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(2, 1, 16, 16)] fill];
}
@end

// The words below a marker. Its view reads them out, so they are no element of their own.
@interface ApxMarkerWords : UIView
@property (nonatomic, copy) NSString *title, *subtitle;
@end
@implementation ApxMarkerWords
static NSDictionary *words_look(BOOL small) {
  return @{NSFontAttributeName : [UIFont systemFontOfSize:small ? 9 : 11 weight:small ? UIFontWeightRegular : UIFontWeightSemibold], NSForegroundColorAttributeName : UIColor.labelColor};
}
- (void)fit:(CGFloat)middle top:(CGFloat)top {
  CGSize a = _title.length ? [_title sizeWithAttributes:words_look(NO)] : CGSizeZero, b = _subtitle.length ? [_subtitle sizeWithAttributes:words_look(YES)] : CGSizeZero;
  CGFloat w = MIN(160, ceil(MAX(a.width, b.width)));
  self.frame = CGRectMake(middle - w / 2, top, w, ceil(a.height + b.height));
  self.hidden = !(a.height + b.height > 0);
  [self setNeedsDisplay];
}
- (void)drawRect:(CGRect)rect {
  CGFloat y = 0;
  for (NSString *text in [NSArray arrayWithObjects:_title ?: @"", _subtitle, nil]) {
    NSDictionary *look = words_look(text != _title);
    CGSize s = [text sizeWithAttributes:look];
    if (text.length) [text drawInRect:CGRectMake(MAX(0, (self.bounds.size.width - s.width) / 2), y, self.bounds.size.width, s.height) withAttributes:look];
    if (text.length) y += s.height;
  }
}
@end
@implementation MKMarkerAnnotationView {
  ApxMarkerWords *_words;
}
- (instancetype)initWithAnnotation:(id<MKAnnotation>)annotation reuseIdentifier:(NSString *)identifier {
  if ((self = [super initWithAnnotation:annotation reuseIdentifier:identifier])) {
    self.backgroundColor = UIColor.clearColor;
    self.bounds = CGRectMake(0, 0, 28, 34);
    self.centerOffset = CGPointMake(0, -17);
    self.displayPriority = MKFeatureDisplayPriorityDefaultLow;
    _words = [ApxMarkerWords new];
    _words.backgroundColor = UIColor.clearColor;
    _words.userInteractionEnabled = NO;
    [self addSubview:_words];
    [self _apxRead];
  }
  return self;
}
#define REDRAWN(Setter, type, ivar) - (void)set##Setter:(type)v { ivar = [v copy]; [self setNeedsDisplay]; }
REDRAWN(MarkerTintColor, UIColor *, _markerTintColor)
REDRAWN(GlyphTintColor, UIColor *, _glyphTintColor)
REDRAWN(GlyphText, NSString *, _glyphText)
#define READ(Setter, type, ivar) - (void)set##Setter:(type)v { ivar = v; [self setNeedsDisplay]; [self _apxRead]; }
READ(GlyphImage, UIImage *, _glyphImage)
READ(SelectedGlyphImage, UIImage *, _selectedGlyphImage)
READ(TitleVisibility, MKFeatureVisibility, _titleVisibility)
READ(SubtitleVisibility, MKFeatureVisibility, _subtitleVisibility)
- (void)setAnnotation:(id<MKAnnotation>)a {
  super.annotation = a;
  [self setNeedsDisplay];
  [self _apxRead];
}
- (void)setSelected:(BOOL)selected animated:(BOOL)animated {
  [super setSelected:selected animated:animated];
  [self setNeedsDisplay];
  [self _apxRead];
}
- (void)prepareForDisplay {
  [super prepareForDisplay];
  [self _apxRead];
}
// The title is there unless it is hidden, the subtitle when the marker is chosen or always.
- (void)_apxRead {
  if (!_words) return;
  _words.title = _titleVisibility == MKFeatureVisibilityHidden ? nil : title_of(self.annotation);
  BOOL more = _subtitleVisibility == MKFeatureVisibilityVisible || (_subtitleVisibility == MKFeatureVisibilityAdaptive && self.selected);
  _words.subtitle = more ? subtitle_of(self.annotation) : nil;
  [_words fit:self.bounds.size.width / 2 top:self.bounds.size.height + 1];
}
LIFTED
- (void)drawRect:(CGRect)rect {
  id a = self.annotation;
  MKIconStyle *style = [a isKindOfClass:MKMapFeatureAnnotation.class] ? [a iconStyle] : nil;
  if ([a isKindOfClass:MKMapItemAnnotation.class] && [a mapItem].pointOfInterestCategory) style = [[MKIconStyle alloc] _initApxCategory:[a mapItem].pointOfInterestCategory];
  UIImage *image = self.selected && _selectedGlyphImage ? _selectedGlyphImage : _glyphImage;
  NSString *text = _glyphText;
  if (!image && !text.length && [a isKindOfClass:MKClusterAnnotation.class]) text = [NSString stringWithFormat:@"%lu", (unsigned long)[a memberAnnotations].count];
  if (!image && !text.length) image = style.image;
  [_markerTintColor ?: style.backgroundColor ?: UIColor.systemRedColor setFill];
  UIBezierPath *tip = [UIBezierPath bezierPath];
  [tip moveToPoint:CGPointMake(8, 25)];
  [tip addLineToPoint:CGPointMake(20, 25)];
  [tip addLineToPoint:CGPointMake(14, 34)];
  [tip closePath];
  [tip fill];
  [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(0, 0, 28, 28)] fill];
  UIColor *glyph = _glyphTintColor ?: UIColor.whiteColor;
  [glyph setFill];
  if (image) {
    [[image imageWithTintColor:glyph] drawInRect:CGRectMake(6, 6, 16, 16)];
  } else if (text.length) {
    NSDictionary *look = @{NSFontAttributeName : [UIFont boldSystemFontOfSize:text.length > 2 ? 10 : 13], NSForegroundColorAttributeName : glyph};
    CGSize s = [text sizeWithAttributes:look];
    [text drawAtPoint:CGPointMake(14 - s.width / 2, 14 - s.height / 2) withAttributes:look];
  } else {
    [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(9, 9, 10, 10)] fill];
  }
}
@end
@implementation MKUserLocationView
- (instancetype)initWithAnnotation:(id<MKAnnotation>)annotation reuseIdentifier:(NSString *)identifier {
  if ((self = [super initWithAnnotation:annotation reuseIdentifier:identifier])) {
    self.bounds = CGRectMake(0, 0, 22, 22);
    self.layer.cornerRadius = 11;
    self.layer.borderWidth = 3;
    self.layer.borderColor = UIColor.whiteColor.CGColor;
    self.backgroundColor = UIColor.systemBlueColor;
  }
  return self;
}
@end
