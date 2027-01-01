#import <MapKit/MapKit.h>
#import "ApxSystem_Private.h"
#include <math.h>

static inline MKMapPoint apx_middle(MKMapRect r) {
  return (MKMapPoint){r.origin.x + r.size.width / 2, r.origin.y + r.size.height / 2};
}
MKMapRect apx_rect_of_region(MKCoordinateRegion region);
double apx_metres_between(CLLocationCoordinate2D a, CLLocationCoordinate2D b);
NSError *apx_map_error(MKErrorCode code);

// ---- How a map is looked at ----
typedef struct {
  MKMapPoint middle;  // of the view
  double scale;       // map points per point of the view
  double heading;     // degrees: what is up in the view
  CGSize size;
} ApxSight;
CGPoint apx_sight_spin(ApxSight s, CGPoint v, BOOL back);  // turns a vector of the map to the view's, or back
double apx_sight_turn(ApxSight s, double x);  // the world goes on to both sides: what brings x to the copy nearest to the middle
CGPoint apx_sight_place(ApxSight s, MKMapPoint p);
MKMapPoint apx_sight_point(ApxSight s, CGPoint p);
MKMapRect apx_sight_rect(ApxSight s);  // the smallest upright rectangle around what is seen
ApxSight apx_sight_fit(MKMapRect r, CGSize size, UIEdgeInsets insets);  // all of r is seen, north is up
BOOL apx_sight_ok(ApxSight s);  // NO after a null rectangle or a number that is none: loops over what is seen would not end
double apx_sight_distance(ApxSight s);  // of the camera, in metres
double apx_scale_of_distance(double metres, CLLocationDegrees latitude, double height);
typedef struct { BOOL dark, plain, muted; } ApxGroundLook;  // plain: without lines
void apx_draw_ground(CGContextRef context, ApxSight s, ApxGroundLook look);
// The map's own places that are seen, drawn as dots with their names.
void apx_draw_places(CGContextRef context, ApxSight s, ApxGroundLook look, MKPointOfInterestFilter *filter);

// ---- What the control command `map` says there is ----
typedef NS_ENUM(NSInteger, ApxPlaceKind) { ApxPlacePOI, ApxPlaceAddress, ApxPlacePhysical, ApxPlaceTerritory };
@interface MKMapItem ()
@property (nonatomic) ApxPlaceKind _apxKind;
@property (nonatomic) BOOL _apxCanLook;  // there is a Look Around scene
- (MKMapItem *)_apxCopy;
- (BOOL)_apxHasWords:(NSArray<NSString *> *)words;
@end
NSArray<MKMapItem *> *apx_map_places(void);  // nil: nobody has said anything, so there is no service
BOOL apx_map_shows(MKMapItem *place, MKPointOfInterestFilter *filter);  // on the map itself
NSString *apx_category_title(MKPointOfInterestCategory category);
NSArray<MKPointOfInterestCategory> *apx_categories(void);
NSArray<NSString *> *apx_words(NSString *text);  // without cases and accents
NSArray<MKMapItem *> *apx_nearest(NSArray<MKMapItem *> *places, CLLocationCoordinate2D to);
UIColor *apx_category_color(MKPointOfInterestCategory category);
UIImage *apx_category_image(MKPointOfInterestCategory category, CGFloat side);
@class ApxRoute;
NSArray<MKRoute *> *apx_map_routes(CLLocationCoordinate2D from, CLLocationCoordinate2D to, MKDirectionsTransportType type);  // nil as above
extern NSString *const ApxMapSaid;  // a notification: the command said something else

@interface MKMapFeatureAnnotation ()
- (instancetype)_initApxPlace:(MKMapItem *)place __attribute__((objc_method_family(init)));
@property (nonatomic, readonly) MKMapItem *_apxPlace;
@end
@interface MKClusterAnnotation ()
- (void)_apxRecenter;  // its members have moved
@end
@interface MKIconStyle ()
- (instancetype)_initApxCategory:(MKPointOfInterestCategory)category __attribute__((objc_method_family(init)));
@end
@interface MKLookAroundScene ()
- (instancetype)_initApxPlace:(MKMapItem *)place __attribute__((objc_method_family(init)));
@property (nonatomic, readonly) MKMapItem *_apxPlace;
@end
typedef NS_ENUM(NSInteger, ApxDetailWay) { ApxDetailAutomatic, ApxDetailCallout, ApxDetailSheet, ApxDetailMaps };
@interface MKSelectionAccessory ()
@property (nonatomic) ApxDetailWay _apxWay;
@property (nonatomic) BOOL _apxIsCompact;
@property (nonatomic, weak) UIViewController *_apxFrom;
@end
UIView *apx_place_view(MKMapItem *place, BOOL compact);  // what is known of a place, as text

@interface MKUserLocation ()
@property (nonatomic, readwrite, getter=isUpdating) BOOL updating;
@property (readwrite, nonatomic) CLLocation *location;
@property (readwrite, nonatomic) CLHeading *heading;
@end
@interface MKAnnotationView ()
@property (nonatomic, readwrite) UIView *apxCallout;
@property (nonatomic, weak, readwrite) MKAnnotationView *clusterAnnotationView;
@property (nonatomic, weak) MKMapView *_apxMap;
- (void)_apxStacked;  // selected or not, it lies by its priority
@end
@interface MKMapView ()
- (ApxSight)_apxSight;
- (void)_apxZoom:(double)factor;  // about the middle, with the delegate told
- (void)_apxAttach:(UIView *)control;  // told by -_apxMapMoved:, until it goes away
- (void)_apxView:(MKAnnotationView *)view dragged:(MKAnnotationViewDragState)now from:(MKAnnotationViewDragState)old;
- (void)_apxViewsChanged;  // priorities or clusters
@end
@interface UIView (ApxMapControl)
- (void)_apxMapMoved:(MKMapView *)map;
@end
@interface MKOverlayRenderer ()
@property (nonatomic, weak) UIView *_apxGround;
- (void)_apxDrawInContext:(CGContextRef)context mapRect:(MKMapRect)mapRect zoomScale:(MKZoomScale)zoomScale
                   origin:(MKMapPoint)origin turn:(double)turn scale:(double)scale;
@end
@interface MKMultiPoint ()
+ (instancetype)apxPoints:(const MKMapPoint *)points count:(NSUInteger)count;
@end
@interface MKPolyline ()
- (MKMapPoint)_apxPointAt:(double)part;  // from 0 to 1
@end
