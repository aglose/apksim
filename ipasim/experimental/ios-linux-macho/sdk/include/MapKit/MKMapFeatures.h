#ifndef APX_MKMAPFEATURES_H
#define APX_MKMAPFEATURES_H
#import <MapKit/MapKit.h>
NS_ASSUME_NONNULL_BEGIN
// Annotations of several places, of the map's own places and of map items, and what is shown for a chosen one.
@interface MKClusterAnnotation : NSObject <MKAnnotation>
- (instancetype)initWithMemberAnnotations:(NSArray<id<MKAnnotation>> *)memberAnnotations NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;
@property (nonatomic, copy, nullable) NSString *title, *subtitle;
@property (nonatomic, readonly) NSArray<id<MKAnnotation>> *memberAnnotations;
@end
@class MKMapFeatureAnnotation;
typedef NS_ENUM(NSInteger, MKMapFeatureType) {
  MKMapFeatureTypePhysicalFeature,
  MKMapFeatureTypePointOfInterest,
  MKMapFeatureTypeTerritory,
} NS_SWIFT_NAME(MKMapFeatureAnnotation.FeatureType);
@interface MKIconStyle : NSObject
- (instancetype)init NS_UNAVAILABLE;
@property (nonatomic, readonly) UIColor *backgroundColor;
@property (nonatomic, readonly) UIImage *image;
@end
@interface MKMapFeatureAnnotation : NSObject <MKAnnotation>
- (instancetype)init NS_UNAVAILABLE;
@property (nonatomic, readonly) MKMapFeatureType featureType;
@property (nonatomic, readonly, nullable) MKIconStyle *iconStyle;
@property (nonatomic, readonly, nullable) MKPointOfInterestCategory pointOfInterestCategory;
@end
@interface MKMapItemAnnotation : NSObject <MKAnnotation>
- (instancetype)initWithMapItem:(MKMapItem *)mapItem NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;
@property (nonatomic, strong, readonly) MKMapItem *mapItem;
@end
typedef NS_ENUM(NSInteger, MKMapItemDetailSelectionAccessoryCalloutStyle) {
  MKMapItemDetailSelectionAccessoryCalloutStyleAutomatic,
  MKMapItemDetailSelectionAccessoryCalloutStyleFull,
  MKMapItemDetailSelectionAccessoryCalloutStyleCompact,
} NS_SWIFT_NAME(MKSelectionAccessory.MapItemDetailPresentationStyle.CalloutStyle);
NS_SWIFT_NAME(MKSelectionAccessory.MapItemDetailPresentationStyle)
@interface MKMapItemDetailSelectionAccessoryPresentationStyle : NSObject
- (instancetype)init NS_UNAVAILABLE;
+ (instancetype)automaticWithPresentationViewController:(nullable UIViewController *)presentationViewController NS_SWIFT_NAME(automatic(presentationViewController:));
@property (class, nonatomic, strong, readonly) MKMapItemDetailSelectionAccessoryPresentationStyle *callout;
+ (instancetype)calloutWithCalloutStyle:(MKMapItemDetailSelectionAccessoryCalloutStyle)style NS_SWIFT_NAME(callout(_:));
+ (instancetype)sheetPresentedFromViewController:(UIViewController *)viewController NS_SWIFT_NAME(sheet(presentationViewController:));
@property (class, nonatomic, strong, readonly) MKMapItemDetailSelectionAccessoryPresentationStyle *openInMaps;
@end
@interface MKSelectionAccessory : NSObject
- (instancetype)init NS_UNAVAILABLE;
+ (instancetype)mapItemDetailWithPresentationStyle:(MKMapItemDetailSelectionAccessoryPresentationStyle *)presentationStyle NS_SWIFT_NAME(mapItemDetail(_:));
@end
@class MKMapItemDetailViewController;
@protocol MKMapItemDetailViewControllerDelegate <NSObject>
- (void)mapItemDetailViewControllerDidFinish:(MKMapItemDetailViewController *)detailViewController;
@end
@interface MKMapItemDetailViewController : UIViewController
- (instancetype)initWithMapItem:(nullable MKMapItem *)mapItem;
- (instancetype)initWithMapItem:(nullable MKMapItem *)mapItem displaysMap:(BOOL)displaysMap;
@property (nonatomic, strong, nullable) MKMapItem *mapItem;
@property (nonatomic, weak, nullable) id<MKMapItemDetailViewControllerDelegate> delegate;
@end
NS_ASSUME_NONNULL_END
#endif
