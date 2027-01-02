#ifndef APX_MAPKIT_H
#define APX_MAPKIT_H
#import <CoreLocation/CoreLocation.h>
#import <UIKit/UIKit.h>
// A map without map data: a grid of the region with its annotations and overlays, which pans, zooms and turns. The places and routes that
// searches and directions find are those of the control command `map`; without one they fail as without a network.
@class CNPostalAddress, CLHeading, MKMapView, MKMapCamera, MKMapConfiguration, MKMapCameraBoundary, MKMapCameraZoomRange, MKPointOfInterestFilter, MKClusterAnnotation,
    MKSelectionAccessory, MKAddress, MKAddressRepresentations, MKMapItemIdentifier, MKMapItem;
NS_ASSUME_NONNULL_BEGIN
// ---- Geometry ----
typedef struct { CLLocationDegrees latitudeDelta, longitudeDelta; } MKCoordinateSpan;
typedef struct {
  CLLocationCoordinate2D center;
  MKCoordinateSpan span;
} MKCoordinateRegion;
typedef struct { double x, y; } MKMapPoint;
typedef struct { double width, height; } MKMapSize;
typedef struct {
  MKMapPoint origin;
  MKMapSize size;
} MKMapRect;
FOUNDATION_EXPORT const MKMapSize MKMapSizeWorld NS_SWIFT_NAME(MKMapSize.world);
FOUNDATION_EXPORT const MKMapRect MKMapRectWorld NS_SWIFT_NAME(MKMapRect.world);
FOUNDATION_EXPORT const MKMapRect MKMapRectNull NS_SWIFT_NAME(MKMapRect.null);
NS_INLINE MKCoordinateSpan MKCoordinateSpanMake(CLLocationDegrees latitudeDelta, CLLocationDegrees longitudeDelta) {
  return (MKCoordinateSpan){latitudeDelta, longitudeDelta};
}
NS_INLINE MKCoordinateRegion MKCoordinateRegionMake(CLLocationCoordinate2D center, MKCoordinateSpan span) {
  return (MKCoordinateRegion){center, span};
}
FOUNDATION_EXPORT MKCoordinateRegion MKCoordinateRegionMakeWithDistance(CLLocationCoordinate2D center,
                                                                        CLLocationDistance latitudinalMeters,
                                                                        CLLocationDistance longitudinalMeters)
    NS_SWIFT_NAME(MKCoordinateRegion.init(center:latitudinalMeters:longitudinalMeters:));
FOUNDATION_EXPORT MKMapPoint MKMapPointForCoordinate(CLLocationCoordinate2D coordinate) NS_SWIFT_NAME(MKMapPoint.init(_:));
FOUNDATION_EXPORT CLLocationCoordinate2D MKCoordinateForMapPoint(MKMapPoint mapPoint) NS_SWIFT_NAME(getter:MKMapPoint.coordinate(self:));
FOUNDATION_EXPORT CLLocationDistance MKMetersPerMapPointAtLatitude(CLLocationDegrees latitude);
FOUNDATION_EXPORT double MKMapPointsPerMeterAtLatitude(CLLocationDegrees latitude);
FOUNDATION_EXPORT CLLocationDistance MKMetersBetweenMapPoints(MKMapPoint a, MKMapPoint b) NS_SWIFT_NAME(MKMapPoint.distance(self:to:));
FOUNDATION_EXPORT MKCoordinateRegion MKCoordinateRegionForMapRect(MKMapRect rect) NS_SWIFT_NAME(MKCoordinateRegion.init(_:));
FOUNDATION_EXPORT BOOL MKMapRectSpans180thMeridian(MKMapRect rect) NS_SWIFT_NAME(getter:MKMapRect.spans180thMeridian(self:));
FOUNDATION_EXPORT MKMapRect MKMapRectRemainder(MKMapRect rect) NS_SWIFT_NAME(getter:MKMapRect.remainder(self:));
FOUNDATION_EXPORT BOOL MKMapRectContainsRect(MKMapRect rect1, MKMapRect rect2) NS_SWIFT_NAME(MKMapRect.contains(self:_:));
FOUNDATION_EXPORT MKMapRect MKMapRectIntersection(MKMapRect rect1, MKMapRect rect2) NS_SWIFT_NAME(MKMapRect.intersection(self:_:));
FOUNDATION_EXPORT MKMapRect MKMapRectOffset(MKMapRect rect, double dx, double dy) NS_SWIFT_NAME(MKMapRect.offsetBy(self:dx:dy:));
FOUNDATION_EXPORT void MKMapRectDivide(MKMapRect rect, MKMapRect *slice, MKMapRect *remainder, double amount, CGRectEdge edge);
FOUNDATION_EXPORT CGFloat MKRoadWidthAtZoomScale(CGFloat zoomScale);
NS_INLINE double MKMapRectGetMinX(MKMapRect rect) { return rect.origin.x; }
NS_INLINE double MKMapRectGetMinY(MKMapRect rect) { return rect.origin.y; }
NS_INLINE double MKMapRectGetMidX(MKMapRect rect) { return rect.origin.x + rect.size.width / 2; }
NS_INLINE double MKMapRectGetMidY(MKMapRect rect) { return rect.origin.y + rect.size.height / 2; }
NS_INLINE double MKMapRectGetMaxX(MKMapRect rect) { return rect.origin.x + rect.size.width; }
NS_INLINE double MKMapRectGetMaxY(MKMapRect rect) { return rect.origin.y + rect.size.height; }
NS_INLINE double MKMapRectGetWidth(MKMapRect rect) { return rect.size.width; }
NS_INLINE double MKMapRectGetHeight(MKMapRect rect) { return rect.size.height; }
NS_INLINE BOOL MKMapPointEqualToPoint(MKMapPoint a, MKMapPoint b) { return a.x == b.x && a.y == b.y; }
NS_INLINE BOOL MKMapSizeEqualToSize(MKMapSize a, MKMapSize b) { return a.width == b.width && a.height == b.height; }
NS_INLINE BOOL MKMapRectEqualToRect(MKMapRect a, MKMapRect b) { return MKMapPointEqualToPoint(a.origin, b.origin) && MKMapSizeEqualToSize(a.size, b.size); }
NS_INLINE NSString *MKStringFromMapPoint(MKMapPoint point) { return [NSString stringWithFormat:@"{%.1f, %.1f}", point.x, point.y]; }
NS_INLINE NSString *MKStringFromMapSize(MKMapSize size) { return [NSString stringWithFormat:@"{%.1f, %.1f}", size.width, size.height]; }
NS_INLINE NSString *MKStringFromMapRect(MKMapRect rect) {
  return [NSString stringWithFormat:@"{%@, %@}", MKStringFromMapPoint(rect.origin), MKStringFromMapSize(rect.size)];
}
NS_INLINE MKMapPoint MKMapPointMake(double x, double y) { return (MKMapPoint){x, y}; }
NS_INLINE MKMapSize MKMapSizeMake(double width, double height) { return (MKMapSize){width, height}; }
NS_INLINE MKMapRect MKMapRectMake(double x, double y, double width, double height) {
  return (MKMapRect){{x, y}, {width, height}};
}
FOUNDATION_EXPORT BOOL MKMapRectIsNull(MKMapRect rect) NS_SWIFT_NAME(getter:MKMapRect.isNull(self:));
FOUNDATION_EXPORT BOOL MKMapRectIsEmpty(MKMapRect rect) NS_SWIFT_NAME(getter:MKMapRect.isEmpty(self:));
FOUNDATION_EXPORT MKMapRect MKMapRectUnion(MKMapRect a, MKMapRect b) NS_SWIFT_NAME(MKMapRect.union(self:_:));
FOUNDATION_EXPORT MKMapRect MKMapRectInset(MKMapRect rect, double dx, double dy) NS_SWIFT_NAME(MKMapRect.insetBy(self:dx:dy:));
FOUNDATION_EXPORT BOOL MKMapRectContainsPoint(MKMapRect rect, MKMapPoint point) NS_SWIFT_NAME(MKMapRect.contains(self:_:));
FOUNDATION_EXPORT BOOL MKMapRectIntersectsRect(MKMapRect a, MKMapRect b) NS_SWIFT_NAME(MKMapRect.intersects(self:_:));
@interface NSValue (NSValueMapKitGeometryExtensions)
+ (NSValue *)valueWithMKCoordinate:(CLLocationCoordinate2D)coordinate;
+ (NSValue *)valueWithMKCoordinateSpan:(MKCoordinateSpan)span;
@property (readonly) CLLocationCoordinate2D MKCoordinateValue;
@property (readonly) MKCoordinateSpan MKCoordinateSpanValue;
@end

