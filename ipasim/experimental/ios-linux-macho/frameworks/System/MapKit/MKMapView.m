// A map of latitudes and longitudes only. _sight says how it is looked at; the region that an app sets grows to the view's shape, as on iOS.
#import "MapKit_Private.h"

#define WORLD (MKMapSizeWorld.width)
#define ASK(name) [_delegate respondsToSelector:@selector(name)]

@interface MKMapView () <CLLocationManagerDelegate, UIGestureRecognizerDelegate>
- (void)_apxMapDrawGround:(CGSize)size;
@end
@interface ApxMapGround : UIView
@property (nonatomic, weak) MKMapView *map;
@end
@implementation ApxMapGround
- (void)drawRect:(CGRect)rect { [_map _apxMapDrawGround:self.bounds.size]; }
@end
// Between the ground and what an app adds to its map: the annotation views, one above the other by their priorities.
@interface ApxMapPins : UIView
@end
@implementation ApxMapPins
- (UIView *)hitTest:(CGPoint)p withEvent:(UIEvent *)event {
  UIView *hit = [super hitTest:p withEvent:event];
  return hit == self ? nil : hit;
}
@end

// Which of many rectangles meet another one, without comparing all with all.
@interface ApxRects : NSObject {
  NSMutableDictionary<NSNumber *, NSMutableArray<NSNumber *> *> *_cells;
  NSMutableData *_all;
}
@end
@implementation ApxRects
typedef struct { CGRect r; BOOL round; } ApxArea;
static BOOL meet(ApxArea a, ApxArea b) {
  if (!CGRectIntersectsRect(a.r, b.r)) return NO;
  if (!a.round || !b.round) return YES;
  double far = hypot(CGRectGetMidX(a.r) - CGRectGetMidX(b.r), CGRectGetMidY(a.r) - CGRectGetMidY(b.r));
  return far < (MAX(a.r.size.width, a.r.size.height) + MAX(b.r.size.width, b.r.size.height)) / 2;
}
- (instancetype)init {
  if ((self = [super init])) _cells = [NSMutableDictionary dictionary], _all = [NSMutableData data];
  return self;
}
static const double kCell = 128;  // points; a view that is larger than some cells stands in all of them
- (void)cellsOf:(CGRect)r do:(BOOL (^)(NSNumber *cell))each {
  if (!isfinite(CGRectGetMinX(r)) || !isfinite(CGRectGetMaxX(r)) || !isfinite(CGRectGetMinY(r)) || !isfinite(CGRectGetMaxY(r))) return;
  int64_t x0 = floor(CGRectGetMinX(r) / kCell), x1 = floor(CGRectGetMaxX(r) / kCell), y0 = floor(CGRectGetMinY(r) / kCell), y1 = floor(CGRectGetMaxY(r) / kCell);
  if (x1 - x0 > 16) x1 = x0 + 16;
  if (y1 - y0 > 16) y1 = y0 + 16;
  for (int64_t x = x0; x <= x1; x++)
    for (int64_t y = y0; y <= y1; y++)
      if (each(@(x * 4294967296 + y))) return;
}
- (NSUInteger)firstThatMeets:(ApxArea)a {
  __block NSUInteger found = NSNotFound;
  const ApxArea *all = _all.bytes;
  [self cellsOf:a.r do:^BOOL(NSNumber *cell) {
    for (NSNumber *i in self->_cells[cell])
      if (i.unsignedIntegerValue < found && meet(a, all[i.unsignedIntegerValue])) found = i.unsignedIntegerValue;
    return NO;
  }];
  return found;
}
- (void)add:(ApxArea)a {
  NSNumber *index = @(_all.length / sizeof a);
  [_all appendBytes:&a length:sizeof a];
  [self cellsOf:a.r do:^BOOL(NSNumber *cell) {
    if (!self->_cells[cell]) self->_cells[cell] = [NSMutableArray array];
    [self->_cells[cell] addObject:index];
    return NO;
  }];
}
@end

@implementation MKMapView {
  ApxMapGround *_ground;
  ApxMapPins *_pins;
  ApxSight _sight;
  BOOL _placed;               // _sight is for the view's size
  MKMapRect _wanted;          // asked for before there was a size
  MKMapCamera *_wantedCamera;  // or this
  CGFloat _pitch;
  NSMutableArray *_annotations, *_selected, *_overlays[2];  // the overlays by level
  NSMutableArray<MKClusterAnnotation *> *_clusters;
  NSMapTable *_views, *_renderers;  // by annotation and by overlay, compared by pointer
  NSMapTable *_clusterOf;           // by member
  BOOL _crowdChanged, _gathering;
  double _gatheredScale, _gatheredHeading;
  NSMutableDictionary<NSString *, NSMutableArray *> *_unused;
  NSMutableDictionary<NSString *, Class> *_classes;
  CLLocationManager *_manager;
  NSHashTable<UIView *> *_controls;
  NSMutableDictionary<NSString *, UIView *> *_own;  // the controls that an app only switches on
  NSHashTable<UIGestureRecognizer *> *_fingers;     // gestures under way that the delegate knows of
  MKAnnotationView *_dragged;
  CGPoint _dragGap;
}
@synthesize userLocation = _userLocation, preferredConfiguration = _preferredConfiguration;
- (instancetype)initWithFrame:(CGRect)frame {
  if ((self = [super initWithFrame:frame])) [self _apxMapStart];
  return self;
}
- (instancetype)initWithCoder:(NSCoder *)coder {
  if ((self = [super initWithCoder:coder])) [self _apxMapStart];
  return self;
}
- (void)_apxMapStart {
  apx_gap("MKMapView draws no map (a grid of coordinates with the app's annotations and overlays)");
  self.clipsToBounds = YES;
  _annotations = [NSMutableArray array];
  _selected = [NSMutableArray array];
  _clusters = [NSMutableArray array];
  _overlays[0] = [NSMutableArray array];
  _overlays[1] = [NSMutableArray array];
  NSPointerFunctionsOptions identity = NSPointerFunctionsStrongMemory | NSPointerFunctionsObjectPointerPersonality;
  _views = [NSMapTable mapTableWithKeyOptions:identity valueOptions:NSPointerFunctionsStrongMemory];
  _renderers = [NSMapTable mapTableWithKeyOptions:identity valueOptions:NSPointerFunctionsStrongMemory];
  _clusterOf = [NSMapTable mapTableWithKeyOptions:identity valueOptions:NSPointerFunctionsStrongMemory];
  _unused = [NSMutableDictionary dictionary];
  _classes = [@{MKMapViewDefaultAnnotationViewReuseIdentifier : MKMarkerAnnotationView.class, MKMapViewDefaultClusterAnnotationViewReuseIdentifier : MKMarkerAnnotationView.class} mutableCopy];
  _userLocation = [MKUserLocation new];
  _controls = [NSHashTable weakObjectsHashTable];
  _own = [NSMutableDictionary dictionary];
  _fingers = [NSHashTable weakObjectsHashTable];
  _preferredConfiguration = [MKStandardMapConfiguration new];
  _cameraZoomRange = [[MKMapCameraZoomRange alloc] initWithMinCenterCoordinateDistance:MKMapCameraZoomDefault];
  _zoomEnabled = _scrollEnabled = _rotateEnabled = _pitchEnabled = _showsCompass = _showsBuildings = YES;
  _wanted = apx_rect_of_region(MKCoordinateRegionMake(CLLocationCoordinate2DMake(37.13, -95.79), MKCoordinateSpanMake(60, 60)));
  _ground = [[ApxMapGround alloc] initWithFrame:self.bounds];
  _ground.map = self;
  _ground.contentMode = UIViewContentModeRedraw;
  _pins = [[ApxMapPins alloc] initWithFrame:self.bounds];
  [self addSubview:_ground];
  [self addSubview:_pins];
  UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(_apxMapPan:)];
  UIPinchGestureRecognizer *pinch = [[UIPinchGestureRecognizer alloc] initWithTarget:self action:@selector(_apxMapPinch:)];
  UIRotationGestureRecognizer *turn = [[UIRotationGestureRecognizer alloc] initWithTarget:self action:@selector(_apxMapTurn:)];
  UILongPressGestureRecognizer *lift = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(_apxMapLift:)];
  UITapGestureRecognizer *twice = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(_apxMapZoomIn:)];
  twice.numberOfTapsRequired = 2;
  UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(_apxMapTap:)];
  for (UIGestureRecognizer *g in @[ pan, pinch, turn, lift, twice, tap ]) {
    g.delegate = self;
    g.name = @"map";
    if (g != twice && g != tap) g.cancelsTouchesInView = YES;
    [self addGestureRecognizer:g];
  }
  [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(_apxMapSaid) name:ApxMapSaid object:nil];
}
- (void)_apxMapSaid { [_ground setNeedsDisplay]; }
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)g shouldReceiveTouch:(UITouch *)touch {
  if ([g isKindOfClass:UILongPressGestureRecognizer.class]) return [self _apxMapDraggable:[touch locationInView:self]] != nil;
  return ![touch.view isKindOfClass:[UIControl class]];
}
// Two fingers move, zoom and turn it at once.
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)a shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer *)b {
  if (a.view != b.view || ![b.name isEqual:@"map"]) return NO;
  for (UIGestureRecognizer *g in @[ a, b ])
    if ([g isKindOfClass:UITapGestureRecognizer.class] || [g isKindOfClass:UILongPressGestureRecognizer.class]) return NO;
  return YES;
}
- (void)layoutSubviews {
  [super layoutSubviews];
  CGSize size = self.bounds.size;
  if (size.width <= 0 || size.height <= 0) return;
  [self _apxMapPlaceOwn];
  if (_placed && CGSizeEqualToSize(size, _sight.size)) {
    if (_crowdChanged) [self _apxMapPlaceViews];
    return;
  }
  BOOL first = !_placed;
  _ground.frame = _pins.frame = self.bounds;
  if (first && _wantedCamera) {
    _sight = apx_sight_fit(_wanted, size, UIEdgeInsetsZero);  // for what the camera does not say
    [self _apxMapLook:_wantedCamera];
  } else {
    double heading = _sight.heading;
    // What was seen stays seen.
    _sight = first ? apx_sight_fit(_wanted, size, UIEdgeInsetsZero)
                   : (ApxSight){_sight.middle, _sight.scale * MAX(_sight.size.width / size.width, _sight.size.height / size.height), heading, size};
  }
  _placed = YES;
  _wantedCamera = nil;
  [self _apxMapClamp];
  [self _apxMapMoved];
  if (ASK(mapView:regionDidChangeAnimated:)) [_delegate mapView:self regionDidChangeAnimated:NO];
  if (!first) return;
  // There is nothing to wait for, but apps wait for it. The delegate may come after the view.
  __weak MKMapView *weak = self;
  ApxOnMain(^{ [weak _apxMapLoaded]; });
}
- (void)_apxMapLoaded {
  if (ASK(mapViewWillStartLoadingMap:)) [_delegate mapViewWillStartLoadingMap:self];
  if (ASK(mapViewWillStartRenderingMap:)) [_delegate mapViewWillStartRenderingMap:self];
  if (ASK(mapViewDidFinishLoadingMap:)) [_delegate mapViewDidFinishLoadingMap:self];
  if (ASK(mapViewDidFinishRenderingMap:fullyRendered:)) [_delegate mapViewDidFinishRenderingMap:self fullyRendered:YES];
}

