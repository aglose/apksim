// Pictures of a map and of a street, without a view.
#import "MapKit_Private.h"

static NSError *stopped(void) { return [NSError errorWithDomain:NSCocoaErrorDomain code:NSUserCancelledError userInfo:nil]; }

@interface MKMapSnapshotOptions ()
- (ApxSight)_apxSight;
@end
@implementation MKMapSnapshotOptions {
  BOOL _byCamera;  // the last one that was set counts
}
@synthesize mapRect = _mapRect;
- (instancetype)init {
  if ((self = [super init])) {
    _mapRect = MKMapRectWorld, _camera = [MKMapCamera camera];
    _size = CGSizeMake(256, 256), _scale = UIScreen.mainScreen.scale, _showsBuildings = YES;
    _preferredConfiguration = [MKStandardMapConfiguration new];
    _traitCollection = UITraitCollection.currentTraitCollection;
  }
  return self;
}
- (void)setCamera:(MKMapCamera *)camera { _camera = [camera copy], _byCamera = YES; }
- (void)setMapRect:(MKMapRect)r { _mapRect = r, _byCamera = NO; }
- (void)setRegion:(MKCoordinateRegion)region { self.mapRect = apx_rect_of_region(region); }
- (MKCoordinateRegion)region { return MKCoordinateRegionForMapRect(self.mapRect); }
- (MKMapRect)mapRect { return _byCamera ? apx_sight_rect([self _apxSight]) : _mapRect; }
- (ApxSight)_apxSight {
  if (!_byCamera) return apx_sight_fit(_mapRect, _size, UIEdgeInsetsZero);
  if (!CLLocationCoordinate2DIsValid(_camera.centerCoordinate)) return (ApxSight){{NAN, NAN}, NAN, 0, _size};
  double scale = apx_scale_of_distance(_camera.centerCoordinateDistance, _camera.centerCoordinate.latitude, _size.height);
  return (ApxSight){MKMapPointForCoordinate(_camera.centerCoordinate), MIN(MKMapSizeWorld.width / MAX(1, _size.width), MAX(0.5, scale)), _camera.heading, _size};
}
- (void)setMapType:(MKMapType)type {
  _mapType = type;
  _preferredConfiguration = type == MKMapTypeSatellite || type == MKMapTypeSatelliteFlyover ? [MKImageryMapConfiguration new]
      : type == MKMapTypeHybrid || type == MKMapTypeHybridFlyover ? [MKHybridMapConfiguration new]
      : [[MKStandardMapConfiguration alloc] initWithEmphasisStyle:type == MKMapTypeMutedStandard ? MKStandardMapEmphasisStyleMuted : MKStandardMapEmphasisStyleDefault];
}
- (void)setPreferredConfiguration:(MKMapConfiguration *)c {
  _preferredConfiguration = [c copy] ?: [MKStandardMapConfiguration new];
  _mapType = [c isKindOfClass:MKImageryMapConfiguration.class] ? MKMapTypeSatellite : [c isKindOfClass:MKHybridMapConfiguration.class] ? MKMapTypeHybrid : MKMapTypeStandard;
  if ([c respondsToSelector:@selector(pointOfInterestFilter)]) _pointOfInterestFilter = ((MKStandardMapConfiguration *)c).pointOfInterestFilter;
}
- (BOOL)showsPointsOfInterest { return _pointOfInterestFilter != MKPointOfInterestFilter.filterExcludingAllCategories; }
- (void)setShowsPointsOfInterest:(BOOL)shows { _pointOfInterestFilter = shows ? MKPointOfInterestFilter.filterIncludingAllCategories : MKPointOfInterestFilter.filterExcludingAllCategories; }
- (id)copyWithZone:(NSZone *)zone {
  MKMapSnapshotOptions *o = [MKMapSnapshotOptions new];
  o->_mapRect = _mapRect, o->_camera = [_camera copy], o->_byCamera = _byCamera, o->_mapType = _mapType, o->_preferredConfiguration = [_preferredConfiguration copy];
  o->_pointOfInterestFilter = _pointOfInterestFilter, o->_showsBuildings = _showsBuildings, o->_size = _size, o->_scale = _scale, o->_traitCollection = _traitCollection;
  return o;
}
@end
@interface MKMapSnapshot ()
@property (nonatomic, readwrite) UIImage *image;
@property (nonatomic, readwrite) UITraitCollection *traitCollection;
@property (nonatomic) ApxSight _apxSight;
@end
@implementation MKMapSnapshot
- (CGPoint)pointForCoordinate:(CLLocationCoordinate2D)c { return apx_sight_place(__apxSight, MKMapPointForCoordinate(c)); }
@end
@implementation MKMapSnapshotter {
  MKMapSnapshotOptions *_options;
  BOOL _cancelled;
}
- (instancetype)init { return [self initWithOptions:[MKMapSnapshotOptions new]]; }
- (instancetype)initWithOptions:(MKMapSnapshotOptions *)options {
  if ((self = [super init])) _options = [options copy];
  return self;
}
- (void)startWithCompletionHandler:(MKMapSnapshotCompletionHandler)done { [self startWithQueue:dispatch_get_main_queue() completionHandler:done]; }
- (MKMapSnapshot *)_apxDraw {
  MKMapSnapshotOptions *o = _options;
  CGSize size = o.size;
  if (!(size.width >= 1) || !(size.height >= 1) || size.width * size.height * o.scale * o.scale > 1e8) return nil;
  ApxSight s = [o _apxSight];
  if (!apx_sight_ok(s)) return nil;
  UIGraphicsBeginImageContextWithOptions(size, YES, o.scale);
  CGContextRef context = UIGraphicsGetCurrentContext();
  if (!context) return nil;
  MKMapConfiguration *c = o.preferredConfiguration;
  BOOL photo = [c isKindOfClass:MKImageryMapConfiguration.class], standard = [c isKindOfClass:MKStandardMapConfiguration.class];
  ApxGroundLook look = {.dark = photo || !standard || o.traitCollection.userInterfaceStyle == UIUserInterfaceStyleDark,
                        .muted = standard && ((MKStandardMapConfiguration *)c).emphasisStyle == MKStandardMapEmphasisStyleMuted};
  apx_draw_ground(context, s, look);
  if (!photo) apx_draw_places(context, s, look, o.pointOfInterestFilter);
  MKMapSnapshot *shot = [MKMapSnapshot new];
  shot.image = UIGraphicsGetImageFromCurrentImageContext();
  UIGraphicsEndImageContext();
  shot.traitCollection = o.traitCollection;
  shot._apxSight = s;
  return shot;
}
- (void)startWithQueue:(dispatch_queue_t)queue completionHandler:(MKMapSnapshotCompletionHandler)done {
  if (_loading) [NSException raise:NSInternalInconsistencyException format:@"The snapshotter is loading already"];
  _loading = YES, _cancelled = NO;
  apx_gap("MKMapSnapshotter draws no map (a grid of coordinates)");
  dispatch_async(dispatch_get_main_queue(), ^{
    MKMapSnapshot *shot = self->_cancelled ? nil : [self _apxDraw];
    NSError *error = shot ? nil : self->_cancelled ? stopped() : apx_map_error(MKErrorUnknown);
    self->_loading = NO;
    dispatch_async(queue, ^{ done(shot, error); });
  });
}
- (void)cancel { if (_loading) _cancelled = YES; }
@end

