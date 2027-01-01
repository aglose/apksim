#ifndef APX_MKMAPSNAPSHOTTER_H
#define APX_MKMAPSNAPSHOTTER_H
#import <MapKit/MapKit.h>
NS_ASSUME_NONNULL_BEGIN
@class MKMapSnapshotter;
NS_SWIFT_NAME(MKMapSnapshotter.Options)
@interface MKMapSnapshotOptions : NSObject <NSCopying>
@property (nonatomic, copy) MKMapConfiguration *preferredConfiguration;
@property (nonatomic, copy) MKMapCamera *camera;
@property (nonatomic) MKMapRect mapRect;
@property (nonatomic) MKCoordinateRegion region;
@property (nonatomic) MKMapType mapType;
@property (nonatomic, copy, nullable) MKPointOfInterestFilter *pointOfInterestFilter;
@property (nonatomic) BOOL showsPointsOfInterest, showsBuildings;
@property (nonatomic) CGSize size;
@property (nonatomic) CGFloat scale;
@property (nonatomic, copy) UITraitCollection *traitCollection;
@end
NS_SWIFT_NAME(MKMapSnapshotter.Snapshot)
@interface MKMapSnapshot : NSObject
@property (nonatomic, readonly) UIImage *image;
@property (nonatomic, readonly) UITraitCollection *traitCollection;
- (CGPoint)pointForCoordinate:(CLLocationCoordinate2D)coordinate NS_SWIFT_NAME(point(for:));
@end
typedef void (^MKMapSnapshotCompletionHandler)(MKMapSnapshot *_Nullable snapshot, NSError *_Nullable error) NS_SWIFT_NAME(MKMapSnapshotter.CompletionHandler);
@interface MKMapSnapshotter : NSObject
- (instancetype)initWithOptions:(MKMapSnapshotOptions *)options NS_DESIGNATED_INITIALIZER;
- (instancetype)init;
- (void)startWithCompletionHandler:(MKMapSnapshotCompletionHandler)completionHandler;
- (void)startWithQueue:(dispatch_queue_t)queue completionHandler:(MKMapSnapshotCompletionHandler)completionHandler NS_SWIFT_NAME(start(with:completionHandler:));
- (void)cancel;
@property (nonatomic, readonly, getter=isLoading) BOOL loading;
@end
NS_ASSUME_NONNULL_END
#endif