// ---- Annotations and overlays ----
@protocol MKAnnotation <NSObject>
@property (nonatomic, readonly) CLLocationCoordinate2D coordinate;
@optional
@property (nonatomic, readonly, copy, nullable) NSString *title;
@property (nonatomic, readonly, copy, nullable) NSString *subtitle;
- (void)setCoordinate:(CLLocationCoordinate2D)newCoordinate;
@end
@protocol MKOverlay <MKAnnotation>
@required
@property (nonatomic, readonly) CLLocationCoordinate2D coordinate;
@property (nonatomic, readonly) MKMapRect boundingMapRect;
@optional
- (BOOL)intersectsMapRect:(MKMapRect)mapRect;
- (BOOL)canReplaceMapContent;
@end
// What a GeoJSON decoder gives: features and shapes.
@protocol MKGeoJSONObject <NSObject>
@end
@interface MKShape : NSObject <MKAnnotation>
@property (nonatomic, copy, nullable) NSString *title;
@property (nonatomic, copy, nullable) NSString *subtitle;
@end
@interface MKPointAnnotation : MKShape <MKGeoJSONObject>
- (instancetype)initWithCoordinate:(CLLocationCoordinate2D)coordinate;
- (instancetype)initWithCoordinate:(CLLocationCoordinate2D)coordinate
                             title:(nullable NSString *)title
                          subtitle:(nullable NSString *)subtitle;
@property (nonatomic) CLLocationCoordinate2D coordinate;
@end
@interface MKMultiPoint : MKShape <MKGeoJSONObject>
- (MKMapPoint *)points NS_RETURNS_INNER_POINTER;
@property (nonatomic, readonly) NSUInteger pointCount;
- (void)getCoordinates:(CLLocationCoordinate2D *)coords range:(NSRange)range;
// How far along the line a point is, from 0 to 1.
- (CGFloat)locationAtPointIndex:(NSUInteger)index;
- (NSArray<NSNumber *> *)locationsAtPointIndexes:(NSIndexSet *)indexes;
@end
@interface MKPolyline : MKMultiPoint <MKOverlay>
+ (instancetype)polylineWithPoints:(const MKMapPoint *)points count:(NSUInteger)count;
+ (instancetype)polylineWithCoordinates:(const CLLocationCoordinate2D *)coords count:(NSUInteger)count;
@end
@interface MKGeodesicPolyline : MKPolyline
@end
@interface MKPolygon : MKMultiPoint <MKOverlay>
+ (instancetype)polygonWithPoints:(const MKMapPoint *)points count:(NSUInteger)count;
+ (instancetype)polygonWithCoordinates:(const CLLocationCoordinate2D *)coords count:(NSUInteger)count;
+ (instancetype)polygonWithPoints:(const MKMapPoint *)points
                            count:(NSUInteger)count
                 interiorPolygons:(nullable NSArray<MKPolygon *> *)interiorPolygons;
+ (instancetype)polygonWithCoordinates:(const CLLocationCoordinate2D *)coords
                                 count:(NSUInteger)count
                      interiorPolygons:(nullable NSArray<MKPolygon *> *)interiorPolygons;