// ---- The region ----
- (ApxSight)_apxSight { return _sight; }
- (void)_apxMapClamp {
  double least = 0.5, most = WORLD / _sight.size.width, latitude = MKCoordinateForMapPoint(_sight.middle).latitude;
  double near = _cameraZoomRange.minCenterCoordinateDistance, far = _cameraZoomRange.maxCenterCoordinateDistance;
  if (near >= 0) least = MAX(least, apx_scale_of_distance(near, latitude, _sight.size.height));
  if (far >= 0) most = MIN(most, apx_scale_of_distance(far, latitude, _sight.size.height));
  _sight.scale = MAX(least, MIN(MAX(least, most), _sight.scale));
  if (_cameraBoundary) {
    MKMapRect b = _cameraBoundary.mapRect;
    MKMapPoint m = _sight.middle;
    m.x += WORLD * round((apx_middle(b).x - m.x) / WORLD);
    _sight.middle = (MKMapPoint){MIN(MKMapRectGetMaxX(b), MAX(b.origin.x, m.x)), MIN(MKMapRectGetMaxY(b), MAX(b.origin.y, m.y))};
  }
  double high = apx_sight_rect(_sight).size.height;
  _sight.middle.y = high >= WORLD ? WORLD / 2 : MIN(WORLD - high / 2, MAX(high / 2, _sight.middle.y));
  double x = _sight.middle.x;
  if (x < 0 || x > WORLD) _sight.middle.x -= floor(x / WORLD) * WORLD;
}
- (void)_apxMapChange:(BOOL)animated by:(void (^)(void))change {
  if (ASK(mapView:regionWillChangeAnimated:)) [_delegate mapView:self regionWillChangeAnimated:animated];
  ApxSight old = _sight;
  change();
  if (!apx_sight_ok(_sight)) _sight = old;
  [self _apxMapClamp];
  [self _apxMapMoved];
  void (^done)(void) = ^{
    id<MKMapViewDelegate> d = self.delegate;
    if ([d respondsToSelector:@selector(mapView:regionDidChangeAnimated:)]) [d mapView:self regionDidChangeAnimated:animated];
  };
  if (animated) ApxAfter(0.3, done);
  else done();
}
- (void)setVisibleMapRect:(MKMapRect)r { [self setVisibleMapRect:r edgePadding:UIEdgeInsetsZero animated:NO]; }
- (void)setVisibleMapRect:(MKMapRect)r animated:(BOOL)animated { [self setVisibleMapRect:r edgePadding:UIEdgeInsetsZero animated:animated]; }
- (void)setVisibleMapRect:(MKMapRect)r edgePadding:(UIEdgeInsets)insets animated:(BOOL)animated {
  if (!apx_sight_ok(apx_sight_fit(r, CGSizeMake(100, 100), insets))) return;
  if (!_placed) _wanted = r, _wantedCamera = nil;
  else [self _apxMapChange:animated by:^{ self->_sight = apx_sight_fit(r, self->_sight.size, insets); }];
}
- (MKMapRect)visibleMapRect {
  if (!_placed && _wantedCamera) [self layoutIfNeeded];
  return _placed ? apx_sight_rect(_sight) : _wanted;
}
- (MKMapRect)mapRectThatFits:(MKMapRect)r { return [self mapRectThatFits:r edgePadding:UIEdgeInsetsZero]; }
- (MKMapRect)mapRectThatFits:(MKMapRect)r edgePadding:(UIEdgeInsets)insets {
  if (!_placed || MKMapRectIsNull(r)) return r;
  ApxSight old = _sight;
  _sight = apx_sight_fit(r, old.size, insets);
  if (!apx_sight_ok(_sight)) _sight = old;
  [self _apxMapClamp];
  r = apx_sight_rect(_sight);
  _sight = old;
  return r;
}
- (void)setRegion:(MKCoordinateRegion)region { [self setRegion:region animated:NO]; }
- (void)setRegion:(MKCoordinateRegion)region animated:(BOOL)animated {
  MKCoordinateSpan s = region.span;
  if (!CLLocationCoordinate2DIsValid(region.center) || !(s.latitudeDelta >= 0) || !(s.longitudeDelta >= 0) || s.latitudeDelta > 180 || s.longitudeDelta > 360)
    [NSException raise:NSInvalidArgumentException
                format:@"Invalid Region <center:%+.8f, %+.8f span:%+.8f, %+.8f>", region.center.latitude, region.center.longitude, s.latitudeDelta, s.longitudeDelta];
  [self setVisibleMapRect:apx_rect_of_region(region) animated:animated];
}
- (MKCoordinateRegion)region { return MKCoordinateRegionForMapRect([self visibleMapRect]); }
- (MKCoordinateRegion)regionThatFits:(MKCoordinateRegion)region { return _placed ? MKCoordinateRegionForMapRect([self mapRectThatFits:apx_rect_of_region(region)]) : region; }
- (void)setCenterCoordinate:(CLLocationCoordinate2D)c { [self setCenterCoordinate:c animated:NO]; }
- (void)setCenterCoordinate:(CLLocationCoordinate2D)c animated:(BOOL)animated {
  if (!CLLocationCoordinate2DIsValid(c)) return;
  MKMapPoint p = MKMapPointForCoordinate(c);
  if (_placed) return [self _apxMapChange:animated by:^{ self->_sight.middle = p; }];
  if (_wantedCamera) _wantedCamera.centerCoordinate = c;
  _wanted.origin = (MKMapPoint){p.x - _wanted.size.width / 2, p.y - _wanted.size.height / 2};
}
- (CLLocationCoordinate2D)centerCoordinate {
  if (!_placed && _wantedCamera) return _wantedCamera.centerCoordinate;
  return MKCoordinateForMapPoint(_placed ? _sight.middle : apx_middle(_wanted));
}

