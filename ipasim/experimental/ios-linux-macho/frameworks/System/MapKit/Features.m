// Annotations of clusters, of the map's own places and of map items; and what is shown of a chosen place.
#import "MapKit_Private.h"

@implementation MKClusterAnnotation {
  MKMapPoint _middle;
}
- (instancetype)initWithMemberAnnotations:(NSArray<id<MKAnnotation>> *)members {
  if ((self = [super init])) {
    _memberAnnotations = [members copy] ?: @[];
    [self _apxRecenter];
  }
  return self;
}
- (void)_apxRecenter {
  double x = 0, y = 0, first = 0, world = MKMapSizeWorld.width;
  NSUInteger n = 0;
  for (id<MKAnnotation> a in _memberAnnotations) {
    if (!CLLocationCoordinate2DIsValid(a.coordinate)) continue;
    MKMapPoint p = MKMapPointForCoordinate(a.coordinate);
    if (!n) first = p.x;
    x += p.x - world * round((p.x - first) / world), y += p.y, n++;  // on the first one's side of 180 degrees
  }
  _middle = n ? (MKMapPoint){x / n, y / n} : (MKMapPoint){-1, -1};
}
- (CLLocationCoordinate2D)coordinate { return MKCoordinateForMapPoint(_middle); }  // UNDOCUMENTED: that it is the middle of all
// UNDOCUMENTED: the words of a cluster that an app gives none.
- (NSString *)title {
  if (_title) return _title;
  id<MKAnnotation> first = _memberAnnotations.firstObject;
  NSString *name = [first respondsToSelector:@selector(title)] ? first.title : nil;
  if (!name.length) return nil;
  return _memberAnnotations.count > 1 ? [NSString stringWithFormat:@"%@ + %lu more", name, (unsigned long)_memberAnnotations.count - 1] : name;
}
@end

@implementation MKIconStyle
- (instancetype)_initApxCategory:(MKPointOfInterestCategory)category {
  if ((self = [super init])) _backgroundColor = apx_category_color(category), _image = apx_category_image(category, 32);
  return self;
}
@end
@implementation MKMapFeatureAnnotation {
  MKMapItem *_place;
}
- (instancetype)_initApxPlace:(MKMapItem *)place {
  if ((self = [super init])) {
    _place = place;
    _featureType = place._apxKind == ApxPlacePOI ? MKMapFeatureTypePointOfInterest : place._apxKind == ApxPlaceTerritory ? MKMapFeatureTypeTerritory : MKMapFeatureTypePhysicalFeature;
    if (_featureType == MKMapFeatureTypePointOfInterest) _iconStyle = [[MKIconStyle alloc] _initApxCategory:place.pointOfInterestCategory];
  }
  return self;
}
- (MKMapItem *)_apxPlace { return _place; }
- (CLLocationCoordinate2D)coordinate { return _place.placemark.coordinate; }
- (NSString *)title { return _place.name; }
- (NSString *)subtitle { return nil; }
- (MKPointOfInterestCategory)pointOfInterestCategory { return _place.pointOfInterestCategory; }
@end
@implementation MKMapItemAnnotation
- (instancetype)initWithMapItem:(MKMapItem *)item {
  if ((self = [super init])) _mapItem = item;
  return self;
}
- (CLLocationCoordinate2D)coordinate { return _mapItem.location.coordinate; }
- (NSString *)title { return _mapItem.name; }
- (NSString *)subtitle { return nil; }
@end

// ---- What is shown of a chosen one ----
@interface MKMapItemDetailSelectionAccessoryPresentationStyle ()
@property (nonatomic) ApxDetailWay _apxWay;
@property (nonatomic) BOOL _apxIsCompact;
@property (nonatomic, weak) UIViewController *_apxFrom;
@end
@implementation MKMapItemDetailSelectionAccessoryPresentationStyle
+ (instancetype)_apxStyle:(ApxDetailWay)way from:(UIViewController *)from {
  MKMapItemDetailSelectionAccessoryPresentationStyle *s = [[self alloc] _initApx];
  s._apxWay = way, s._apxFrom = from;
  return s;
}
- (instancetype)_initApx __attribute__((objc_method_family(init))) { return [super init]; }
+ (instancetype)automaticWithPresentationViewController:(UIViewController *)from { return [self _apxStyle:ApxDetailAutomatic from:from]; }
+ (MKMapItemDetailSelectionAccessoryPresentationStyle *)callout { return [self _apxStyle:ApxDetailCallout from:nil]; }
+ (instancetype)calloutWithCalloutStyle:(MKMapItemDetailSelectionAccessoryCalloutStyle)style {
  MKMapItemDetailSelectionAccessoryPresentationStyle *s = [self _apxStyle:ApxDetailCallout from:nil];
  s._apxIsCompact = style == MKMapItemDetailSelectionAccessoryCalloutStyleCompact;
  return s;
}
+ (instancetype)sheetPresentedFromViewController:(UIViewController *)from { return [self _apxStyle:ApxDetailSheet from:from]; }
+ (MKMapItemDetailSelectionAccessoryPresentationStyle *)openInMaps { return [self _apxStyle:ApxDetailMaps from:nil]; }
@end
@implementation MKSelectionAccessory
- (instancetype)_initApx __attribute__((objc_method_family(init))) { return [super init]; }
+ (instancetype)mapItemDetailWithPresentationStyle:(MKMapItemDetailSelectionAccessoryPresentationStyle *)style {
  MKSelectionAccessory *a = [[self alloc] _initApx];
  a._apxWay = style._apxWay, a._apxIsCompact = style._apxIsCompact, a._apxFrom = style._apxFrom;
  return a;
}
@end