// ---- Look Around ----
@implementation MKLookAroundScene {
  MKMapItem *_place;
}
- (instancetype)_initApxPlace:(MKMapItem *)place {
  if ((self = [super init])) _place = place;
  return self;
}
- (MKMapItem *)_apxPlace { return _place; }
- (id)copyWithZone:(NSZone *)zone { return self; }
@end
@implementation MKLookAroundSceneRequest
- (instancetype)initWithCoordinate:(CLLocationCoordinate2D)c {
  if (!CLLocationCoordinate2DIsValid(c)) return nil;
  if ((self = [super init])) _coordinate = c;
  return self;
}
- (instancetype)initWithMapItem:(MKMapItem *)item {
  if (!item || !CLLocationCoordinate2DIsValid(item.location.coordinate)) return nil;
  if ((self = [super init])) _mapItem = item, _coordinate = item.location.coordinate;
  return self;
}
- (void)cancel { _cancelled = YES; }
// UNDOCUMENTED: how near a scene must be: 100 metres.
- (void)getSceneWithCompletionHandler:(void (^)(MKLookAroundScene *, NSError *))done {
  if (_loading) {
    ApxOnMain(^{ done(nil, apx_map_error(MKErrorLoadingThrottled)); });
    return;
  }
  _loading = YES;
  ApxAfter(0.1, ^{
    self->_loading = NO;
    if (self->_cancelled) return done(nil, stopped());
    NSArray<MKMapItem *> *all = apx_map_places();
    if (!all) {
      apx_gap("MKLookAroundSceneRequest (it fails: there is no such service here; the command `map` gives places with a scene)");
      return done(nil, apx_map_error(MKErrorServerFailure));
    }
    for (MKMapItem *m in apx_nearest(all, self->_coordinate))
      if (m._apxCanLook && apx_metres_between(m.placemark.coordinate, self->_coordinate) <= 100) return done([[MKLookAroundScene alloc] _initApxPlace:m], nil);
    done(nil, nil);
  });
}
@end
// A street with the sky above, and the place's name.
static void draw_scene(MKLookAroundScene *scene, CGSize size) {
  [[UIColor colorWithRed:0.62 green:0.78 blue:0.93 alpha:1] setFill];
  UIRectFill((CGRect){CGPointZero, size});
  [[UIColor colorWithRed:0.45 green:0.47 blue:0.5 alpha:1] setFill];
  UIRectFill(CGRectMake(0, size.height * 0.6, size.width, size.height * 0.4));
  if (!scene) return;
  NSString *name = scene._apxPlace.name;
  NSDictionary *a = @{NSFontAttributeName : [UIFont systemFontOfSize:16 weight:UIFontWeightSemibold], NSForegroundColorAttributeName : UIColor.whiteColor};
  CGSize s = [name sizeWithAttributes:a];
  [name drawAtPoint:CGPointMake((size.width - s.width) / 2, size.height * 0.6 - s.height / 2) withAttributes:a];
}
@implementation MKLookAroundSnapshotOptions
- (instancetype)init {
  if ((self = [super init])) _size = CGSizeMake(256, 256), _traitCollection = UITraitCollection.currentTraitCollection;
  return self;
}
@end
@interface MKLookAroundSnapshot ()
@property (nonatomic, readwrite) UIImage *image;
@end
@implementation MKLookAroundSnapshot
@end
@implementation MKLookAroundSnapshotter {
  MKLookAroundScene *_scene;
  CGSize _size;
  CGFloat _scale;
  BOOL _cancelled;
}
- (instancetype)initWithScene:(MKLookAroundScene *)scene options:(MKLookAroundSnapshotOptions *)options {
  if ((self = [super init])) _scene = scene, _size = options.size, _scale = options.traitCollection.displayScale ?: UIScreen.mainScreen.scale;
  return self;
}
- (void)cancel { if (_loading) _cancelled = YES; }
- (void)getSnapshotWithCompletionHandler:(void (^)(MKLookAroundSnapshot *, NSError *))done {
  if (_loading) {
    ApxOnMain(^{ done(nil, apx_map_error(MKErrorLoadingThrottled)); });
    return;
  }
  _loading = YES, _cancelled = NO;
  dispatch_async(dispatch_get_main_queue(), ^{
    self->_loading = NO;
    if (self->_cancelled) return done(nil, stopped());
    CGSize s = self->_size;
    if (!(s.width >= 1) || !(s.height >= 1) || s.width * s.height * self->_scale * self->_scale > 1e8) return done(nil, apx_map_error(MKErrorUnknown));
    UIGraphicsBeginImageContextWithOptions(s, YES, self->_scale);
    draw_scene(self->_scene, s);
    MKLookAroundSnapshot *shot = [MKLookAroundSnapshot new];
    shot.image = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    done(shot, nil);
  });
}
@end
@interface ApxSceneView : UIView
@property (nonatomic) MKLookAroundScene *scene;
@end
@implementation ApxSceneView
- (void)drawRect:(CGRect)rect { draw_scene(_scene, self.bounds.size); }
@end
@interface MKLookAroundViewController ()
@property (nonatomic, weak) MKLookAroundViewController *_apxSmall;  // that this one fills the screen for
@end
@implementation MKLookAroundViewController {
  ApxSceneView *_picture;
  UILabel *_badge;
}
- (instancetype)initWithScene:(MKLookAroundScene *)scene {
  if ((self = [super initWithNibName:nil bundle:nil])) _scene = scene, _navigationEnabled = _showsRoadLabels = YES;
  return self;
}
- (instancetype)initWithNibName:(NSString *)nib bundle:(NSBundle *)bundle {
  if ((self = [super initWithNibName:nib bundle:bundle])) _navigationEnabled = _showsRoadLabels = YES;
  return self;
}
#define TELL(method) \
  do { if ([self->_delegate respondsToSelector:@selector(lookAroundViewController##method:)]) [self->_delegate lookAroundViewController##method:self]; } while (0)
- (void)viewDidLoad {
  [super viewDidLoad];
  _picture = [[ApxSceneView alloc] initWithFrame:self.view.bounds];
  _picture.scene = _scene;
  _picture.contentMode = UIViewContentModeRedraw;
  _picture.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
  _picture.isAccessibilityElement = YES;
  _picture.accessibilityLabel = _scene._apxPlace.name;
  [self.view addSubview:_picture];
  [_picture addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(_apxFill)]];
  _badge = [UILabel new];
  _badge.text = @" Look Around ";
  _badge.font = [UIFont systemFontOfSize:11 weight:UIFontWeightSemibold];
  _badge.backgroundColor = [UIColor.systemBackgroundColor colorWithAlphaComponent:0.8];
  [_badge sizeToFit];
  [self.view addSubview:_badge];
  if (__apxSmall) {
    __weak MKLookAroundViewController *weak = self;
    UIButton *done = [UIButton buttonWithType:UIButtonTypeClose primaryAction:[UIAction actionWithHandler:^(UIAction *a) { [weak _apxShrink]; }]];
    done.accessibilityLabel = @"Done";
    done.frame = CGRectMake(16, 60, 32, 32);
    [self.view addSubview:done];
  }
}
- (void)viewDidLayoutSubviews {
  [super viewDidLayoutSubviews];
  CGSize s = self.view.bounds.size, b = _badge.bounds.size;
  UIEdgeInsets in = self.view.safeAreaInsets;
  _badge.frame = CGRectMake(_badgePosition == MKLookAroundBadgePositionTopLeading ? 8 : s.width - b.width - 8,
                            _badgePosition == MKLookAroundBadgePositionBottomTrailing ? s.height - b.height - 8 - in.bottom : 8 + in.top, b.width, b.height);
}
- (void)setBadgePosition:(MKLookAroundBadgePosition)p {
  _badgePosition = p;
  if (self.isViewLoaded) [self.view setNeedsLayout];
}
- (void)setScene:(MKLookAroundScene *)scene {
  if (scene == _scene) return;
  TELL(WillUpdateScene);
  _scene = scene;
  _picture.scene = scene;
  _picture.accessibilityLabel = scene._apxPlace.name;
  [_picture setNeedsDisplay];
  TELL(DidUpdateScene);
}
- (void)_apxFill {
  if (__apxSmall || !_scene || !self.view.window || self.presentedViewController) return;
  MKLookAroundViewController *big = [[MKLookAroundViewController alloc] initWithScene:_scene];
  big._apxSmall = self;
  big.modalPresentationStyle = UIModalPresentationFullScreen;
  TELL(WillPresentFullScreen);
  [self presentViewController:big animated:YES completion:^{ TELL(DidPresentFullScreen); }];
}
- (void)_apxShrink {
  MKLookAroundViewController *small = __apxSmall;
  [small _apxTold:NO];
  [self dismissViewControllerAnimated:YES completion:^{ [small _apxTold:YES]; }];
}
- (void)_apxTold:(BOOL)done {
  if (done) TELL(DidDismissFullScreen);
  else TELL(WillDismissFullScreen);
}
@end
