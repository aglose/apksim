#ifndef APX_MKLOOKAROUND_H
#define APX_MKLOOKAROUND_H
#import <MapKit/MapKit.h>
NS_ASSUME_NONNULL_BEGIN
// There is no imagery: a scene is at the places for which the command `map` says so, and its picture is a plain one with the place's name.
@class MKLookAroundSnapshotter, MKLookAroundViewController;
@interface MKLookAroundScene : NSObject <NSCopying>
- (instancetype)init NS_UNAVAILABLE;
@end
@interface MKLookAroundSceneRequest : NSObject
- (nullable instancetype)initWithCoordinate:(CLLocationCoordinate2D)coordinate NS_DESIGNATED_INITIALIZER;
- (nullable instancetype)initWithMapItem:(MKMapItem *)mapItem NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;
@property (nonatomic, readonly) CLLocationCoordinate2D coordinate;
@property (nonatomic, readonly, nullable) MKMapItem *mapItem;
@property (nonatomic, readonly, getter=isCancelled) BOOL cancelled;
@property (nonatomic, readonly, getter=isLoading) BOOL loading;
- (void)getSceneWithCompletionHandler:(void (^)(MKLookAroundScene *_Nullable scene, NSError *_Nullable error))completionHandler;
- (void)cancel;
@end
NS_SWIFT_NAME(MKLookAroundSnapshotter.Options)
@interface MKLookAroundSnapshotOptions : NSObject
@property (nonatomic, copy, nullable) MKPointOfInterestFilter *pointOfInterestFilter;
@property (nonatomic) CGSize size;
@property (nonatomic, copy) UITraitCollection *traitCollection;
@end
NS_SWIFT_NAME(MKLookAroundSnapshotter.Snapshot)
@interface MKLookAroundSnapshot : NSObject
@property (nonatomic, readonly) UIImage *image;
@end
@interface MKLookAroundSnapshotter : NSObject
- (instancetype)initWithScene:(MKLookAroundScene *)scene options:(MKLookAroundSnapshotOptions *)options NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;
- (void)getSnapshotWithCompletionHandler:(void (^)(MKLookAroundSnapshot *_Nullable snapshot, NSError *_Nullable error))completionHandler;
- (void)cancel;
@property (nonatomic, readonly, getter=isLoading) BOOL loading;
@end
@protocol MKLookAroundViewControllerDelegate <NSObject>
@optional
- (void)lookAroundViewControllerWillUpdateScene:(MKLookAroundViewController *)viewController;
- (void)lookAroundViewControllerDidUpdateScene:(MKLookAroundViewController *)viewController;
- (void)lookAroundViewControllerWillPresentFullScreen:(MKLookAroundViewController *)viewController;
- (void)lookAroundViewControllerDidPresentFullScreen:(MKLookAroundViewController *)viewController;
- (void)lookAroundViewControllerWillDismissFullScreen:(MKLookAroundViewController *)viewController;
- (void)lookAroundViewControllerDidDismissFullScreen:(MKLookAroundViewController *)viewController;
@end
typedef NS_ENUM(NSInteger, MKLookAroundBadgePosition) {
  MKLookAroundBadgePositionBottomTrailing,
  MKLookAroundBadgePositionTopLeading,
  MKLookAroundBadgePositionTopTrailing,
};
@interface MKLookAroundViewController : UIViewController
- (instancetype)initWithScene:(MKLookAroundScene *)scene;
@property (nonatomic, weak, nullable) id<MKLookAroundViewControllerDelegate> delegate;
@property (nonatomic, copy, nullable) MKLookAroundScene *scene;
@property (nonatomic, getter=isNavigationEnabled) BOOL navigationEnabled;
@property (nonatomic) BOOL showsRoadLabels;
@property (nonatomic, copy, nullable) MKPointOfInterestFilter *pointOfInterestFilter;
@property (nonatomic) MKLookAroundBadgePosition badgePosition;
@end
NS_ASSUME_NONNULL_END
#endif