@property (readonly, nullable) NSArray<MKPolygon *> *interiorPolygons;
@end
@interface MKMultiPolyline : MKShape <MKOverlay, MKGeoJSONObject>
- (instancetype)initWithPolylines:(NSArray<MKPolyline *> *)polylines NS_SWIFT_NAME(init(_:));
@property (nonatomic, copy, readonly) NSArray<MKPolyline *> *polylines;
@end
@interface MKMultiPolygon : MKShape <MKOverlay, MKGeoJSONObject>
- (instancetype)initWithPolygons:(NSArray<MKPolygon *> *)polygons NS_SWIFT_NAME(init(_:));
@property (nonatomic, copy, readonly) NSArray<MKPolygon *> *polygons;
@end
@interface MKCircle : MKShape <MKOverlay>
+ (instancetype)circleWithCenterCoordinate:(CLLocationCoordinate2D)coord radius:(CLLocationDistance)radius;
@property (nonatomic, readonly) CLLocationCoordinate2D coordinate;
+ (instancetype)circleWithMapRect:(MKMapRect)mapRect;
@property (nonatomic, readonly) CLLocationDistance radius;
@property (nonatomic, readonly) MKMapRect boundingMapRect;
@end
@interface MKUserLocation : NSObject <MKAnnotation>
@property (nonatomic, readonly, getter=isUpdating) BOOL updating;
@property (readonly, nonatomic, nullable) CLLocation *location;
@property (readonly, nonatomic, nullable) CLHeading *heading;
@property (nonatomic, copy, nullable) NSString *title;
@property (nonatomic, copy, nullable) NSString *subtitle;
@end
typedef CGFloat MKZoomScale;
typedef struct {
  NSInteger x;
  NSInteger y;
  NSInteger z;
  CGFloat contentScaleFactor;
} MKTileOverlayPath;

@interface MKOverlayRenderer : NSObject
- (instancetype)initWithOverlay:(id<MKOverlay>)overlay;
@property (nonatomic, readonly) id<MKOverlay> overlay;
@property (nonatomic) CGFloat alpha;
@property (readonly) CGFloat contentScaleFactor;
@property (nonatomic) CGBlendMode blendMode;
- (CGPoint)pointForMapPoint:(MKMapPoint)mapPoint;
- (MKMapPoint)mapPointForPoint:(CGPoint)point;
- (CGRect)rectForMapRect:(MKMapRect)mapRect;
- (MKMapRect)mapRectForRect:(CGRect)rect;
- (BOOL)canDrawMapRect:(MKMapRect)mapRect zoomScale:(MKZoomScale)zoomScale;
- (void)drawMapRect:(MKMapRect)mapRect zoomScale:(MKZoomScale)zoomScale inContext:(CGContextRef)context;
- (void)setNeedsDisplay;
- (void)setNeedsDisplayInMapRect:(MKMapRect)mapRect;
- (void)setNeedsDisplayInMapRect:(MKMapRect)mapRect zoomScale:(MKZoomScale)zoomScale;
@end
@interface MKOverlayPathRenderer : MKOverlayRenderer
@property (nonatomic, nullable) UIColor *fillColor;
@property (nonatomic, nullable) UIColor *strokeColor;
@property (nonatomic) CGFloat lineWidth;
@property (nonatomic, copy, nullable) NSArray<NSNumber *> *lineDashPattern;
@property (nonatomic) CGLineJoin lineJoin;
@property (nonatomic) CGLineCap lineCap;
@property (nonatomic) CGFloat miterLimit, lineDashPhase;
@property (nonatomic) BOOL shouldRasterize;
@property (null_resettable) CGPathRef path;
- (void)createPath;
- (void)invalidatePath;
- (void)applyStrokePropertiesToContext:(CGContextRef)context atZoomScale:(MKZoomScale)zoomScale;
- (void)applyFillPropertiesToContext:(CGContextRef)context atZoomScale:(MKZoomScale)zoomScale;
- (void)strokePath:(CGPathRef)path inContext:(CGContextRef)context;
- (void)fillPath:(CGPathRef)path inContext:(CGContextRef)context;
@end
@interface MKPolylineRenderer : MKOverlayPathRenderer
- (instancetype)initWithPolyline:(MKPolyline *)polyline;
@property (nonatomic, readonly) MKPolyline *polyline;
@property (nonatomic) CGFloat strokeStart, strokeEnd;
@end
@interface MKGradientPolylineRenderer : MKPolylineRenderer
- (void)setColors:(NSArray<UIColor *> *)colors atLocations:(NSArray<NSNumber *> *)locations;
@property (nonatomic, copy, readonly) NSArray<UIColor *> *colors;
@property (nonatomic, copy, readonly) NSArray<NSNumber *> *locations;
@end
@interface MKMultiPolylineRenderer : MKOverlayPathRenderer
- (instancetype)initWithMultiPolyline:(MKMultiPolyline *)multiPolyline;
@property (nonatomic, readonly) MKMultiPolyline *multiPolyline;
@end
@interface MKMultiPolygonRenderer : MKOverlayPathRenderer
- (instancetype)initWithMultiPolygon:(MKMultiPolygon *)multiPolygon;
@property (nonatomic, readonly) MKMultiPolygon *multiPolygon;
@end
@interface MKPolygonRenderer : MKOverlayPathRenderer
- (instancetype)initWithPolygon:(MKPolygon *)polygon;
@property (nonatomic, readonly) MKPolygon *polygon;
@end
@interface MKCircleRenderer : MKOverlayPathRenderer
- (instancetype)initWithCircle:(MKCircle *)circle;
@property (nonatomic, readonly) MKCircle *circle;
@property (nonatomic) CGFloat strokeStart, strokeEnd;
@end
@interface MKTileOverlay : NSObject <MKOverlay>
- (instancetype)initWithURLTemplate:(nullable NSString *)URLTemplate;
@property CGSize tileSize;
@property (getter=isGeometryFlipped) BOOL geometryFlipped;
@property NSInteger minimumZ;
@property NSInteger maximumZ;
@property (readonly, nullable) NSString *URLTemplate;
@property (nonatomic) BOOL canReplaceMapContent;
- (NSURL *)URLForTilePath:(MKTileOverlayPath)path;
- (void)loadTileAtPath:(MKTileOverlayPath)path result:(void (^)(NSData *_Nullable tileData, NSError *_Nullable error))result;
@end
@interface MKTileOverlayRenderer : MKOverlayRenderer
- (instancetype)initWithTileOverlay:(MKTileOverlay *)overlay;
- (void)reloadData;
@end