// ---- The camera ----
- (MKMapCamera *)camera {
  if (!_placed && _wantedCamera) return [_wantedCamera copy];
  ApxSight s = _placed ? _sight : apx_sight_fit(_wanted, CGSizeMake(320, 480), UIEdgeInsetsZero);
  return [MKMapCamera cameraLookingAtCenterCoordinate:MKCoordinateForMapPoint(s.middle) fromDistance:apx_sight_distance(s) pitch:_pitch heading:s.heading];
}
- (void)setCamera:(MKMapCamera *)camera { [self setCamera:camera animated:NO]; }
- (void)_apxMapLook:(MKMapCamera *)c {
  if (CLLocationCoordinate2DIsValid(c.centerCoordinate)) _sight.middle = MKMapPointForCoordinate(c.centerCoordinate);
  double scale = apx_scale_of_distance(c.centerCoordinateDistance, MKCoordinateForMapPoint(_sight.middle).latitude, _sight.size.height);
  if (scale > 0) _sight.scale = MIN(scale, WORLD);
  _sight.heading = c.heading;
  _pitch = c.pitch;
  if (_pitch > 0) apx_gap("MKMapView: a camera that is pitched (the map stays flat)");
}
- (void)setCamera:(MKMapCamera *)camera animated:(BOOL)animated {
  if (!camera) return;
  camera = [camera copy];
  if (!_placed) _wantedCamera = camera;
  else [self _apxMapChange:animated by:^{ [self _apxMapLook:camera]; }];
}
- (void)setCameraBoundary:(MKMapCameraBoundary *)b { [self setCameraBoundary:b animated:NO]; }
- (void)setCameraBoundary:(MKMapCameraBoundary *)b animated:(BOOL)animated {
  _cameraBoundary = [b copy];
  [self _apxMapLimit:animated];
}
- (void)setCameraZoomRange:(MKMapCameraZoomRange *)range { [self setCameraZoomRange:range animated:NO]; }
- (void)setCameraZoomRange:(MKMapCameraZoomRange *)range animated:(BOOL)animated {
  _cameraZoomRange = [range copy] ?: [[MKMapCameraZoomRange alloc] initWithMinCenterCoordinateDistance:MKMapCameraZoomDefault];
  [self _apxMapLimit:animated];
}
- (void)_apxMapLimit:(BOOL)animated {
  if (!_placed) return;
  ApxSight old = _sight;
  [self _apxMapClamp];
  ApxSight now = _sight;
  _sight = old;
  if (memcmp(&old, &now, sizeof old)) [self _apxMapChange:animated by:^{ self->_sight = now; }];
}

// ---- Places in the view ----
- (CGPoint)convertCoordinate:(CLLocationCoordinate2D)c toPointToView:(UIView *)view {
  [self layoutIfNeeded];
  CGPoint p = apx_sight_place(_sight, MKMapPointForCoordinate(c));
  return [self convertPoint:p toView:view];  // nil: the window
}
- (CLLocationCoordinate2D)convertPoint:(CGPoint)p toCoordinateFromView:(UIView *)view {
  [self layoutIfNeeded];
  p = [self convertPoint:p fromView:view];
  return MKCoordinateForMapPoint(apx_sight_point(_sight, p));
}
- (CGRect)convertRegion:(MKCoordinateRegion)region toRectToView:(UIView *)view {
  [self layoutIfNeeded];
  if (!_placed) return CGRectNull;
  MKMapRect r = apx_rect_of_region(region);
  double turn = apx_sight_turn(_sight, apx_middle(r).x);
  CGRect all = CGRectNull;
  for (int i = 0; i < 4; i++) {
    CGPoint v = apx_sight_spin(_sight, CGPointMake((r.origin.x + turn + (i & 1) * r.size.width - _sight.middle.x) / _sight.scale,
                                                   (r.origin.y + (i >> 1) * r.size.height - _sight.middle.y) / _sight.scale), NO);
    all = CGRectUnion(all, CGRectMake(v.x + _sight.size.width / 2, v.y + _sight.size.height / 2, 0, 0));
  }
  return [self convertRect:all toView:view];
}
- (MKCoordinateRegion)convertRect:(CGRect)rect toRegionFromView:(UIView *)view {
  [self layoutIfNeeded];
  rect = [self convertRect:rect fromView:view];
  MKMapRect all = MKMapRectNull;
  for (int i = 0; i < 4; i++)
    all = MKMapRectUnion(all, (MKMapRect){apx_sight_point(_sight, CGPointMake(rect.origin.x + (i & 1) * rect.size.width, rect.origin.y + (i >> 1) * rect.size.height)), {0, 0}});
  return MKCoordinateRegionForMapRect(all);
}

// ---- What it shows ----
- (void)setPreferredConfiguration:(MKMapConfiguration *)c {
  _preferredConfiguration = [c copy] ?: [MKStandardMapConfiguration new];
  c = _preferredConfiguration;
  BOOL standard = [c isKindOfClass:MKStandardMapConfiguration.class], hybrid = [c isKindOfClass:MKHybridMapConfiguration.class];
  _mapType = standard ? (((MKStandardMapConfiguration *)c).emphasisStyle == MKStandardMapEmphasisStyleMuted ? MKMapTypeMutedStandard : MKMapTypeStandard) : hybrid ? MKMapTypeHybrid : MKMapTypeSatellite;
  if (standard || hybrid) {  // both have these two
    _pointOfInterestFilter = ((MKStandardMapConfiguration *)c).pointOfInterestFilter;
    self.showsTraffic = ((MKStandardMapConfiguration *)c).showsTraffic;
  }
  [_ground setNeedsDisplay];
}
- (MKMapConfiguration *)preferredConfiguration { return [_preferredConfiguration copy]; }
- (void)_apxMapConfigure:(MKMapConfiguration *)c {
  if ([c respondsToSelector:@selector(setPointOfInterestFilter:)]) ((MKStandardMapConfiguration *)c).pointOfInterestFilter = _pointOfInterestFilter, ((MKStandardMapConfiguration *)c).showsTraffic = _showsTraffic;
  _preferredConfiguration = c;
  [_ground setNeedsDisplay];
}
- (void)setMapType:(MKMapType)type {
  _mapType = type;
  BOOL high = type == MKMapTypeSatelliteFlyover || type == MKMapTypeHybridFlyover;
  MKMapElevationStyle e = high ? MKMapElevationStyleRealistic : MKMapElevationStyleFlat;
  [self _apxMapConfigure:type == MKMapTypeSatellite || type == MKMapTypeSatelliteFlyover ? [[MKImageryMapConfiguration alloc] initWithElevationStyle:e]
                         : type == MKMapTypeHybrid || type == MKMapTypeHybridFlyover     ? [[MKHybridMapConfiguration alloc] initWithElevationStyle:e]
                         : [[MKStandardMapConfiguration alloc] initWithEmphasisStyle:type == MKMapTypeMutedStandard ? MKStandardMapEmphasisStyleMuted : MKStandardMapEmphasisStyleDefault]];
}
- (void)setPointOfInterestFilter:(MKPointOfInterestFilter *)filter {
  _pointOfInterestFilter = [filter copy];
  [self _apxMapConfigure:_preferredConfiguration];
}
- (BOOL)showsPointsOfInterest { return ![_pointOfInterestFilter isEqual:MKPointOfInterestFilter.filterExcludingAllCategories]; }
- (void)setShowsPointsOfInterest:(BOOL)shows { self.pointOfInterestFilter = shows ? nil : MKPointOfInterestFilter.filterExcludingAllCategories; }
- (void)setShowsTraffic:(BOOL)shows {
  if (shows) apx_gap("MKMapView.showsTraffic (nobody tells of any)");
  _showsTraffic = shows;
  [self _apxMapConfigure:_preferredConfiguration];
}

