// AdSupport and AppTrackingTransparency.
#import <AdSupport/AdSupport.h>
#import <AppTrackingTransparency/AppTrackingTransparency.h>
#import "ApxSystem_Private.h"

@implementation ATTrackingManager
+ (ATTrackingManagerAuthorizationStatus)trackingAuthorizationStatus {
  NSInteger a = ApxPermission(@"tracking");
  return !a ? ATTrackingManagerAuthorizationStatusNotDetermined : a > 0 ? ATTrackingManagerAuthorizationStatusAuthorized
                                                                        : ATTrackingManagerAuthorizationStatusDenied;
}
+ (void)requestTrackingAuthorizationWithCompletionHandler:(void (^)(ATTrackingManagerAuthorizationStatus))completion {
  void (^answer)(void) = ^{
    dispatch_async(dispatch_get_global_queue(0, 0), ^{
      if (completion) completion([self trackingAuthorizationStatus]);
    });
  };
  // Without an active app there is no alert, and the status stays as it is.
  if (UIApplication.sharedApplication.applicationState != UIApplicationStateActive) {
    answer();
    return;
  }
  NSString *title = [NSString
      stringWithFormat:@"Allow “%@” to track your activity across other companies’ apps and websites?", ApxAppName()];
  ApxPermissionAsk(@"tracking", @"NSUserTrackingUsageDescription", title, ApxUsage(@"NSUserTrackingUsageDescription"),
                   @[ @"Ask App Not to Track", @"Allow" ], @[ @-1, @1 ], ^(NSInteger a) { answer(); });
}
@end
@implementation ASIdentifierManager
+ (ASIdentifierManager *)sharedManager {
  static ASIdentifierManager *shared;
  static dispatch_once_t once;
  dispatch_once(&once, ^{ shared = [self new]; });
  return shared;
}
- (BOOL)isAdvertisingTrackingEnabled { return ApxPermission(@"tracking") > 0; }
- (NSUUID *)advertisingIdentifier {
  if (!self.advertisingTrackingEnabled)
    return [[NSUUID alloc] initWithUUIDString:@"00000000-0000-0000-0000-000000000000"];
  NSString *saved = ApxStoreRead(@"advertising")[@"identifier"];
  if (!saved) {
    saved = [NSUUID UUID].UUIDString;
    ApxStoreWrite(@"advertising", @{@"identifier" : saved});
  }
  return [[NSUUID alloc] initWithUUIDString:saved];
}
@end
