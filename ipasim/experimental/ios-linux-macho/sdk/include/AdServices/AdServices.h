#ifndef APX_ADSERVICES_H
#define APX_ADSERVICES_H
#import <Foundation/Foundation.h>
NS_ASSUME_NONNULL_BEGIN
@class AAAttribution;
FOUNDATION_EXPORT NSErrorDomain const AAAttributionErrorDomain;
typedef NS_ERROR_ENUM(AAAttributionErrorDomain, AAAttributionErrorCode) {
  AAAttributionErrorCodeInternalError,
  AAAttributionErrorCodeNetworkError,
  AAAttributionErrorCodePlatformNotSupported,
};
@interface AAAttribution : NSObject
+ (nullable NSString *)attributionTokenWithError:(NSError **)error NS_SWIFT_NAME(attributionToken());
@end
NS_ASSUME_NONNULL_END
#endif