// ---- Fingers ----
// allowed: what the app says now. It may say something else while a gesture is under way, which still has to end.
- (void)_apxMapFinger:(UIGestureRecognizer *)g allowed:(BOOL)allowed by:(void (^)(void))move {
  if (g.state == UIGestureRecognizerStateBegan && allowed) {
    BOOL first = !_fingers.allObjects.count;
    [_fingers addObject:g];
    if (first) {
      self.userTrackingMode = MKUserTrackingModeNone;
      if (ASK(mapView:regionWillChangeAnimated:)) [_delegate mapView:self regionWillChangeAnimated:NO];
    }
  }
  if (![_fingers containsObject:g]) return;
  if (allowed && g.state <= UIGestureRecognizerStateEnded) {
    ApxSight old = _sight;
    move();
    if (!apx_sight_ok(_sight)) _sight = old;
    [self _apxMapClamp];
    [self _apxMapMoved];
  }
  if (g.state < UIGestureRecognizerStateEnded) return;
  [_fingers removeObject:g];
  if (!_fingers.allObjects.count && ASK(mapView:regionDidChangeAnimated:)) [_delegate mapView:self regionDidChangeAnimated:NO];
}
// Changes the sight, and what was below p stays there.
- (void)_apxMapAbout:(CGPoint)p by:(void (^)(void))change {
  MKMapPoint a = apx_sight_point(_sight, p);
  change();
  [self _apxMapClampScale];
  MKMapPoint b = apx_sight_point(_sight, p);
  _sight.middle.x += a.x - b.x;
  _sight.middle.y += a.y - b.y;
}
- (void)_apxMapClampScale {
  MKMapPoint middle = _sight.middle;
  [self _apxMapClamp];
  _sight.middle = middle;
}
- (void)_apxMapPan:(UIPanGestureRecognizer *)g {
  CGPoint t = [g translationInView:self];
  [g setTranslation:CGPointZero inView:self];
  [self _apxMapFinger:g allowed:_scrollEnabled by:^{
    CGPoint v = apx_sight_spin(self->_sight, t, YES);
    self->_sight.middle.x -= v.x * self->_sight.scale;
    self->_sight.middle.y -= v.y * self->_sight.scale;
  }];
}
- (void)_apxMapPinch:(UIPinchGestureRecognizer *)g {
  CGFloat by = g.scale > 0 ? g.scale : 1;
  g.scale = 1;
  [self _apxMapFinger:g allowed:_zoomEnabled by:^{ [self _apxMapAbout:[g locationInView:self] by:^{ self->_sight.scale /= by; }]; }];
}
- (void)_apxMapTurn:(UIRotationGestureRecognizer *)g {
  double by = g.rotation * 180 / M_PI;
  g.rotation = 0;
  [self _apxMapFinger:g allowed:_rotateEnabled by:^{
    [self _apxMapAbout:[g locationInView:self] by:^{
      double h = self->_sight.heading - by;
      self->_sight.heading = isfinite(h) ? h - 360 * floor(h / 360) : 0;
    }];
  }];
}
- (void)_apxMapZoomIn:(UITapGestureRecognizer *)g {
  CGPoint p = [g locationInView:self];
  if (_zoomEnabled) [self _apxMapChange:YES by:^{ [self _apxMapAbout:p by:^{ self->_sight.scale /= 2; }]; }];
}
- (void)_apxZoom:(double)factor {
  if (_placed) [self _apxMapChange:YES by:^{ self->_sight.scale /= factor; }];
}
- (MKAnnotationView *)_apxMapViewAt:(CGPoint)p {
  MKAnnotationView *found = nil;
  for (id<MKAnnotation> a in _views) {
    MKAnnotationView *v = [_views objectForKey:a];
    if (v.hidden || !v.enabled || !CGRectContainsPoint(CGRectInset(v.frame, -8, -8), p)) continue;
    // The one on top, and of two that lie alike the one whose middle is nearer.
    double high = v.layer.zPosition - found.layer.zPosition;
    if (!found || high > 0 || (high == 0 && hypot(v.center.x - p.x, v.center.y - p.y) < hypot(found.center.x - p.x, found.center.y - p.y))) found = v;
  }
  return found;
}
- (void)_apxMapTap:(UITapGestureRecognizer *)g {
  CGPoint p = [g locationInView:self];
  for (id<MKAnnotation> a in _selected) {
    UIView *box = [self viewForAnnotation:a].apxCallout;
    if (box && CGRectContainsPoint([box convertRect:box.bounds toView:self], p)) return;
  }
  MKAnnotationView *v = [self _apxMapViewAt:p];
  if (v) return [self selectAnnotation:v.annotation animated:YES];
  MKMapItem *place = [self _apxMapPlaceAt:p];
  if (place) return [self selectAnnotation:[[MKMapFeatureAnnotation alloc] _initApxPlace:place] animated:YES];
  for (id<MKAnnotation> a in [_selected copy]) [self deselectAnnotation:a animated:YES];
}
// The nearest one of the map's own places that may be chosen.
- (MKMapItem *)_apxMapPlaceAt:(CGPoint)p {
  if (!_selectableMapFeatures || _preferredConfiguration.class == MKImageryMapConfiguration.class) return nil;
  MKMapItem *found = nil;
  double best = 22;
  for (MKMapItem *m in apx_map_places()) {
    MKMapFeatureOptions kind = m._apxKind == ApxPlacePOI ? MKMapFeatureOptionPointsOfInterest : m._apxKind == ApxPlaceTerritory ? MKMapFeatureOptionTerritories : MKMapFeatureOptionPhysicalFeatures;
    if (!(_selectableMapFeatures & kind) || !apx_map_shows(m, _pointOfInterestFilter)) continue;
    CGPoint at = apx_sight_place(_sight, MKMapPointForCoordinate(m.placemark.coordinate));
    double far = hypot(at.x - p.x, at.y - p.y);
    if (far < best) best = far, found = m;
  }
  return found;
}

// ---- Dragging ----
- (MKAnnotationView *)_apxMapDraggable:(CGPoint)p {
  MKAnnotationView *v = [self _apxMapViewAt:p];
  return v.draggable && [(id)v.annotation respondsToSelector:@selector(setCoordinate:)] ? v : nil;
}
- (void)_apxMapLift:(UILongPressGestureRecognizer *)g {
  CGPoint p = [g locationInView:self];
  if (g.state == UIGestureRecognizerStateBegan) {
    if (!(_dragged = [self _apxMapDraggable:p])) return;
    [self selectAnnotation:_dragged.annotation animated:YES];
    _dragGap = CGPointMake(_dragged.center.x - p.x, _dragged.center.y - p.y);
    [_dragged setDragState:MKAnnotationViewDragStateStarting animated:YES];
    return;
  }
  MKAnnotationView *v = _dragged;
  if (!v) return;
  CGPoint c = CGPointMake(p.x + _dragGap.x, p.y + _dragGap.y);
  if (g.state <= UIGestureRecognizerStateEnded) v.center = c;
  if (g.state < UIGestureRecognizerStateEnded) return;
  _dragged = nil;
  BOOL put = g.state == UIGestureRecognizerStateEnded;
  if (put) v.annotation.coordinate = MKCoordinateForMapPoint(apx_sight_point(_sight, CGPointMake(c.x - v.centerOffset.x, c.y - v.centerOffset.y)));
  [v setDragState:put ? MKAnnotationViewDragStateEnding : MKAnnotationViewDragStateCanceling animated:YES];
  [self _apxMapPlaceViews];
}
- (void)_apxView:(MKAnnotationView *)v dragged:(MKAnnotationViewDragState)now from:(MKAnnotationViewDragState)old {
  if (ASK(mapView:annotationView:didChangeDragState:fromOldState:)) [_delegate mapView:self annotationView:v didChangeDragState:now fromOldState:old];
}