// ---- Views ----
FOUNDATION_EXPORT NSString *const MKMapViewDefaultAnnotationViewReuseIdentifier;
// UNDOCUMENTED: the numbers of these priorities.
typedef float MKFeatureDisplayPriority NS_TYPED_EXTENSIBLE_ENUM;
static const MKFeatureDisplayPriority MKFeatureDisplayPriorityRequired = 1000;
static const MKFeatureDisplayPriority MKFeatureDisplayPriorityDefaultHigh = 750;
static const MKFeatureDisplayPriority MKFeatureDisplayPriorityDefaultLow = 250;
typedef float MKAnnotationViewZPriority NS_TYPED_EXTENSIBLE_ENUM;
static const MKAnnotationViewZPriority MKAnnotationViewZPriorityMax = 1000;
static const MKAnnotationViewZPriority MKAnnotationViewZPriorityDefaultSelected = 1000;
static const MKAnnotationViewZPriority MKAnnotationViewZPriorityDefaultUnselected = 500;
static const MKAnnotationViewZPriority MKAnnotationViewZPriorityMin = 0;
typedef NS_ENUM(NSInteger, MKFeatureVisibility) { MKFeatureVisibilityAdaptive, MKFeatureVisibilityHidden, MKFeatureVisibilityVisible };
@class MKAnnotationView;
typedef NS_ENUM(NSInteger, MKAnnotationViewCollisionMode) {
  MKAnnotationViewCollisionModeRectangle,
  MKAnnotationViewCollisionModeCircle,
  MKAnnotationViewCollisionModeNone,
} NS_SWIFT_NAME(MKAnnotationView.CollisionMode);
typedef NS_ENUM(NSUInteger, MKAnnotationViewDragState) {
  MKAnnotationViewDragStateNone,
  MKAnnotationViewDragStateStarting,
  MKAnnotationViewDragStateDragging,
  MKAnnotationViewDragStateCanceling,
  MKAnnotationViewDragStateEnding,
} NS_SWIFT_NAME(MKAnnotationView.DragState);
@interface MKAnnotationView : UIView
- (instancetype)initWithAnnotation:(nullable id<MKAnnotation>)annotation
                   reuseIdentifier:(nullable NSString *)reuseIdentifier;
@property (nonatomic, readonly, nullable) NSString *reuseIdentifier;
- (void)prepareForReuse;
- (void)prepareForDisplay;
@property (nonatomic, nullable) id<MKAnnotation> annotation;
@property (nonatomic, nullable) UIImage *image;
@property (nonatomic) CGPoint centerOffset;
@property (nonatomic) CGPoint calloutOffset;
@property (nonatomic, getter=isEnabled) BOOL enabled;
@property (nonatomic, getter=isHighlighted) BOOL highlighted;
@property (nonatomic, getter=isSelected) BOOL selected;
- (void)setSelected:(BOOL)selected animated:(BOOL)animated;
@property (nonatomic) BOOL canShowCallout;
@property (nonatomic, nullable) UIView *leftCalloutAccessoryView;
@property (nonatomic, nullable) UIView *rightCalloutAccessoryView;
@property (nonatomic, nullable) UIView *detailCalloutAccessoryView;
@property (nonatomic, getter=isDraggable) BOOL draggable;
@property (nonatomic) MKAnnotationViewDragState dragState;
- (void)setDragState:(MKAnnotationViewDragState)newDragState animated:(BOOL)animated;
@property (nonatomic, copy, nullable) NSString *clusteringIdentifier;
@property (nonatomic, weak, readonly, nullable) MKAnnotationView *clusterAnnotationView NS_SWIFT_NAME(cluster);
@property (nonatomic) MKFeatureDisplayPriority displayPriority;
@property (nonatomic) MKAnnotationViewZPriority zPriority, selectedZPriority;
@property (nonatomic) MKAnnotationViewCollisionMode collisionMode;
@property (nonatomic) CGPoint accessoryOffset;
@end
// The blue dot of where the user is.
@interface MKUserLocationView : MKAnnotationView
@end
typedef NS_ENUM(NSUInteger, MKPinAnnotationColor) {
  MKPinAnnotationColorRed = 0,
  MKPinAnnotationColorGreen,
  MKPinAnnotationColorPurple,
};
@interface MKPinAnnotationView : MKAnnotationView
@property (nonatomic, null_resettable) UIColor *pinTintColor;
@property (nonatomic) MKPinAnnotationColor pinColor;
@property (nonatomic) BOOL animatesDrop;
+ (UIColor *)redPinColor;
+ (UIColor *)greenPinColor;
+ (UIColor *)purplePinColor;
@end
@interface MKMarkerAnnotationView : MKAnnotationView
@property (nonatomic, copy, nullable) UIColor *markerTintColor;
@property (nonatomic, copy, nullable) UIColor *glyphTintColor;
@property (nonatomic, copy, nullable) NSString *glyphText;
@property (nonatomic, copy, nullable) UIImage *glyphImage;
@property (nonatomic, copy, nullable) UIImage *selectedGlyphImage;
@property (nonatomic) MKFeatureVisibility titleVisibility, subtitleVisibility;
@property (nonatomic) BOOL animatesWhenAdded;
@end
typedef NS_ENUM(NSUInteger, MKMapType) {
  MKMapTypeStandard = 0,
  MKMapTypeSatellite,
  MKMapTypeHybrid,
  MKMapTypeSatelliteFlyover,
  MKMapTypeHybridFlyover,
  MKMapTypeMutedStandard,
};
typedef NS_ENUM(NSInteger, MKUserTrackingMode) {
  MKUserTrackingModeNone = 0,
  MKUserTrackingModeFollow,
  MKUserTrackingModeFollowWithHeading,
};
typedef NS_ENUM(NSInteger, MKOverlayLevel) { MKOverlayLevelAboveRoads = 0, MKOverlayLevelAboveLabels };
// UNDOCUMENTED: the numbers.
typedef NS_OPTIONS(NSInteger, MKMapFeatureOptions) {
  MKMapFeatureOptionPhysicalFeatures = 1 << 0,
  MKMapFeatureOptionPointsOfInterest = 1 << 1,
  MKMapFeatureOptionTerritories = 1 << 2,
};
@protocol MKMapViewDelegate <NSObject>
@optional
- (void)mapView:(MKMapView *)mapView regionWillChangeAnimated:(BOOL)animated;
- (void)mapView:(MKMapView *)mapView regionDidChangeAnimated:(BOOL)animated;
- (void)mapViewDidChangeVisibleRegion:(MKMapView *)mapView;
- (void)mapViewWillStartLoadingMap:(MKMapView *)mapView;
- (void)mapViewDidFinishLoadingMap:(MKMapView *)mapView;
- (void)mapViewDidFailLoadingMap:(MKMapView *)mapView withError:(NSError *)error;
- (void)mapViewWillStartRenderingMap:(MKMapView *)mapView;
- (void)mapViewDidFinishRenderingMap:(MKMapView *)mapView fullyRendered:(BOOL)fullyRendered;
- (nullable MKAnnotationView *)mapView:(MKMapView *)mapView viewForAnnotation:(id<MKAnnotation>)annotation;
- (void)mapView:(MKMapView *)mapView didAddAnnotationViews:(NSArray<MKAnnotationView *> *)views;
- (void)mapView:(MKMapView *)mapView
                   annotationView:(MKAnnotationView *)view
    calloutAccessoryControlTapped:(UIControl *)control;
