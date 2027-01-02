#ifndef APX_MKMAPCONFIGURATION_H
#define APX_MKMAPCONFIGURATION_H
#import <MapKit/MapKit.h>
NS_ASSUME_NONNULL_BEGIN
// How a map looks, what it shows, and from where one looks at it.
@interface MKPointOfInterestFilter : NSObject <NSSecureCoding, NSCopying>
@property (class, nonatomic, readonly) MKPointOfInterestFilter *filterIncludingAllCategories NS_SWIFT_NAME(includingAll);
@property (class, nonatomic, readonly) MKPointOfInterestFilter *filterExcludingAllCategories NS_SWIFT_NAME(excludingAll);
- (instancetype)initIncludingCategories:(NSArray<MKPointOfInterestCategory> *)categories NS_DESIGNATED_INITIALIZER NS_SWIFT_NAME(init(including:));
- (instancetype)initExcludingCategories:(NSArray<MKPointOfInterestCategory> *)categories NS_DESIGNATED_INITIALIZER NS_SWIFT_NAME(init(excluding:));
- (instancetype)init NS_UNAVAILABLE;
- (BOOL)includesCategory:(MKPointOfInterestCategory)category NS_SWIFT_NAME(includes(_:));
- (BOOL)excludesCategory:(MKPointOfInterestCategory)category NS_SWIFT_NAME(excludes(_:));
@end
typedef NS_ENUM(NSInteger, MKMapElevationStyle) { MKMapElevationStyleFlat, MKMapElevationStyleRealistic } NS_SWIFT_NAME(MKMapConfiguration.ElevationStyle);
@interface MKMapConfiguration : NSObject <NSSecureCoding, NSCopying>
- (instancetype)init NS_UNAVAILABLE;
@property (nonatomic) MKMapElevationStyle elevationStyle;
@end
@class MKStandardMapConfiguration;
typedef NS_ENUM(NSInteger, MKStandardMapEmphasisStyle) { MKStandardMapEmphasisStyleDefault, MKStandardMapEmphasisStyleMuted } NS_SWIFT_NAME(MKStandardMapConfiguration.EmphasisStyle);
@interface MKStandardMapConfiguration : MKMapConfiguration
- (instancetype)init;
- (instancetype)initWithElevationStyle:(MKMapElevationStyle)elevationStyle;
- (instancetype)initWithElevationStyle:(MKMapElevationStyle)elevationStyle emphasisStyle:(MKStandardMapEmphasisStyle)emphasisStyle;
- (instancetype)initWithEmphasisStyle:(MKStandardMapEmphasisStyle)emphasisStyle;
@property (nonatomic) MKStandardMapEmphasisStyle emphasisStyle;
@property (nonatomic, copy, nullable) MKPointOfInterestFilter *pointOfInterestFilter;
@property (nonatomic) BOOL showsTraffic;
@end
@interface MKHybridMapConfiguration : MKMapConfiguration
- (instancetype)init;
- (instancetype)initWithElevationStyle:(MKMapElevationStyle)elevationStyle;
@property (nonatomic, copy, nullable) MKPointOfInterestFilter *pointOfInterestFilter;
@property (nonatomic) BOOL showsTraffic;
@end
@interface MKImageryMapConfiguration : MKMapConfiguration
- (instancetype)init;
- (instancetype)initWithElevationStyle:(MKMapElevationStyle)elevationStyle;
@end
@interface MKMapCamera : NSObject <NSSecureCoding, NSCopying>
@property (nonatomic) CLLocationCoordinate2D centerCoordinate;
@property (nonatomic) CLLocationDistance centerCoordinateDistance;
@property (nonatomic) CLLocationDirection heading;
@property (nonatomic) CGFloat pitch;
@property (nonatomic) CLLocationDistance altitude;
+ (instancetype)camera;
+ (instancetype)cameraLookingAtCenterCoordinate:(CLLocationCoordinate2D)centerCoordinate
                              fromEyeCoordinate:(CLLocationCoordinate2D)eyeCoordinate
                                    eyeAltitude:(CLLocationDistance)eyeAltitude NS_SWIFT_NAME(init(lookingAtCenter:fromEyeCoordinate:eyeAltitude:));
+ (instancetype)cameraLookingAtCenterCoordinate:(CLLocationCoordinate2D)centerCoordinate
                                   fromDistance:(CLLocationDistance)distance
                                          pitch:(CGFloat)pitch
                                        heading:(CLLocationDirection)heading NS_SWIFT_NAME(init(lookingAtCenter:fromDistance:pitch:heading:));
+ (instancetype)cameraLookingAtMapItem:(MKMapItem *)mapItem
                           forViewSize:(CGSize)viewSize
                            allowPitch:(BOOL)allowPitch NS_SWIFT_NAME(init(lookingAt:forViewSize:allowPitch:));
@end
NS_SWIFT_NAME(MKMapView.CameraBoundary)
@interface MKMapCameraBoundary : NSObject <NSSecureCoding, NSCopying>
- (nullable instancetype)initWithMapRect:(MKMapRect)mapRect NS_DESIGNATED_INITIALIZER;
- (nullable instancetype)initWithCoordinateRegion:(MKCoordinateRegion)region NS_DESIGNATED_INITIALIZER;
- (nullable instancetype)initWithCoder:(NSCoder *)coder NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;
@property (nonatomic, readonly) MKMapRect mapRect;
@property (nonatomic, readonly) MKCoordinateRegion region;
@end
FOUNDATION_EXPORT const CLLocationDistance MKMapCameraZoomDefault;  // no limit
NS_SWIFT_NAME(MKMapView.CameraZoomRange)
@interface MKMapCameraZoomRange : NSObject <NSSecureCoding, NSCopying>
- (nullable instancetype)initWithMinCenterCoordinateDistance:(CLLocationDistance)minDistance
                                 maxCenterCoordinateDistance:(CLLocationDistance)maxDistance NS_DESIGNATED_INITIALIZER;
- (nullable instancetype)initWithMinCenterCoordinateDistance:(CLLocationDistance)minDistance NS_SWIFT_NAME(init(minCenterCoordinateDistance:));
- (nullable instancetype)initWithMaxCenterCoordinateDistance:(CLLocationDistance)maxDistance NS_SWIFT_NAME(init(maxCenterCoordinateDistance:));
- (instancetype)init NS_UNAVAILABLE;
@property (nonatomic, readonly) CLLocationDistance minCenterCoordinateDistance, maxCenterCoordinateDistance;
@end
NS_ASSUME_NONNULL_END
#endif