// ---- Annotations ----
- (NSArray *)annotations { return [_annotations copy]; }
- (NSSet *)annotationsInMapRect:(MKMapRect)r {
  NSMutableSet *all = [NSMutableSet set];
  double middle = apx_middle(r).x;
  for (id<MKAnnotation> a in _annotations) {
    if (!CLLocationCoordinate2DIsValid(a.coordinate)) continue;
    MKMapPoint p = MKMapPointForCoordinate(a.coordinate);
    p.x += WORLD * round((middle - p.x) / WORLD);
    if (MKMapRectContainsPoint(r, p)) [all addObject:a];
  }
  return all;
}
- (CGRect)annotationVisibleRect { return self.bounds; }
- (void)addAnnotation:(id<MKAnnotation>)a { [self addAnnotations:@[ a ]]; }
// The view that the app, or the map, has for one. It is added, but not placed yet.
- (MKAnnotationView *)_apxMapMakeView:(id<MKAnnotation>)a {
  MKAnnotationView *v = nil;
  if (ASK(mapView:viewForAnnotation:)) v = [_delegate mapView:self viewForAnnotation:a];
  if (!v && a == (id)_userLocation) v = [[MKUserLocationView alloc] initWithAnnotation:a reuseIdentifier:nil];
  BOOL cluster = [(id)a isKindOfClass:MKClusterAnnotation.class];
  if (!v) v = [self dequeueReusableAnnotationViewWithIdentifier:cluster ? MKMapViewDefaultClusterAnnotationViewReuseIdentifier : MKMapViewDefaultAnnotationViewReuseIdentifier forAnnotation:a];
  v.annotation = a;
  v._apxMap = self;
  [v prepareForDisplay];
  v.hidden = YES;
  [_views setObject:v forKey:a];
  [_pins addSubview:v];
  return v;
}
- (void)_apxMapDropView:(id<MKAnnotation>)a {
  MKAnnotationView *v = [_views objectForKey:a];
  if (!v) return;
  if (v == _dragged) _dragged = nil;
  v._apxMap = nil;
  [_views removeObjectForKey:a];
  [v removeFromSuperview];
  [v prepareForReuse];
  if (!v.reuseIdentifier) return;
  if (!_unused[v.reuseIdentifier]) _unused[v.reuseIdentifier] = [NSMutableArray array];
  [_unused[v.reuseIdentifier] addObject:v];
}
- (void)addAnnotations:(NSArray *)more {
  NSMutableArray *views = [NSMutableArray array];
  for (id<MKAnnotation> a in [more copy]) {  // the delegate may change the app's own list
    if ([_views objectForKey:a]) continue;
    [_annotations addObject:a];
    [views addObject:[self _apxMapMakeView:a]];
    if ([(id)a respondsToSelector:@selector(setCoordinate:)]) [(NSObject *)a addObserver:self forKeyPath:@"coordinate" options:0 context:(void *)&MKMapSizeWorld];
  }
  _crowdChanged = YES;
  [self _apxMapPlaceViews];
  if (views.count && ASK(mapView:didAddAnnotationViews:)) [_delegate mapView:self didAddAnnotationViews:views];
}
- (void)observeValueForKeyPath:(NSString *)path ofObject:(id)object change:(NSDictionary *)change context:(void *)context {
  if (context != (void *)&MKMapSizeWorld) return [super observeValueForKeyPath:path ofObject:object change:change context:context];
  __weak MKMapView *weak = self;
  ApxOnMain(^{ [weak _apxViewsChanged]; });
}
- (void)_apxMapDrop:(id<MKAnnotation>)a {
  if ([(id)a respondsToSelector:@selector(setCoordinate:)]) [(NSObject *)a removeObserver:self forKeyPath:@"coordinate" context:(void *)&MKMapSizeWorld];
}
- (void)dealloc {
  for (id<MKAnnotation> a in _annotations) [self _apxMapDrop:a];
}
- (void)removeAnnotation:(id<MKAnnotation>)a { [self removeAnnotations:@[ a ]]; }
- (void)removeAnnotations:(NSArray *)gone {
  for (id<MKAnnotation> a in [gone copy]) {
    if (![_views objectForKey:a] || [_annotations indexOfObjectIdenticalTo:a] == NSNotFound) continue;
    [self _apxMapDrop:a];
    [_annotations removeObjectIdenticalTo:a];
    [_selected removeObjectIdenticalTo:a];
    [self _apxMapDropView:a];
  }
  [self _apxViewsChanged];
}
- (MKAnnotationView *)viewForAnnotation:(id<MKAnnotation>)a { return a ? [_views objectForKey:a] : nil; }
- (void)registerClass:(Class)type forAnnotationViewWithReuseIdentifier:(NSString *)identifier {
  if (type) _classes[identifier] = type;
  else [_classes removeObjectForKey:identifier];
}
- (MKAnnotationView *)dequeueReusableAnnotationViewWithIdentifier:(NSString *)identifier {
  MKAnnotationView *v = [_unused[identifier] lastObject];
  if (v) [_unused[identifier] removeLastObject];
  return v;
}
- (MKAnnotationView *)dequeueReusableAnnotationViewWithIdentifier:(NSString *)identifier
                                                    forAnnotation:(id<MKAnnotation>)a {
  MKAnnotationView *v = [self dequeueReusableAnnotationViewWithIdentifier:identifier];
  Class type = _classes[identifier];
  if (!v && !type)
    [NSException
         raise:NSInvalidArgumentException
        format:@"unable to dequeue an annotation view with identifier %@ - must register a class for the identifier",
               identifier];
  if (!v) v = [[type alloc] initWithAnnotation:a reuseIdentifier:identifier];
  v.annotation = a;
  return v;
}
// Priorities, clusters or places have changed: what gives way to what is found out at the next layout.
- (void)_apxViewsChanged {
  _crowdChanged = YES;
  [self setNeedsLayout];
}
static ApxArea area_of(MKAnnotationView *v, CGPoint p) {
  CGSize s = v.bounds.size;
  return (ApxArea){CGRectMake(p.x + v.centerOffset.x - s.width / 2, p.y + v.centerOffset.y - s.height / 2, MAX(1, s.width), MAX(1, s.height)),
                   v.collisionMode == MKAnnotationViewCollisionModeCircle};
}
// Views with the same identifier that would meet become one cluster. The whole world counts, not the part that is seen, so that a cluster stays the
// same while the map is moved. UNDOCUMENTED: how the members are chosen: each joins the first one that it meets.
- (void)_apxMapGather {
  if (_gathering || !_placed || (!_crowdChanged && _gatheredScale == _sight.scale && _gatheredHeading == _sight.heading)) return;
  _gathering = YES;
  _crowdChanged = NO;
  _gatheredScale = _sight.scale, _gatheredHeading = _sight.heading;
  NSMutableDictionary<NSString *, NSMutableArray<NSMutableArray *> *> *groups = [NSMutableDictionary dictionary];
  NSMutableDictionary<NSString *, ApxRects *> *areas = [NSMutableDictionary dictionary];
  for (id<MKAnnotation> a in [_annotations copy]) {
    MKAnnotationView *v = [_views objectForKey:a];
    NSString *name = v.clusteringIdentifier;
    if (!name || v.selected || v == _dragged || !CLLocationCoordinate2DIsValid(a.coordinate)) continue;
    MKMapPoint p = MKMapPointForCoordinate(a.coordinate);
    ApxArea (^area)(int) = ^(int world) { return area_of(v, apx_sight_spin(self->_sight, CGPointMake((p.x + world * WORLD) / self->_sight.scale, p.y / self->_sight.scale), NO)); };
    if (!groups[name]) groups[name] = [NSMutableArray array], areas[name] = [ApxRects new];
    NSUInteger at = [areas[name] firstThatMeets:area(0)];
    if (fabs(p.x - WORLD / 2) > WORLD / 2 - 1000 * _sight.scale)  // near 180 degrees also those on its other side
      at = MIN(at, MIN([areas[name] firstThatMeets:area(-1)], [areas[name] firstThatMeets:area(1)]));
    if (at != NSNotFound) {
      [groups[name][at] addObject:a];
    } else {
      [groups[name] addObject:[NSMutableArray arrayWithObject:a]];
      [areas[name] add:area(0)];
    }
  }
  NSMutableArray<MKClusterAnnotation *> *clusters = [NSMutableArray array], *old = [_clusters mutableCopy];
  NSMapTable *byFirst = [NSMapTable strongToStrongObjectsMapTable];
  for (MKClusterAnnotation *c in old) if (c.memberAnnotations.count) [byFirst setObject:c forKey:[NSValue valueWithNonretainedObject:c.memberAnnotations[0]]];
  NSMutableArray<MKAnnotationView *> *fresh = [NSMutableArray array];
  [_clusterOf removeAllObjects];
  for (NSString *name in groups)
    for (NSArray *members in groups[name]) {
      if (members.count < 2) continue;
      MKClusterAnnotation *c = [byFirst objectForKey:[NSValue valueWithNonretainedObject:members[0]]];
      BOOL same = c.memberAnnotations.count == members.count;
      for (NSUInteger i = 0; same && i < members.count; i++) same = c.memberAnnotations[i] == members[i];
      if (same) {
        [old removeObjectIdenticalTo:c];
        [c _apxRecenter];
      } else {
        c = ASK(mapView:clusterAnnotationForMemberAnnotations:) ? [_delegate mapView:self clusterAnnotationForMemberAnnotations:members] : nil;
        if (!c || [_views objectForKey:c]) c = [[MKClusterAnnotation alloc] initWithMemberAnnotations:members];
        [fresh addObject:[self _apxMapMakeView:c]];
      }
      [clusters addObject:c];
      MKAnnotationView *v = [_views objectForKey:c];
      for (id a in members) [_clusterOf setObject:c forKey:a], ((MKAnnotationView *)[_views objectForKey:a]).clusterAnnotationView = v;
    }
  for (id<MKAnnotation> a in [_annotations copy]) if (![_clusterOf objectForKey:a]) ((MKAnnotationView *)[_views objectForKey:a]).clusterAnnotationView = nil;
  for (MKClusterAnnotation *c in old) {
    [self deselectAnnotation:c animated:NO];
    [self _apxMapDropView:c];
  }
  _clusters = clusters;
  _gathering = NO;
  if (fresh.count && ASK(mapView:didAddAnnotationViews:)) [_delegate mapView:self didAddAnnotationViews:fresh];
}
- (void)_apxMapPlaceViews {
  if (!_placed || _gathering) return;
  [self _apxMapGather];
  if (_crowdChanged) {  // the delegate has added or removed some meanwhile
    __weak MKMapView *weak = self;
    ApxOnMain(^{ [weak setNeedsLayout]; });
  }
  CGRect near = CGRectInset(self.bounds, -100, -100);
  NSMutableArray<MKAnnotationView *> *seen = [NSMutableArray array];
  BOOL yields = NO;
  for (id<MKAnnotation> a in _views.keyEnumerator.allObjects) {
    MKAnnotationView *v = [_views objectForKey:a];
    if (v == _dragged) continue;
    CLLocationCoordinate2D c = a.coordinate;
    CGPoint p = CLLocationCoordinate2DIsValid(c) ? apx_sight_place(_sight, MKMapPointForCoordinate(c)) : CGPointMake(-1e6, 0);
    BOOL in = CGRectContainsPoint(near, p) && ![_clusterOf objectForKey:a];
    v.hidden = !in;
    if (!in) continue;
    v.center = CGPointMake(p.x + v.centerOffset.x, p.y + v.centerOffset.y);
    [seen addObject:v];
    if (v.displayPriority < MKFeatureDisplayPriorityRequired) yields = YES;
  }
  if (!yields) return;
  // The ones that matter more stay; of equal ones the one farther up, so that it does not depend on the order in which they were added.
  [seen sortWithOptions:NSSortStable usingComparator:^(MKAnnotationView *a, MKAnnotationView *b) {
    float x = a.selected ? 2000 : a.displayPriority, y = b.selected ? 2000 : b.displayPriority;
    if (x != y) return x > y ? NSOrderedAscending : NSOrderedDescending;
    if (a.center.y != b.center.y) return a.center.y < b.center.y ? NSOrderedAscending : NSOrderedDescending;
    return a.center.x < b.center.x ? NSOrderedAscending : a.center.x > b.center.x ? NSOrderedDescending : NSOrderedSame;
  }];
  ApxRects *taken = [ApxRects new];
  for (MKAnnotationView *v in seen) {
    ApxArea area = {v.frame, v.collisionMode == MKAnnotationViewCollisionModeCircle};
    BOOL free = v.collisionMode == MKAnnotationViewCollisionModeNone;
    v.hidden = !free && !v.selected && v.displayPriority < MKFeatureDisplayPriorityRequired && [taken firstThatMeets:area] != NSNotFound;
    if (!free && !v.hidden) [taken add:area];
  }
}
- (void)_apxMapMoved {
  if (!_placed) return;
  [self _apxMapPlaceViews];
  [_ground setNeedsDisplay];
  for (UIView *c in _controls.allObjects) [c _apxMapMoved:self];
  if (ASK(mapViewDidChangeVisibleRegion:)) [_delegate mapViewDidChangeVisibleRegion:self];
}