- (void)mapView:(MKMapView *)mapView didSelectAnnotationView:(MKAnnotationView *)view;
- (void)mapView:(MKMapView *)mapView didDeselectAnnotationView:(MKAnnotationView *)view;
- (void)mapView:(MKMapView *)mapView didUpdateUserLocation:(MKUserLocation *)userLocation;
- (void)mapView:(MKMapView *)mapView didFailToLocateUserWithError:(NSError *)error;
- (MKOverlayRenderer *)mapView:(MKMapView *)mapView rendererForOverlay:(id<MKOverlay>)overlay;
- (void)mapView:(MKMapView *)mapView didAddOverlayRenderers:(NSArray<MKOverlayRenderer *> *)renderers;
- (void)mapViewWillStartLocatingUser:(MKMapView *)mapView;
- (void)mapViewDidStopLocatingUser:(MKMapView *)mapView;
- (void)mapView:(MKMapView *)mapView didChangeUserTrackingMode:(MKUserTrackingMode)mode animated:(BOOL)animated;
- (MKClusterAnnotation *)mapView:(MKMapView *)mapView
    clusterAnnotationForMemberAnnotations:(NSArray<id<MKAnnotation>> *)memberAnnotations;
- (void)mapView:(MKMapView *)mapView
        annotationView:(MKAnnotationView *)view
    didChangeDragState:(MKAnnotationViewDragState)newState
          fromOldState:(MKAnnotationViewDragState)oldState;
- (void)mapView:(MKMapView *)mapView didSelectAnnotation:(id<MKAnnotation>)annotation NS_SWIFT_NAME(mapView(_:didSelect:));
- (void)mapView:(MKMapView *)mapView didDeselectAnnotation:(id<MKAnnotation>)annotation NS_SWIFT_NAME(mapView(_:didDeselect:));
- (nullable MKSelectionAccessory *)mapView:(MKMapView *)mapView selectionAccessoryForAnnotation:(id<MKAnnotation>)annotation NS_SWIFT_NAME(mapView(_:selectionAccessoryFor:));
@end
@interface MKMapView : UIView
@property (nonatomic, weak, nullable) id<MKMapViewDelegate> delegate;
@property (nonatomic) MKMapType mapType;
@property (nonatomic, copy) MKMapConfiguration *preferredConfiguration;
@property (nonatomic, copy) MKMapCamera *camera;
- (void)setCamera:(MKMapCamera *)camera animated:(BOOL)animated;
@property (nonatomic, copy, nullable) MKMapCameraBoundary *cameraBoundary;
- (void)setCameraBoundary:(nullable MKMapCameraBoundary *)cameraBoundary animated:(BOOL)animated;
@property (nonatomic, copy, null_resettable) MKMapCameraZoomRange *cameraZoomRange;
- (void)setCameraZoomRange:(nullable MKMapCameraZoomRange *)cameraZoomRange animated:(BOOL)animated;
@property (nonatomic, copy, nullable) MKPointOfInterestFilter *pointOfInterestFilter;
@property (nonatomic) BOOL showsPointsOfInterest;
@property (nonatomic) MKMapFeatureOptions selectableMapFeatures;
@property (nonatomic) MKCoordinateRegion region;
- (void)setRegion:(MKCoordinateRegion)region animated:(BOOL)animated;
@property (nonatomic) CLLocationCoordinate2D centerCoordinate;
- (void)setCenterCoordinate:(CLLocationCoordinate2D)coordinate animated:(BOOL)animated;
- (MKCoordinateRegion)regionThatFits:(MKCoordinateRegion)region;
@property (nonatomic) MKMapRect visibleMapRect;
- (void)setVisibleMapRect:(MKMapRect)mapRect animated:(BOOL)animate;
- (void)setVisibleMapRect:(MKMapRect)mapRect edgePadding:(UIEdgeInsets)insets animated:(BOOL)animate;
- (MKMapRect)mapRectThatFits:(MKMapRect)mapRect;
- (MKMapRect)mapRectThatFits:(MKMapRect)mapRect edgePadding:(UIEdgeInsets)insets;
- (CGRect)convertRegion:(MKCoordinateRegion)region toRectToView:(nullable UIView *)view;
- (MKCoordinateRegion)convertRect:(CGRect)rect toRegionFromView:(nullable UIView *)view;
- (CGPoint)convertCoordinate:(CLLocationCoordinate2D)coordinate toPointToView:(nullable UIView *)view;
- (CLLocationCoordinate2D)convertPoint:(CGPoint)point toCoordinateFromView:(nullable UIView *)view;
@property (nonatomic, getter=isZoomEnabled) BOOL zoomEnabled;
@property (nonatomic, getter=isScrollEnabled) BOOL scrollEnabled;
@property (nonatomic, getter=isRotateEnabled) BOOL rotateEnabled;
@property (nonatomic, getter=isPitchEnabled) BOOL pitchEnabled;
@property (nonatomic) BOOL showsCompass;
@property (nonatomic) BOOL showsScale;
@property (nonatomic) MKFeatureVisibility pitchButtonVisibility;
@property (nonatomic) BOOL showsUserTrackingButton, showsPitchControl, showsZoomControls;
@property (nonatomic) BOOL showsTraffic;
@property (nonatomic) BOOL showsBuildings;
@property (nonatomic) BOOL showsUserLocation;
@property (nonatomic, readonly) MKUserLocation *userLocation;
@property (nonatomic, readonly, getter=isUserLocationVisible) BOOL userLocationVisible;
@property (nonatomic) MKUserTrackingMode userTrackingMode;
- (void)setUserTrackingMode:(MKUserTrackingMode)mode animated:(BOOL)animated;
- (void)addAnnotation:(id<MKAnnotation>)annotation;
- (void)addAnnotations:(NSArray<id<MKAnnotation>> *)annotations;
- (void)removeAnnotation:(id<MKAnnotation>)annotation;
- (void)removeAnnotations:(NSArray<id<MKAnnotation>> *)annotations;
@property (nonatomic, readonly) NSArray<id<MKAnnotation>> *annotations;
- (NSSet<id<MKAnnotation>> *)annotationsInMapRect:(MKMapRect)mapRect NS_SWIFT_NAME(annotations(in:));
@property (nonatomic, readonly) CGRect annotationVisibleRect;
- (nullable MKAnnotationView *)viewForAnnotation:(id<MKAnnotation>)annotation;
- (nullable MKAnnotationView *)dequeueReusableAnnotationViewWithIdentifier:(NSString *)identifier;
- (MKAnnotationView *)dequeueReusableAnnotationViewWithIdentifier:(NSString *)identifier
                                                    forAnnotation:(id<MKAnnotation>)annotation;
