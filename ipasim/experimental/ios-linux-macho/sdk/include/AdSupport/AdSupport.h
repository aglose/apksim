#ifndef APX_ADSUPPORT_H
#define APX_ADSUPPORT_H
#import <Foundation/Foundation.h>
NS_ASSUME_NONNULL_BEGIN
@interface ASIdentifierManager : NSObject
+ (ASIdentifierManager *)sharedManager;
@property (nonatomic, readonly) NSUUID *advertisingIdentifier;  // zeros unless tracking is allowed
@property (nonatomic, readonly, getter=isAdvertisingTrackingEnabled) BOOL advertisingTrackingEnabled;
@end
NS_ASSUME_NONNULL_END
#endif