// ---- Selection and callouts ----
- (NSArray *)selectedAnnotations { return [_selected copy]; }
- (void)setSelectedAnnotations:(NSArray *)annotations {
  for (id<MKAnnotation> a in [_selected copy]) [self deselectAnnotation:a animated:NO];
  if (annotations.count) [self selectAnnotation:annotations.firstObject animated:NO];
}
- (void)selectAnnotation:(id<MKAnnotation>)a animated:(BOOL)animated {
  if (!a || [_selected indexOfObjectIdenticalTo:a] != NSNotFound) return;
  MKAnnotationView *v = [self viewForAnnotation:a];
  if (!v && [(id)a isKindOfClass:MKMapFeatureAnnotation.class]) v = [self _apxMapMakeView:a];  // it has a view as long as it is chosen
  if (!v) return;
  for (id<MKAnnotation> old in [_selected copy]) [self deselectAnnotation:old animated:animated];
  if ([_selected indexOfObjectIdenticalTo:a] != NSNotFound || [_views objectForKey:a] != v) return;  // the delegate did something else about it
  [_selected addObject:a];
  [v setSelected:YES animated:animated];
  [_pins bringSubviewToFront:v];
  [self _apxViewsChanged];
  [self _apxMapPlaceViews];
  MKSelectionAccessory *more = ASK(mapView:selectionAccessoryForAnnotation:) ? [_delegate mapView:self selectionAccessoryForAnnotation:a] : nil;
  if (more) [self _apxMapShow:more of:v];
  else if (v.canShowCallout && [(id)a respondsToSelector:@selector(title)] && a.title.length) [self _apxMapOpenCallout:v place:nil];
  if (ASK(mapView:didSelectAnnotationView:)) [_delegate mapView:self didSelectAnnotationView:v];
  if (ASK(mapView:didSelectAnnotation:)) [_delegate mapView:self didSelectAnnotation:a];
}
- (void)deselectAnnotation:(id<MKAnnotation>)a animated:(BOOL)animated {
  if (!a || [_selected indexOfObjectIdenticalTo:a] == NSNotFound) return;
  MKAnnotationView *v = [self viewForAnnotation:a];
  [_selected removeObjectIdenticalTo:a];
  [v setSelected:NO animated:animated];
  [v.apxCallout removeFromSuperview];
  v.apxCallout = nil;
  if ([(id)a isKindOfClass:MKMapFeatureAnnotation.class] && [_annotations indexOfObjectIdenticalTo:a] == NSNotFound) [self _apxMapDropView:a];
  if (!_gathering) [self _apxViewsChanged];
  if (ASK(mapView:didDeselectAnnotationView:)) [_delegate mapView:self didDeselectAnnotationView:v];
  if (ASK(mapView:didDeselectAnnotation:)) [_delegate mapView:self didDeselectAnnotation:a];
}
// UNDOCUMENTED: that "automatic" is a callout.
- (void)_apxMapShow:(MKSelectionAccessory *)more of:(MKAnnotationView *)v {
  id a = v.annotation;
  MKMapItem *place = [a isKindOfClass:MKMapItemAnnotation.class] ? [a mapItem] : [a isKindOfClass:MKMapFeatureAnnotation.class] ? [a _apxPlace] : nil;
  if (!place) return;
  if (more._apxWay == ApxDetailMaps) {
    [place openInMapsWithLaunchOptions:nil];
  } else if (more._apxWay == ApxDetailSheet) {
    MKMapItemDetailViewController *detail = [[MKMapItemDetailViewController alloc] initWithMapItem:place];
    detail.modalPresentationStyle = UIModalPresentationPageSheet;
    detail.sheetPresentationController.detents = @[ UISheetPresentationControllerDetent.mediumDetent, UISheetPresentationControllerDetent.largeDetent ];
    [more._apxFrom presentViewController:detail animated:YES completion:nil];
  } else {
    [self _apxMapOpenCallout:v place:apx_place_view(place, more._apxIsCompact)];
  }
}
// `place`: what is known of it, instead of the title and what the app put beside it.
- (void)_apxMapOpenCallout:(MKAnnotationView *)v place:(UIView *)place {
  id<MKAnnotation> a = v.annotation;
  UIStackView *text = [[UIStackView alloc] init];
  text.axis = UILayoutConstraintAxisVertical;
  UILabel *title = [UILabel new];
  title.text = a.title;
  title.font = [UIFont systemFontOfSize:15 weight:UIFontWeightSemibold];
  [text addArrangedSubview:place ?: title];
  if (place) {
  } else if (v.detailCalloutAccessoryView) {
    [text addArrangedSubview:v.detailCalloutAccessoryView];
  } else if ([(id)a respondsToSelector:@selector(subtitle)] && a.subtitle.length) {
    UILabel *subtitle = [UILabel new];
    subtitle.text = a.subtitle;
    subtitle.font = [UIFont systemFontOfSize:12];
    subtitle.textColor = UIColor.secondaryLabelColor;
    [text addArrangedSubview:subtitle];
  }
  UIStackView *row = [[UIStackView alloc] init];
  row.alignment = UIStackViewAlignmentCenter;
  row.spacing = 8;
  for (UIView *one in [NSArray arrayWithObjects:text, v.rightCalloutAccessoryView, nil]) [row addArrangedSubview:one];
  if (v.leftCalloutAccessoryView) [row insertArrangedSubview:v.leftCalloutAccessoryView atIndex:0];
  for (UIView *one in
       [NSArray arrayWithObjects:v.leftCalloutAccessoryView ?: (id)row, v.rightCalloutAccessoryView, nil])
    if ([one isKindOfClass:[UIControl class]]) {
      [(UIControl *)one removeTarget:self action:@selector(_apxMapAccessory:)
                    forControlEvents:UIControlEventTouchUpInside];
      [(UIControl *)one addTarget:self action:@selector(_apxMapAccessory:) forControlEvents:UIControlEventTouchUpInside];
    }
  CGSize s = [row systemLayoutSizeFittingSize:UILayoutFittingCompressedSize];
  UIView *box =
      [[UIView alloc] initWithFrame:CGRectMake(0, 0, MIN(self.bounds.size.width - 20, s.width + 24), s.height + 16)];
  box.backgroundColor = UIColor.systemBackgroundColor;
  box.layer.cornerRadius = 10;
  box.layer.shadowOpacity = 0.25;
  box.layer.shadowRadius = 6;
  row.frame = CGRectInset(box.bounds, 12, 8);
  [box addSubview:row];
  v.apxCallout = box;
  [v addSubview:box];
  box.center =
      CGPointMake(v.bounds.size.width / 2 + v.calloutOffset.x, -box.bounds.size.height / 2 - 6 + v.calloutOffset.y);
}
- (void)_apxMapAccessory:(UIControl *)control {
  MKAnnotationView *v = [self viewForAnnotation:_selected.firstObject];
  if (v && [_delegate respondsToSelector:@selector(mapView:annotationView:calloutAccessoryControlTapped:)])
    [_delegate mapView:self annotationView:v calloutAccessoryControlTapped:control];
}
// The callout is outside of its annotation's view, and it may have a button.
- (UIView *)hitTest:(CGPoint)p withEvent:(UIEvent *)event {
  UIView *hit = [super hitTest:p withEvent:event];
  if (!hit) return nil;  // hidden, without interaction, or outside of the map
  MKAnnotationView *v = [self viewForAnnotation:_selected.firstObject];
  UIView *box = v.hidden ? nil : v.apxCallout;
  return (box ? [box hitTest:[box convertPoint:p fromView:self] withEvent:event] : nil) ?: hit;
}
- (void)showAnnotations:(NSArray *)annotations animated:(BOOL)animated {
  NSMutableArray *more = [NSMutableArray array];
  MKMapRect all = MKMapRectNull;
  for (id<MKAnnotation> a in annotations) {
    if (![_views objectForKey:a]) [more addObject:a];
    if (CLLocationCoordinate2DIsValid(a.coordinate)) all = MKMapRectUnion(all, (MKMapRect){MKMapPointForCoordinate(a.coordinate), {0, 0}});
  }
  [self addAnnotations:more];
  if (MKMapRectIsNull(all)) return;
  double least = 1000 * MKMapPointsPerMeterAtLatitude(MKCoordinateForMapPoint(apx_middle(all)).latitude);
  double dx = MAX(0, least - all.size.width) / 2 + all.size.width * 0.1, dy = MAX(0, least - all.size.height) / 2 + all.size.height * 0.1;
  [self setVisibleMapRect:MKMapRectInset(all, -dx, -dy) edgePadding:UIEdgeInsetsMake(40, 20, 20, 20) animated:animated];
}

