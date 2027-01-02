// Scale, compass and buttons beside or on a map.
#import "MapKit_Private.h"

@implementation UIView (ApxMapControl)
- (void)_apxMapMoved:(MKMapView *)map {}
@end
#define ON_MAP                              \
  -(void)setMapView : (MKMapView *)map {    \
    _mapView = map;                         \
    [map _apxAttach:self];                  \
    [self _apxMapMoved:map];                \
  }
static UIColor *plate(void) { return [UIColor.systemBackgroundColor colorWithAlphaComponent:0.85]; }

@implementation MKScaleView {
  double _scale, _length;  // map points per point, points
  NSString *_text;
  id _fades;
}
+ (instancetype)scaleViewWithMapView:(MKMapView *)map {
  MKScaleView *v = [[self alloc] initWithFrame:CGRectMake(0, 0, 120, 20)];
  v.mapView = map;
  return v;
}
- (instancetype)initWithFrame:(CGRect)frame {
  if ((self = [super initWithFrame:frame])) self.opaque = NO, self.backgroundColor = UIColor.clearColor, self.userInteractionEnabled = NO;
  return self;
}
- (void)dealloc { if (_fades) ApxCancel(_fades); }
ON_MAP
- (CGSize)intrinsicContentSize { return CGSizeMake(120, 20); }
- (void)setScaleVisibility:(MKFeatureVisibility)v { _scaleVisibility = v; [self _apxShow]; }
- (void)setLegendAlignment:(MKScaleViewAlignment)a { _legendAlignment = a; [self setNeedsDisplay]; }
// Where it may choose, it is there for a moment after a zoom.
- (void)_apxShow {
  self.alpha = _scaleVisibility == MKFeatureVisibilityVisible || (_scaleVisibility == MKFeatureVisibilityAdaptive && _fades) ? 1 : 0;
}
- (void)_apxMapMoved:(MKMapView *)map {
  ApxSight s = map._apxSight;
  if (!(s.scale > 0) || s.scale == _scale) return [self _apxShow];
  BOOL zoomed = _scale > 0;
  _scale = s.scale;
  double metres = 100 * s.scale * MKMetersPerMapPointAtLatitude(map.centerCoordinate.latitude);
  BOOL metric = [[NSLocale.currentLocale objectForKey:NSLocaleUsesMetricSystem] boolValue];
  double unit = metric ? (metres < 1000 ? 1 : 1000) : (metres < 1609.344 / 4 ? 0.3048 : 1609.344), most = metres / unit, step = pow(10, floor(log10(most)));
  double n = most >= 5 * step ? 5 * step : most >= 2 * step ? 2 * step : step;  // the longest of 1, 2, 5, 10...
  _length = 100 * n / most;
  _text = [NSString stringWithFormat:@"%g %@", n, metric ? (unit == 1 ? @"m" : @"km") : unit < 1 ? @"ft" : @"mi"];
  self.accessibilityLabel = _text;
  if (_fades) ApxCancel(_fades);
  __weak MKScaleView *weak = self;
  _fades = zoomed ? ApxAfter(1.5, ^{
    MKScaleView *me = weak;
    if (me) me->_fades = nil, [me _apxShow];
  }) : nil;
  [self _apxShow];
  [self setNeedsDisplay];
}
- (void)drawRect:(CGRect)rect {
  CGFloat w = self.bounds.size.width, x = _legendAlignment == MKScaleViewAlignmentTrailing ? w - _length - 1 : _legendAlignment == MKScaleViewAlignmentCenter ? (w - _length) / 2 : 1;
  [UIColor.labelColor setFill];
  UIRectFill(CGRectMake(x, 16, _length, 2));
  UIRectFill(CGRectMake(x, 12, 1, 6));
  UIRectFill(CGRectMake(x + _length - 1, 12, 1, 6));
  [_text drawAtPoint:CGPointMake(x + 3, 1) withAttributes:@{NSFontAttributeName : [UIFont systemFontOfSize:9], NSForegroundColorAttributeName : UIColor.labelColor}];
}
@end

@implementation MKCompassButton {
  double _heading;
}
+ (instancetype)compassButtonWithMapView:(MKMapView *)map {
  MKCompassButton *v = [[self alloc] initWithFrame:CGRectMake(0, 0, 40, 40)];
  v.mapView = map;
  return v;
}
- (instancetype)initWithFrame:(CGRect)frame {
  if ((self = [super initWithFrame:frame])) {
    self.opaque = NO, self.backgroundColor = UIColor.clearColor;
    self.isAccessibilityElement = YES, self.accessibilityLabel = @"Compass", self.accessibilityTraits = UIAccessibilityTraitButton;
    [self addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(_apxNorth)]];
    [self _apxMapMoved:nil];
  }
  return self;
}
ON_MAP
- (CGSize)intrinsicContentSize { return CGSizeMake(40, 40); }
- (void)setCompassVisibility:(MKFeatureVisibility)v { _compassVisibility = v; [self _apxMapMoved:_mapView]; }
- (void)_apxNorth {
  MKMapCamera *c = _mapView.camera;
  c.heading = 0;
  [_mapView setCamera:c animated:YES];
}
- (void)_apxMapMoved:(MKMapView *)map {
  _heading = map ? map._apxSight.heading : 0;
  self.alpha = _compassVisibility == MKFeatureVisibilityVisible || (_compassVisibility == MKFeatureVisibilityAdaptive && _heading != 0) ? 1 : 0;
  [self setNeedsDisplay];
}
- (void)drawRect:(CGRect)rect {
  CGContextRef c = UIGraphicsGetCurrentContext();
  CGFloat side = MIN(self.bounds.size.width, self.bounds.size.height), r = side / 2 - 1;
  CGContextTranslateCTM(c, self.bounds.size.width / 2, self.bounds.size.height / 2);
  [plate() setFill];
  [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(-r, -r, 2 * r, 2 * r)] fill];
  CGContextRotateCTM(c, -_heading * M_PI / 180);
  for (int south = 0; south < 2; south++) {
    UIBezierPath *half = [UIBezierPath bezierPath];
    [half moveToPoint:CGPointMake(-r * 0.25, 0)];
    [half addLineToPoint:CGPointMake(r * 0.25, 0)];
    [half addLineToPoint:CGPointMake(0, south ? r * 0.75 : -r * 0.75)];
    [half closePath];
    [south ? UIColor.systemGrayColor : UIColor.systemRedColor setFill];
    [half fill];
  }
}
@end