UIView *apx_place_view(MKMapItem *place, BOOL compact) {
  UIStackView *all = [UIStackView new];
  all.axis = UILayoutConstraintAxisVertical;
  all.spacing = compact ? 1 : 4;
  void (^add)(NSString *, UIFont *, UIColor *) = ^(NSString *text, UIFont *font, UIColor *color) {
    if (!text.length) return;
    UILabel *l = [UILabel new];
    l.text = text, l.font = font, l.textColor = color, l.numberOfLines = compact ? 1 : 0;
    [all addArrangedSubview:l];
  };
  UIFont *small = [UIFont systemFontOfSize:compact ? 12 : 14];
  add(place.name ?: @"Unknown Place", [UIFont systemFontOfSize:compact ? 15 : 20 weight:UIFontWeightSemibold], UIColor.labelColor);
  add(apx_category_title(place.pointOfInterestCategory), small, UIColor.secondaryLabelColor);
  if (compact) return all;
  add(place.address.fullAddress, small, UIColor.labelColor);
  add(place.phoneNumber, small, UIColor.labelColor);
  add(place.url.absoluteString, small, UIColor.linkColor);
  return all;
}
@implementation MKMapItemDetailViewController {
  BOOL _displaysMap;
  UIStackView *_all;
}
- (instancetype)initWithMapItem:(MKMapItem *)item { return [self initWithMapItem:item displaysMap:NO]; }
- (instancetype)initWithMapItem:(MKMapItem *)item displaysMap:(BOOL)displaysMap {
  if ((self = [super initWithNibName:nil bundle:nil])) _mapItem = item, _displaysMap = displaysMap;
  return self;
}
- (void)viewDidLoad {
  [super viewDidLoad];
  self.view.backgroundColor = UIColor.systemBackgroundColor;
  __weak MKMapItemDetailViewController *weak = self;
  UIButton *close = [UIButton buttonWithType:UIButtonTypeClose primaryAction:[UIAction actionWithHandler:^(UIAction *a) {
    MKMapItemDetailViewController *me = weak;
    if (me.delegate) [me.delegate mapItemDetailViewControllerDidFinish:me];
    else [me dismissViewControllerAnimated:YES completion:nil];
  }]];
  close.accessibilityLabel = @"Close";
  _all = [UIStackView new];
  _all.axis = UILayoutConstraintAxisVertical;
  _all.spacing = 12;
  close.translatesAutoresizingMaskIntoConstraints = _all.translatesAutoresizingMaskIntoConstraints = NO;
  [self.view addSubview:_all];
  [self.view addSubview:close];
  UILayoutGuide *safe = self.view.safeAreaLayoutGuide;
  [NSLayoutConstraint activateConstraints:@[
    [close.topAnchor constraintEqualToAnchor:safe.topAnchor constant:12], [close.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-16],
    [close.widthAnchor constraintEqualToConstant:30], [close.heightAnchor constraintEqualToConstant:30],
    [_all.topAnchor constraintEqualToAnchor:safe.topAnchor constant:16], [_all.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor constant:16],
    [_all.trailingAnchor constraintEqualToAnchor:close.leadingAnchor constant:-12]
  ]];
  [self _apxFill];
}
- (void)setMapItem:(MKMapItem *)item {
  _mapItem = item;
  if (self.isViewLoaded) [self _apxFill];
}
- (void)_apxFill {
  for (UIView *old in _all.arrangedSubviews) [old removeFromSuperview];
  if (!_mapItem) return;
  [_all addArrangedSubview:apx_place_view(_mapItem, NO)];
  if (!_displaysMap) return;
  MKMapView *map = [MKMapView new];
  [map addAnnotation:[[MKMapItemAnnotation alloc] initWithMapItem:_mapItem]];
  [map.heightAnchor constraintEqualToConstant:180].active = YES;
  [_all addArrangedSubview:map];
  if (CLLocationCoordinate2DIsValid(_mapItem.location.coordinate)) map.region = MKCoordinateRegionMakeWithDistance(_mapItem.location.coordinate, 1000, 1000);
}
@end