// ---- Overlays ----
- (NSArray *)overlays { return [_overlays[0] arrayByAddingObjectsFromArray:_overlays[1]]; }
- (NSArray *)overlaysInLevel:(MKOverlayLevel)level { return [_overlays[level == MKOverlayLevelAboveLabels] copy]; }
// Asked again until there is one: an overlay may be there before the delegate is, or before its data.
- (MKOverlayRenderer *)_apxMapRenderer:(id<MKOverlay>)o {
  MKOverlayRenderer *r = [_renderers objectForKey:o];
  if (r || !ASK(mapView:rendererForOverlay:)) return r;
  if ((r = [_delegate mapView:self rendererForOverlay:o])) {
    r._apxGround = _ground;
    [_renderers setObject:r forKey:o];
    if (ASK(mapView:didAddOverlayRenderers:)) [_delegate mapView:self didAddOverlayRenderers:@[ r ]];
  }
  return r;
}
- (BOOL)_apxMapFind:(id<MKOverlay>)o level:(int *)level index:(NSUInteger *)index {
  for (*level = 0; *level < 2; ++*level)
    if ((*index = [_overlays[*level] indexOfObjectIdenticalTo:o]) != NSNotFound) return YES;
  return NO;
}
- (void)_apxMapPut:(NSArray *)more level:(MKOverlayLevel)level index:(NSUInteger)index {
  NSMutableArray *to = _overlays[level == MKOverlayLevelAboveLabels];
  int l;
  NSUInteger at;
  for (id<MKOverlay> o in [more copy]) {  // the delegate may change the app's own list
    if ([self _apxMapFind:o level:&l index:&at]) continue;
    [to insertObject:o atIndex:MIN(to.count, index)];
    if (index < NSNotFound) index++;
    [self _apxMapRenderer:o];
  }
  [_ground setNeedsDisplay];
}
// An overlay for which no level is given lies above the labels.
- (void)addOverlay:(id<MKOverlay>)o { [self _apxMapPut:@[ o ] level:MKOverlayLevelAboveLabels index:NSNotFound]; }
- (void)addOverlay:(id<MKOverlay>)o level:(MKOverlayLevel)level { [self _apxMapPut:@[ o ] level:level index:NSNotFound]; }
- (void)addOverlays:(NSArray *)more { [self _apxMapPut:more level:MKOverlayLevelAboveLabels index:NSNotFound]; }
- (void)addOverlays:(NSArray *)more level:(MKOverlayLevel)level { [self _apxMapPut:more level:level index:NSNotFound]; }
- (void)insertOverlay:(id<MKOverlay>)o atIndex:(NSUInteger)index { [self _apxMapPut:@[ o ] level:MKOverlayLevelAboveLabels index:index]; }
- (void)insertOverlay:(id<MKOverlay>)o atIndex:(NSUInteger)index level:(MKOverlayLevel)level { [self _apxMapPut:@[ o ] level:level index:index]; }
- (void)insertOverlay:(id<MKOverlay>)o aboveOverlay:(id<MKOverlay>)other {
  int l;
  NSUInteger at;
  if ([self _apxMapFind:other level:&l index:&at]) [self _apxMapPut:@[ o ] level:(MKOverlayLevel)l index:at + 1];
  else [self addOverlay:o];
}
- (void)insertOverlay:(id<MKOverlay>)o belowOverlay:(id<MKOverlay>)other {
  int l;
  NSUInteger at;
  if ([self _apxMapFind:other level:&l index:&at]) [self _apxMapPut:@[ o ] level:(MKOverlayLevel)l index:at];
  else [self addOverlay:o];
}
- (void)exchangeOverlay:(id<MKOverlay>)a withOverlay:(id<MKOverlay>)b {
  int l, m;
  NSUInteger i, j;
  if (![self _apxMapFind:a level:&l index:&i] || ![self _apxMapFind:b level:&m index:&j]) return;
  _overlays[l][i] = b;
  _overlays[m][j] = a;
  [_ground setNeedsDisplay];
}
- (void)exchangeOverlayAtIndex:(NSUInteger)i withOverlayAtIndex:(NSUInteger)j {
  NSArray *all = self.overlays;
  if (i < all.count && j < all.count) [self exchangeOverlay:all[i] withOverlay:all[j]];
}
- (void)removeOverlay:(id<MKOverlay>)o { [self removeOverlays:@[ o ]]; }
- (void)removeOverlays:(NSArray *)gone {
  for (id<MKOverlay> o in [gone copy]) {
    ((MKOverlayRenderer *)[_renderers objectForKey:o])._apxGround = nil;
    [_overlays[0] removeObjectIdenticalTo:o];
    [_overlays[1] removeObjectIdenticalTo:o];
    [_renderers removeObjectForKey:o];
  }
  [_ground setNeedsDisplay];
}
- (MKOverlayRenderer *)rendererForOverlay:(id<MKOverlay>)o { return [_renderers objectForKey:o]; }