static UIButton *button(UIView *in, CGRect frame, NSString *title, NSString *label, SEL action) {
  UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
  b.frame = frame;
  [b setTitle:title forState:UIControlStateNormal];
  b.accessibilityLabel = label;
  b.backgroundColor = plate();
  b.layer.cornerRadius = 8;
  [b addTarget:in action:action forControlEvents:UIControlEventTouchUpInside];
  [in addSubview:b];
  return b;
}
@implementation MKZoomControl {
  UIButton *_out, *_in;
}
+ (instancetype)zoomControlWithMapView:(MKMapView *)map {
  MKZoomControl *v = [[self alloc] initWithFrame:CGRectMake(0, 0, 80, 40)];
  v.mapView = map;
  return v;
}
- (instancetype)initWithFrame:(CGRect)frame {
  if ((self = [super initWithFrame:frame])) {
    _out = button(self, CGRectMake(0, 0, 39, 40), @"−", @"Zoom Out", @selector(_apxOut));
    _in = button(self, CGRectMake(41, 0, 39, 40), @"+", @"Zoom In", @selector(_apxIn));
  }
  return self;
}
ON_MAP
- (CGSize)intrinsicContentSize { return CGSizeMake(80, 40); }
- (void)_apxOut { [_mapView _apxZoom:0.5]; }
- (void)_apxIn { [_mapView _apxZoom:2]; }
- (void)_apxMapMoved:(MKMapView *)map { _in.enabled = _out.enabled = map.zoomEnabled; }
@end
@implementation MKPitchControl {
  UIButton *_button;
}
+ (instancetype)pitchControlWithMapView:(MKMapView *)map {
  MKPitchControl *v = [[self alloc] initWithFrame:CGRectMake(0, 0, 40, 40)];
  v.mapView = map;
  return v;
}
- (instancetype)initWithFrame:(CGRect)frame {
  if ((self = [super initWithFrame:frame])) _button = button(self, CGRectMake(0, 0, 40, 40), @"3D", @"3D", @selector(_apxPitch));
  return self;
}
ON_MAP
- (CGSize)intrinsicContentSize { return CGSizeMake(40, 40); }
- (void)_apxPitch {
  MKMapCamera *c = _mapView.camera;
  c.pitch = c.pitch > 0 ? 0 : 45;  // UNDOCUMENTED: how far
  [_mapView setCamera:c animated:YES];
}
- (void)_apxMapMoved:(MKMapView *)map {
  NSString *title = map.camera.pitch > 0 ? @"2D" : @"3D";
  _button.enabled = map.pitchEnabled;
  if ([[_button titleForState:UIControlStateNormal] isEqual:title]) return;
  [_button setTitle:title forState:UIControlStateNormal];
  _button.accessibilityLabel = title;
}
@end
@implementation MKUserTrackingButton {
  UIButton *_button;
}
+ (instancetype)userTrackingButtonWithMapView:(MKMapView *)map {
  MKUserTrackingButton *v = [[self alloc] initWithFrame:CGRectMake(0, 0, 40, 40)];
  v.mapView = map;
  return v;
}
- (instancetype)initWithFrame:(CGRect)frame {
  if ((self = [super initWithFrame:frame])) {
    _button = button(self, CGRectMake(0, 0, 40, 40), nil, @"Tracking", @selector(_apxTrack));
    [self _apxMapMoved:nil];
  }
  return self;
}
ON_MAP
- (CGSize)intrinsicContentSize { return CGSizeMake(40, 40); }
- (void)_apxTrack {
  MKUserTrackingMode m = _mapView.userTrackingMode;
  [_mapView setUserTrackingMode:m == MKUserTrackingModeNone ? MKUserTrackingModeFollow : m == MKUserTrackingModeFollow ? MKUserTrackingModeFollowWithHeading : MKUserTrackingModeNone animated:YES];
}
- (void)_apxMapMoved:(MKMapView *)map {
  MKUserTrackingMode m = map.userTrackingMode;
  [_button setImage:[UIImage systemImageNamed:m == MKUserTrackingModeNone ? @"location" : m == MKUserTrackingModeFollow ? @"location.fill" : @"location.north.line.fill"] forState:UIControlStateNormal];
  _button.accessibilityValue = m == MKUserTrackingModeNone ? @"Off" : m == MKUserTrackingModeFollow ? @"On" : @"On, with heading";
}
@end
@implementation MKUserTrackingBarButtonItem {
  MKUserTrackingButton *_button;
}
- (instancetype)initWithMapView:(MKMapView *)map {
  MKUserTrackingButton *b = [MKUserTrackingButton userTrackingButtonWithMapView:map];
  if ((self = [super initWithCustomView:b])) _button = b, _mapView = map;
  return self;
}
- (void)setMapView:(MKMapView *)map { _mapView = map, _button.mapView = map; }
@end