- (void)registerClass:(nullable Class)viewClass forAnnotationViewWithReuseIdentifier:(NSString *)identifier;
- (void)selectAnnotation:(id<MKAnnotation>)annotation animated:(BOOL)animated;
- (void)deselectAnnotation:(nullable id<MKAnnotation>)annotation animated:(BOOL)animated;
@property (nonatomic, copy) NSArray<id<MKAnnotation>> *selectedAnnotations;
- (void)showAnnotations:(NSArray<id<MKAnnotation>> *)annotations animated:(BOOL)animated;
- (void)addOverlay:(id<MKOverlay>)overlay NS_SWIFT_NAME(addOverlay(_:));
- (void)addOverlay:(id<MKOverlay>)overlay level:(MKOverlayLevel)level NS_SWIFT_NAME(addOverlay(_:level:));
- (void)addOverlays:(NSArray<id<MKOverlay>> *)overlays NS_SWIFT_NAME(addOverlays(_:));
- (void)addOverlays:(NSArray<id<MKOverlay>> *)overlays level:(MKOverlayLevel)level NS_SWIFT_NAME(addOverlays(_:level:));
- (NSArray<id<MKOverlay>> *)overlaysInLevel:(MKOverlayLevel)level NS_SWIFT_NAME(overlays(in:));
- (void)insertOverlay:(id<MKOverlay>)overlay atIndex:(NSUInteger)index NS_SWIFT_NAME(insertOverlay(_:at:));
- (void)insertOverlay:(id<MKOverlay>)overlay atIndex:(NSUInteger)index level:(MKOverlayLevel)level NS_SWIFT_NAME(insertOverlay(_:at:level:));
- (void)insertOverlay:(id<MKOverlay>)overlay aboveOverlay:(id<MKOverlay>)sibling NS_SWIFT_NAME(insertOverlay(_:above:));
- (void)insertOverlay:(id<MKOverlay>)overlay belowOverlay:(id<MKOverlay>)sibling NS_SWIFT_NAME(insertOverlay(_:below:));
- (void)exchangeOverlay:(id<MKOverlay>)overlay1 withOverlay:(id<MKOverlay>)overlay2 NS_SWIFT_NAME(exchangeOverlay(_:with:));
- (void)exchangeOverlayAtIndex:(NSUInteger)index1 withOverlayAtIndex:(NSUInteger)index2 NS_SWIFT_NAME(exchangeOverlay(at:withOverlayAt:));
- (void)removeOverlay:(id<MKOverlay>)overlay NS_SWIFT_NAME(removeOverlay(_:));
- (void)removeOverlays:(NSArray<id<MKOverlay>> *)overlays NS_SWIFT_NAME(removeOverlays(_:));
@property (nonatomic, readonly) NSArray<id<MKOverlay>> *overlays;
- (nullable MKOverlayRenderer *)rendererForOverlay:(id<MKOverlay>)overlay;
@end

// ---- Places and routes ----
FOUNDATION_EXPORT NSErrorDomain const MKErrorDomain;
typedef NS_ENUM(NSUInteger, MKErrorCode) {
  MKErrorUnknown = 1,
  MKErrorServerFailure,
  MKErrorLoadingThrottled,
  MKErrorPlacemarkNotFound,
  MKErrorDirectionsNotFound,
  MKErrorDecodingFailed,
};
@interface MKPlacemark : CLPlacemark <MKAnnotation>
- (instancetype)initWithCoordinate:(CLLocationCoordinate2D)coordinate;
- (instancetype)initWithCoordinate:(CLLocationCoordinate2D)coordinate
                 addressDictionary:(nullable NSDictionary<NSString *, id> *)addressDictionary;
- (instancetype)initWithCoordinate:(CLLocationCoordinate2D)coordinate postalAddress:(CNPostalAddress *)postalAddress;
@property (nonatomic, readonly, nullable) NSString *countryCode;
@end
FOUNDATION_EXPORT NSString *const MKLaunchOptionsDirectionsModeKey, *const MKLaunchOptionsMapTypeKey,
    *const MKLaunchOptionsMapCenterKey, *const MKLaunchOptionsMapSpanKey, *const MKLaunchOptionsDirectionsModeDriving,
    *const MKLaunchOptionsDirectionsModeWalking, *const MKLaunchOptionsDirectionsModeDefault;
FOUNDATION_EXPORT NSString *const MKLaunchOptionsCameraKey, *const MKLaunchOptionsShowsTrafficKey,
    *const MKLaunchOptionsDirectionsModeTransit, *const MKLaunchOptionsDirectionsModeCycling;
