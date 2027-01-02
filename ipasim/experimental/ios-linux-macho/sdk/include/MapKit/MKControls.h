#ifndef APX_MKCONTROLS_H
#define APX_MKCONTROLS_H
#import <MapKit/MapKit.h>
NS_ASSUME_NONNULL_BEGIN
// Views beside a map that show and change how it lies. They follow the map until it goes away.
@class MKScaleView;
typedef NS_ENUM(NSInteger, MKScaleViewAlignment) { MKScaleViewAlignmentLeading, MKScaleViewAlignmentTrailing, MKScaleViewAlignmentCenter } NS_SWIFT_NAME(MKScaleView.Alignment);
@interface MKScaleView : UIView
+ (instancetype)scaleViewWithMapView:(nullable MKMapView *)mapView;
@property (nonatomic, weak, nullable) MKMapView *mapView;
@property (nonatomic) MKFeatureVisibility scaleVisibility;
@property (nonatomic) MKScaleViewAlignment legendAlignment;
@end
@interface MKCompassButton : UIView
+ (instancetype)compassButtonWithMapView:(nullable MKMapView *)mapView;
@property (nonatomic, weak, nullable) MKMapView *mapView;
@property (nonatomic) MKFeatureVisibility compassVisibility;
@end
@interface MKZoomControl : UIView
+ (instancetype)zoomControlWithMapView:(nullable MKMapView *)mapView;
@property (nonatomic, weak, nullable) MKMapView *mapView;
@end
@interface MKPitchControl : UIView
+ (instancetype)pitchControlWithMapView:(nullable MKMapView *)mapView;
@property (nonatomic, weak, nullable) MKMapView *mapView;
@end
@interface MKUserTrackingButton : UIView
+ (instancetype)userTrackingButtonWithMapView:(nullable MKMapView *)mapView;
@property (nonatomic, weak, nullable) MKMapView *mapView;
@end
@interface MKUserTrackingBarButtonItem : UIBarButtonItem
- (instancetype)initWithMapView:(nullable MKMapView *)mapView;
@property (nonatomic, strong, nullable) MKMapView *mapView;
@end
NS_ASSUME_NONNULL_END
#endif
