// Both need Apple's servers and a device that they know: this one says that it is not supported, as a simulator does.
#import <DeviceCheck/DeviceCheck.h>
#import "ApxSystem_Private.h"

NSErrorDomain const DCErrorDomain = @"DCErrorDomain";
static NSError *unsupported(void) { return [NSError errorWithDomain:DCErrorDomain code:DCErrorFeatureUnsupported userInfo:nil]; }
static void later(void (^block)(void)) { dispatch_async(dispatch_get_global_queue(QOS_CLASS_DEFAULT, 0), block); }
@implementation DCDevice
+ (DCDevice *)currentDevice {
  static DCDevice *device;
  static dispatch_once_t once;
  dispatch_once(&once, ^{ device = [DCDevice new]; });
  return device;
}
- (BOOL)isSupported { return NO; }
- (void)generateTokenWithCompletionHandler:(void (^)(NSData *, NSError *))completion { later(^{ completion(nil, unsupported()); }); }
@end
@implementation DCAppAttestService
+ (DCAppAttestService *)sharedService {
  static DCAppAttestService *service;
  static dispatch_once_t once;
  dispatch_once(&once, ^{ service = [DCAppAttestService new]; });
  return service;
}
- (BOOL)isSupported { return NO; }
- (void)generateKeyWithCompletionHandler:(void (^)(NSString *, NSError *))completion { later(^{ completion(nil, unsupported()); }); }
- (void)attestKey:(NSString *)key clientDataHash:(NSData *)hash completionHandler:(void (^)(NSData *, NSError *))completion {
  later(^{ completion(nil, unsupported()); });
}
- (void)generateAssertion:(NSString *)key clientDataHash:(NSData *)hash completionHandler:(void (^)(NSData *, NSError *))completion {
  later(^{ completion(nil, unsupported()); });
}
@end