FOUNDATION_EXPORT NSString *const MKMapItemTypeIdentifier, *const MKMapViewDefaultClusterAnnotationViewReuseIdentifier;
FOUNDATION_EXPORT NSNotificationName const MKAnnotationCalloutInfoDidChangeNotification;
typedef NSString *MKPointOfInterestCategory NS_TYPED_ENUM;
FOUNDATION_EXPORT MKPointOfInterestCategory const MKPointOfInterestCategoryAirport;
FOUNDATION_EXPORT MKPointOfInterestCategory const MKPointOfInterestCategoryAmusementPark;
FOUNDATION_EXPORT MKPointOfInterestCategory const MKPointOfInterestCategoryAquarium;
FOUNDATION_EXPORT MKPointOfInterestCategory const MKPointOfInterestCategoryATM NS_SWIFT_NAME(atm);
FOUNDATION_EXPORT MKPointOfInterestCategory const MKPointOfInterestCategoryBakery;
FOUNDATION_EXPORT MKPointOfInterestCategory const MKPointOfInterestCategoryBank;
FOUNDATION_EXPORT MKPointOfInterestCategory const MKPointOfInterestCategoryBeach;
FOUNDATION_EXPORT MKPointOfInterestCategory const MKPointOfInterestCategoryBrewery;
FOUNDATION_EXPORT MKPointOfInterestCategory const MKPointOfInterestCategoryCafe;
FOUNDATION_EXPORT MKPointOfInterestCategory const MKPointOfInterestCategoryCampground;
FOUNDATION_EXPORT MKPointOfInterestCategory const MKPointOfInterestCategoryCarRental;
FOUNDATION_EXPORT MKPointOfInterestCategory const MKPointOfInterestCategoryEVCharger;
FOUNDATION_EXPORT MKPointOfInterestCategory const MKPointOfInterestCategoryFireStation;
FOUNDATION_EXPORT MKPointOfInterestCategory const MKPointOfInterestCategoryFitnessCenter;
FOUNDATION_EXPORT MKPointOfInterestCategory const MKPointOfInterestCategoryFoodMarket;
FOUNDATION_EXPORT MKPointOfInterestCategory const MKPointOfInterestCategoryGasStation;
FOUNDATION_EXPORT MKPointOfInterestCategory const MKPointOfInterestCategoryHospital;
FOUNDATION_EXPORT MKPointOfInterestCategory const MKPointOfInterestCategoryHotel;
FOUNDATION_EXPORT MKPointOfInterestCategory const MKPointOfInterestCategoryLaundry;
FOUNDATION_EXPORT MKPointOfInterestCategory const MKPointOfInterestCategoryLibrary;
FOUNDATION_EXPORT MKPointOfInterestCategory const MKPointOfInterestCategoryMarina;
FOUNDATION_EXPORT MKPointOfInterestCategory const MKPointOfInterestCategoryMovieTheater;
FOUNDATION_EXPORT MKPointOfInterestCategory const MKPointOfInterestCategoryMuseum;
FOUNDATION_EXPORT MKPointOfInterestCategory const MKPointOfInterestCategoryNationalPark;
FOUNDATION_EXPORT MKPointOfInterestCategory const MKPointOfInterestCategoryNightlife;
FOUNDATION_EXPORT MKPointOfInterestCategory const MKPointOfInterestCategoryPark;
FOUNDATION_EXPORT MKPointOfInterestCategory const MKPointOfInterestCategoryParking;
FOUNDATION_EXPORT MKPointOfInterestCategory const MKPointOfInterestCategoryPharmacy;
FOUNDATION_EXPORT MKPointOfInterestCategory const MKPointOfInterestCategoryPolice;
FOUNDATION_EXPORT MKPointOfInterestCategory const MKPointOfInterestCategoryPostOffice;
FOUNDATION_EXPORT MKPointOfInterestCategory const MKPointOfInterestCategoryPublicTransport;
FOUNDATION_EXPORT MKPointOfInterestCategory const MKPointOfInterestCategoryRestaurant;
FOUNDATION_EXPORT MKPointOfInterestCategory const MKPointOfInterestCategoryRestroom;
FOUNDATION_EXPORT MKPointOfInterestCategory const MKPointOfInterestCategorySchool;
FOUNDATION_EXPORT MKPointOfInterestCategory const MKPointOfInterestCategoryStadium;
FOUNDATION_EXPORT MKPointOfInterestCategory const MKPointOfInterestCategoryStore;
FOUNDATION_EXPORT MKPointOfInterestCategory const MKPointOfInterestCategoryTheater;
FOUNDATION_EXPORT MKPointOfInterestCategory const MKPointOfInterestCategoryUniversity;
FOUNDATION_EXPORT MKPointOfInterestCategory const MKPointOfInterestCategoryWinery;
FOUNDATION_EXPORT MKPointOfInterestCategory const MKPointOfInterestCategoryZoo;
FOUNDATION_EXPORT MKPointOfInterestCategory const MKPointOfInterestCategoryAirportTerminal;
FOUNDATION_EXPORT MKPointOfInterestCategory const MKPointOfInterestCategoryAnimalService;
FOUNDATION_EXPORT MKPointOfInterestCategory const MKPointOfInterestCategoryAutomotiveDealership;
FOUNDATION_EXPORT MKPointOfInterestCategory const MKPointOfInterestCategoryAutomotiveRepair;
FOUNDATION_EXPORT MKPointOfInterestCategory const MKPointOfInterestCategoryBaseball;
FOUNDATION_EXPORT MKPointOfInterestCategory const MKPointOfInterestCategoryBasketball;
FOUNDATION_EXPORT MKPointOfInterestCategory const MKPointOfInterestCategoryBeauty;
FOUNDATION_EXPORT MKPointOfInterestCategory const MKPointOfInterestCategoryBowling;
FOUNDATION_EXPORT MKPointOfInterestCategory const MKPointOfInterestCategoryCastle;
FOUNDATION_EXPORT MKPointOfInterestCategory const MKPointOfInterestCategoryCommercialVehicleDealership;
FOUNDATION_EXPORT MKPointOfInterestCategory const MKPointOfInterestCategoryConventionCenter;
FOUNDATION_EXPORT MKPointOfInterestCategory const MKPointOfInterestCategoryDistillery;
FOUNDATION_EXPORT MKPointOfInterestCategory const MKPointOfInterestCategoryFairground;
FOUNDATION_EXPORT MKPointOfInterestCategory const MKPointOfInterestCategoryFishing;
FOUNDATION_EXPORT MKPointOfInterestCategory const MKPointOfInterestCategoryFortress;
FOUNDATION_EXPORT MKPointOfInterestCategory const MKPointOfInterestCategoryGoKart;
FOUNDATION_EXPORT MKPointOfInterestCategory const MKPointOfInterestCategoryGolf;
FOUNDATION_EXPORT MKPointOfInterestCategory const MKPointOfInterestCategoryHiking;
FOUNDATION_EXPORT MKPointOfInterestCategory const MKPointOfInterestCategoryInformationBooth;
FOUNDATION_EXPORT MKPointOfInterestCategory const MKPointOfInterestCategoryKayaking;
FOUNDATION_EXPORT MKPointOfInterestCategory const MKPointOfInterestCategoryLandmark;
FOUNDATION_EXPORT MKPointOfInterestCategory const MKPointOfInterestCategoryMailbox;
FOUNDATION_EXPORT MKPointOfInterestCategory const MKPointOfInterestCategoryMiniGolf;
FOUNDATION_EXPORT MKPointOfInterestCategory const MKPointOfInterestCategoryMotorbikeDealership;
FOUNDATION_EXPORT MKPointOfInterestCategory const MKPointOfInterestCategoryMusicVenue;
FOUNDATION_EXPORT MKPointOfInterestCategory const MKPointOfInterestCategoryNationalMonument;
FOUNDATION_EXPORT MKPointOfInterestCategory const MKPointOfInterestCategoryPicnicArea;
FOUNDATION_EXPORT MKPointOfInterestCategory const MKPointOfInterestCategoryPlanetarium;
FOUNDATION_EXPORT MKPointOfInterestCategory const MKPointOfInterestCategoryRVPark;
FOUNDATION_EXPORT MKPointOfInterestCategory const MKPointOfInterestCategoryRangerStation;
FOUNDATION_EXPORT MKPointOfInterestCategory const MKPointOfInterestCategoryRestArea;
FOUNDATION_EXPORT MKPointOfInterestCategory const MKPointOfInterestCategoryRockClimbing;
FOUNDATION_EXPORT MKPointOfInterestCategory const MKPointOfInterestCategoryScenicView;
FOUNDATION_EXPORT MKPointOfInterestCategory const MKPointOfInterestCategorySkatePark;
FOUNDATION_EXPORT MKPointOfInterestCategory const MKPointOfInterestCategorySkating;
FOUNDATION_EXPORT MKPointOfInterestCategory const MKPointOfInterestCategorySkiing;
FOUNDATION_EXPORT MKPointOfInterestCategory const MKPointOfInterestCategorySoccer;
FOUNDATION_EXPORT MKPointOfInterestCategory const MKPointOfInterestCategorySpa;
FOUNDATION_EXPORT MKPointOfInterestCategory const MKPointOfInterestCategorySurfing;
FOUNDATION_EXPORT MKPointOfInterestCategory const MKPointOfInterestCategorySwimming;
FOUNDATION_EXPORT MKPointOfInterestCategory const MKPointOfInterestCategoryTennis;
FOUNDATION_EXPORT MKPointOfInterestCategory const MKPointOfInterestCategoryTicketOffice;
FOUNDATION_EXPORT MKPointOfInterestCategory const MKPointOfInterestCategoryVisitorCenter;
FOUNDATION_EXPORT MKPointOfInterestCategory const MKPointOfInterestCategoryVolleyball;
NS_SWIFT_NAME(MKMapItem.Identifier)
@interface MKMapItemIdentifier : NSObject <NSSecureCoding, NSCopying>
- (nullable instancetype)initWithIdentifierString:(NSString *)string NS_SWIFT_NAME(init(rawValue:));
@property (nonatomic, readonly) NSString *identifierString NS_SWIFT_NAME(rawValue);
@end
@interface MKMapItem : NSObject <NSSecureCoding>
- (instancetype)initWithLocation:(CLLocation *)location address:(nullable MKAddress *)address;
@property (nonatomic, readonly) CLLocation *location;
@property (nonatomic, readonly, nullable) MKAddress *address;
@property (nonatomic, readonly, nullable) MKAddressRepresentations *addressRepresentations;
@property (nonatomic, readonly, nullable) MKMapItemIdentifier *identifier;
@property (nonatomic, readonly) NSSet<MKMapItemIdentifier *> *alternateIdentifiers;
@property (nonatomic, copy, nullable) MKPointOfInterestCategory pointOfInterestCategory;
@property (nonatomic, copy, nullable) NSTimeZone *timeZone;
@property (nonatomic, readonly) MKPlacemark *placemark;
@property (nonatomic, readonly) BOOL isCurrentLocation;
@property (nonatomic, copy, nullable) NSString *name;
@property (nonatomic, copy, nullable) NSString *phoneNumber;
@property (nonatomic, nullable) NSURL *url;
- (instancetype)initWithPlacemark:(MKPlacemark *)placemark;
+ (MKMapItem *)mapItemForCurrentLocation;
- (BOOL)openInMapsWithLaunchOptions:(nullable NSDictionary<NSString *, id> *)launchOptions;
+ (BOOL)openMapsWithItems:(NSArray<MKMapItem *> *)mapItems
            launchOptions:(nullable NSDictionary<NSString *, id> *)launchOptions;