- (void)_apxMapDrawGround:(CGSize)size {
  CGContextRef context = UIGraphicsGetCurrentContext();
  BOOL photo = [_preferredConfiguration isKindOfClass:MKImageryMapConfiguration.class];
  ApxGroundLook look = {.dark = self.traitCollection.userInterfaceStyle == UIUserInterfaceStyleDark || ![_preferredConfiguration isKindOfClass:MKStandardMapConfiguration.class],
                        .plain = !_placed, .muted = _mapType == MKMapTypeMutedStandard};
  for (id<MKOverlay> o in self.overlays)
    if ([o respondsToSelector:@selector(canReplaceMapContent)] && [o canReplaceMapContent]) { look.plain = YES; break; }
  apx_draw_ground(context, _sight, look);
  if (!_placed) return;
  [self _apxMapDraw:_overlays[0] in:context];
  if (!photo && !look.plain) apx_draw_places(context, _sight, look, _pointOfInterestFilter);
  [self _apxMapDraw:_overlays[1] in:context];
}
- (void)_apxMapDraw:(NSArray *)overlays in:(CGContextRef)context {
  if (!overlays.count) return;
  ApxSight s = _sight;
  MKMapRect seen = apx_sight_rect(s);
  MKMapPoint origin = {s.middle.x - s.size.width / 2 * s.scale, s.middle.y - s.size.height / 2 * s.scale};
  MKZoomScale zoomScale = (MKZoomScale)(1.0 / s.scale);
  CGContextSaveGState(context);
  if (s.heading != 0) {
    CGContextTranslateCTM(context, s.size.width / 2, s.size.height / 2);
    CGContextRotateCTM(context, -s.heading * M_PI / 180);
    CGContextTranslateCTM(context, -s.size.width / 2, -s.size.height / 2);
  }
  for (id<MKOverlay> o in [overlays copy]) {  // the delegate may change them
    MKOverlayRenderer *renderer = [self _apxMapRenderer:o];
    if (!renderer) continue;
    MKMapRect bounds = o.boundingMapRect;
    BOOL world = bounds.size.width >= WORLD;
    double turn = world ? 0 : apx_sight_turn(s, apx_middle(bounds).x);  // the same for all points, or the shape is torn
    MKMapRect r = MKMapRectInset(bounds, -20 * s.scale, -20 * s.scale);
    r.origin.x += turn;
    if (!world && !MKMapRectIntersectsRect(seen, r)) continue;
    MKMapRect drawn = {{seen.origin.x - turn, seen.origin.y}, seen.size};
    [renderer _apxDrawInContext:context mapRect:drawn zoomScale:zoomScale origin:origin turn:turn scale:s.scale];
  }
  CGContextRestoreGState(context);
}

// ---- Controls ----
- (void)_apxAttach:(UIView *)control { [_controls addObject:control]; }
static NSString *const kOwn[] = {@"compass", @"tracking", @"pitch", @"zoom", @"scale"};
- (BOOL)_apxMapWants:(int)i {
  switch (i) {
    case 0: return _showsCompass;
    case 1: return _showsUserTrackingButton;
    case 2: return _showsPitchControl || _pitchButtonVisibility == MKFeatureVisibilityVisible;
    case 3: return _showsZoomControls;
    default: return _showsScale;
  }
}
// The compass and the buttons one below the other at the trailing edge, the scale at the other one.
- (void)_apxMapPlaceOwn {
  UIEdgeInsets in = self.safeAreaInsets;
  CGFloat y = in.top + 8, w = self.bounds.size.width;
  for (int i = 0; i < 5; i++) {
    UIView *v = _own[kOwn[i]];
    if (![self _apxMapWants:i]) {
      [v removeFromSuperview];
      [_own removeObjectForKey:kOwn[i]];
      continue;
    }
    if (!v) {
      v = i == 0 ? [MKCompassButton compassButtonWithMapView:self] : i == 1 ? [MKUserTrackingButton userTrackingButtonWithMapView:self]
          : i == 2 ? [MKPitchControl pitchControlWithMapView:self] : i == 3 ? [MKZoomControl zoomControlWithMapView:self] : (UIView *)[MKScaleView scaleViewWithMapView:self];
      _own[kOwn[i]] = v;
      [self insertSubview:v aboveSubview:_pins];
    }
    CGSize s = v.intrinsicContentSize;
    v.frame = i == 4 ? CGRectMake(in.left + 8, in.top + 8, s.width, s.height) : CGRectMake(w - in.right - 8 - s.width, y, s.width, s.height);
    if (i != 4) y += s.height + 8;
  }
}
#define SWITCH(Setter, type, ivar) - (void)set##Setter:(type)v { ivar = v; [self setNeedsLayout]; }
SWITCH(ShowsCompass, BOOL, _showsCompass)
SWITCH(ShowsScale, BOOL, _showsScale)
SWITCH(ShowsUserTrackingButton, BOOL, _showsUserTrackingButton)
SWITCH(ShowsPitchControl, BOOL, _showsPitchControl)
SWITCH(ShowsZoomControls, BOOL, _showsZoomControls)
SWITCH(PitchButtonVisibility, MKFeatureVisibility, _pitchButtonVisibility)

// ---- Where the user is ----
- (void)setShowsUserLocation:(BOOL)shows {
  if (_showsUserLocation == shows) return;
  _showsUserLocation = shows;
  _userLocation.updating = shows;
  if (shows) {
    if (ASK(mapViewWillStartLocatingUser:)) [_delegate mapViewWillStartLocatingUser:self];
    if (!_manager) _manager = [CLLocationManager new];
    _manager.delegate = self;
    [_manager startUpdatingLocation];
  } else {
    self.userTrackingMode = MKUserTrackingModeNone;
    [_manager stopUpdatingLocation];
    [self removeAnnotation:_userLocation];
    if (ASK(mapViewDidStopLocatingUser:)) [_delegate mapViewDidStopLocatingUser:self];
  }
}
- (BOOL)isUserLocationVisible {
  CLLocationCoordinate2D c = _userLocation.coordinate;
  return _showsUserLocation && _placed && CLLocationCoordinate2DIsValid(c) && CGRectContainsPoint(self.bounds, apx_sight_place(_sight, MKMapPointForCoordinate(c)));
}
- (void)locationManager:(CLLocationManager *)manager didUpdateLocations:(NSArray<CLLocation *> *)locations {
  if (!_showsUserLocation) return;
  _userLocation.location = locations.lastObject;
  if (![_views objectForKey:_userLocation]) [self addAnnotation:_userLocation];
  [self _apxMapPlaceViews];
  if (_userTrackingMode != MKUserTrackingModeNone) [self setCenterCoordinate:_userLocation.coordinate animated:YES];
  if ([_delegate respondsToSelector:@selector(mapView:didUpdateUserLocation:)])
    [_delegate mapView:self didUpdateUserLocation:_userLocation];
}
- (void)locationManager:(CLLocationManager *)manager didFailWithError:(NSError *)error {
  if ([_delegate respondsToSelector:@selector(mapView:didFailToLocateUserWithError:)])
    [_delegate mapView:self didFailToLocateUserWithError:error];
}
- (void)locationManagerDidChangeAuthorization:(CLLocationManager *)manager {
  if (_showsUserLocation) [manager startUpdatingLocation];
}
- (void)locationManager:(CLLocationManager *)manager didUpdateHeading:(CLHeading *)heading {
  _userLocation.heading = heading;
  if (_userTrackingMode != MKUserTrackingModeFollowWithHeading || !_placed) return;
  double h = heading.trueHeading >= 0 ? heading.trueHeading : heading.magneticHeading;
  [self _apxMapChange:NO by:^{ self->_sight.heading = h; }];
}
- (void)setUserTrackingMode:(MKUserTrackingMode)mode { [self setUserTrackingMode:mode animated:NO]; }
- (void)setUserTrackingMode:(MKUserTrackingMode)mode animated:(BOOL)animated {
  if (_userTrackingMode == mode) return;
  MKUserTrackingMode old = _userTrackingMode;
  _userTrackingMode = mode;
  if (mode != MKUserTrackingModeNone) {
    self.showsUserLocation = YES;
    if (_userLocation.location) [self setCenterCoordinate:_userLocation.coordinate animated:animated];
  }
  if (mode == MKUserTrackingModeFollowWithHeading) [_manager startUpdatingHeading];
  else if (old == MKUserTrackingModeFollowWithHeading) [_manager stopUpdatingHeading];
  for (UIView *c in _controls.allObjects) [c _apxMapMoved:self];
  if (ASK(mapView:didChangeUserTrackingMode:animated:)) [_delegate mapView:self didChangeUserTrackingMode:mode animated:animated];
}
@end