- (void)openInMapsWithLaunchOptions:(nullable NSDictionary<NSString *, id> *)launchOptions
                  completionHandler:(void (^_Nullable)(BOOL success))completion;
- (void)openInMapsWithLaunchOptions:(nullable NSDictionary<NSString *, id> *)launchOptions
                          fromScene:(nullable UIScene *)scene
                  completionHandler:(void (^_Nullable)(BOOL success))completion NS_SWIFT_NAME(openInMaps(launchOptions:from:completionHandler:));
+ (void)openMapsWithItems:(NSArray<MKMapItem *> *)mapItems
            launchOptions:(nullable NSDictionary<NSString *, id> *)launchOptions
        completionHandler:(void (^_Nullable)(BOOL success))completion;
+ (void)openMapsWithItems:(NSArray<MKMapItem *> *)mapItems
            launchOptions:(nullable NSDictionary<NSString *, id> *)launchOptions
                fromScene:(nullable UIScene *)scene
        completionHandler:(void (^_Nullable)(BOOL success))completion NS_SWIFT_NAME(openMaps(with:launchOptions:from:completionHandler:));
@end
NS_ASSUME_NONNULL_END
#import <MapKit/MKMapConfiguration.h>
#import <MapKit/MKAddress.h>
#import <MapKit/MKLocalSearch.h>
#import <MapKit/MKDirections.h>
#import <MapKit/MKMapSnapshotter.h>
#import <MapKit/MKLookAround.h>
#import <MapKit/MKMapFeatures.h>
#import <MapKit/MKControls.h>
#import <MapKit/MKGeoJSON.h>
#import <MapKit/MKDistanceFormatter.h>
#endif
